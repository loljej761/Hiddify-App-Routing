import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show Brightness, PlatformDispatcher;

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/theme/app_theme_mode.dart';
import 'package:hiddify/core/theme/theme_preferences.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/hidden_sites.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/route_application.dart';
import 'package:hiddify/features/windows_tools/server_mode.dart';
import 'package:hiddify/features/windows_tools/site_groups.dart';
import 'package:hiddify/features/windows_tools/site_input.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart' as win;

String? quickHost(String raw) {
  if (raw.isEmpty || raw.contains(RegExp(r'[\s,;@*/?#]'))) return null;
  try {
    final host = siteInput(raw).single;
    return publicName(host) && !publicSuffix(host) && !mixedAlphabet(displayDomain(host)) ? host : null;
  } catch (_) {
    return null;
  }
}

// Keep this closure outside QuickSites. Closures in offer share a context
// containing Ref and native resources that cannot cross an isolate boundary.
Future<String?> _readWindow(int handle, String? Function(int) reader) =>
    Isolate.run(() => reader(handle)).timeout(const Duration(seconds: 5));

String? _read(int handle) => using((arena) {
  final read = DynamicLibrary.executable()
      .lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>), int Function(int, Pointer<Utf16>)>('ReadQuickSite');
  final buffer = arena<Uint16>(512).cast<Utf16>();
  return read(handle, buffer) == 1 ? quickHost(buffer.toDartString()) : null;
});

Future<int> _showCard(List<String> labels, bool dark) => Isolate.run(
  () => using((arena) {
    final show = DynamicLibrary.executable()
        .lookupFunction<Int32 Function(Pointer<Pointer<Utf16>>, Int32), int Function(Pointer<Pointer<Utf16>>, int)>(
          'ShowSiteCard',
        );
    final values = arena<Pointer<Utf16>>(9);
    for (var i = 0; i < 9; i++) {
      values[i] = labels[i].toNativeUtf16(allocator: arena);
    }
    return show(values, dark ? 1 : 0);
  }),
);

class QuickPlan {
  const QuickPlan({required this.message, this.next, this.body = '', this.domains = const [], this.removing = false});
  final String message;
  final WindowsAppRouting? next;
  final String body;
  final List<String> domains;
  final bool removing;
}

QuickPlan quickPlan(WindowsAppRouting current, String host, [Translations? translations]) {
  final tr = translations ?? TranslationsEn();
  if (quickHost(host) != host) return QuickPlan(message: tr.windowsSites.unknown);
  final root = serviceRoot(host);
  final group = siteGroups[root];
  final title = group?.name ?? tr.siteEditor.siteWord;
  if (current.excluding) {
    return QuickPlan(message: tr.windowsSites.allThrough);
  }
  if (current.directSites.any((s) => withinSite(root, s) || withinSite(s, root))) {
    return QuickPlan(message: tr.windowsSites.excluded(root: root));
  }
  if (current.needsSelection || current.sites.isNotEmpty && !current.bySite) {
    return QuickPlan(message: tr.windowsSites.inactive);
  }
  final already = current.activeVpnSites.contains(root);
  final managed = current.groupedSites.contains(root);
  if (already && (managed || group == null)) {
    final next = current.editDomains(
      vpn: current.sites.where((s) => s != root).toList(),
      direct: current.directSites,
      excludingSites: false,
    );
    return QuickPlan(
      message: tr.windowsSites.remove(title: title),
      body: [root, if (!next.custom) tr.windowsSites.profile].join('\n\n'),
      removing: true,
      next: next,
    );
  }
  if (!already && covered(host, current.vpnDomains)) return QuickPlan(message: tr.windowsSites.covered(host: host));
  final next = current.editDomains(
    vpn: {...current.sites, root}.toList(),
    direct: current.directSites,
    excludingSites: false,
    grouped: {...current.groupedSites, if (group != null) root},
  );
  final extra = groupRoutes([root], [root], current.directSites).skip(1);
  return QuickPlan(
    message: tr.windowsSites.add(title: title),
    body: [root, if (!current.custom) tr.windowsSites.change, tr.windowsSites.reload].join('\n\n'),
    domains: extra.toList(),
    next: next,
  );
}

Future<int> _showPlan(QuickPlan plan, Translations tr, {required bool dark, required bool stalled}) {
  final ui = tr.siteEditor;
  return _showCard([
    tr.windowsSites.caption,
    plan.message,
    [if (stalled) tr.windowsSites.timeout, plan.body].join('\n'),
    if (plan.removing) ui.removeRule else ui.add,
    ui.cancel,
    if (plan.domains.isEmpty) '' else '${ui.domains}  ·  ${plan.domains.length}',
    plan.domains.join('\r\n'),
    if (stalled) ui.hidePrompt else '',
    ui.closeList,
  ], dark);
}

// Fixed demo data only. Do not initialize providers or read the foreground browser.
Future<void> previewSiteCard() async {
  try {
    final tr = await AppLocale.ru.build();
    const sample = WindowsAppRouting(mode: WindowsAppRoutingMode.sites, targets: ['example.org']);
    final plan = quickPlan(sample, 'youtube.com', tr);
    final answer = await _showPlan(plan, tr, dark: true, stalled: false);
    exit(answer);
  } catch (_) {
    exit(120);
  }
}

final smartSites = PreferencesNotifier.create<bool, bool>('windows-smart-sites', false);
final shortcutReady = StateProvider<bool>((ref) => false);

class StallDetector {
  Map<String, String> previous = {};
  String? sample(List<dynamic> rows, {Set<String> skip = const {}}) {
    final next = <String, String>{};
    final successful = <String>{};
    for (final row in rows.whereType<Map>()) {
      final meta = row['metadata'];
      if (meta is! Map || meta['host'] is! String || meta['processPath'] is! String) continue;
      if (!WindowsAppRouting.isBrowser(p.windows.basename(meta['processPath'] as String))) continue;
      final root = serviceRoot((meta['host'] as String).toLowerCase());
      if (!publicName(root) || publicSuffix(root)) continue;
      if (row['download'] is num && (row['download'] as num) > 0) {
        successful.add(root);
        continue;
      }
      if (routeKindForChain(row['chains']) != RouteKind.direct ||
          row['download'] != 0 ||
          row['upload'] is! num ||
          (row['upload'] as num) <= 0) {
        continue;
      }
      final id = row['id'];
      if (id is String && id.isNotEmpty && next.length < 128) next[id] = root;
    }
    next.removeWhere((_, root) => successful.contains(root));
    final stalled = next.entries
        .where((e) => previous[e.key] == e.value && !hiddenSuggestion(e.value, skip))
        .firstOrNull
        ?.value;
    previous = next;
    return stalled;
  }
}

final quickSites = Provider((ref) {
  final controller = QuickSites(ref);
  ref.onDispose(controller.close);
  if (Platform.isWindows && !Platform.environment.containsKey('FLUTTER_TEST')) {
    controller.install();
    ref.listen(smartSites, (_, _) => controller.schedule());
    ref.listen(serviceRunningProvider, (_, _) => controller.schedule());
    ref.listen(ConfigOptions.enableClashApi, (_, _) => controller.schedule());
    controller.schedule();
  }
  return controller;
});

class QuickSites {
  QuickSites(this.ref, {this.reader = _read});
  final Ref ref;
  final String? Function(int) reader;
  static const channel = MethodChannel('com.hiddify.app/quick_site');
  bool closed = false;
  bool busy = false;
  bool polling = false;
  Timer? timer;
  Timer? pageTimer;
  bool checkingPage = false;
  int epoch = 0;
  final detector = StallDetector();
  final shown = <String>{};
  Future<void> install() async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'add' && call.arguments is int) await offer(call.arguments as int);
    });
    try {
      final ok = await channel.invokeMethod<bool>('register');
      if (!closed) ref.read(shortcutReady.notifier).state = ok == true;
    } on MissingPluginException {
      return;
    } on PlatformException {
      if (!closed) ref.read(shortcutReady.notifier).state = false;
    }
  }

  void schedule() {
    epoch++;
    timer?.cancel();
    pageTimer?.cancel();
    detector.previous.clear();
    shown.clear();
    if (ref.read(smartSites)) {
      pageTimer = Timer.periodic(const Duration(seconds: 3), (_) => checkPage());
    }
    if (ref.read(smartSites) && ref.read(serviceRunningProvider) && ref.read(ConfigOptions.enableClashApi)) {
      timer = Timer.periodic(const Duration(seconds: 8), (_) => poll());
    }
  }

  Future<void> checkPage() async {
    if (closed ||
        busy ||
        checkingPage ||
        shown.length >= 12 ||
        ref.read(ConfigOptions.serviceMode) != ServiceMode.tun) {
      return;
    }
    final hwnd = win.GetForegroundWindow();
    if (hwnd <= 0) return;
    final token = epoch;
    checkingPage = true;
    try {
      final host = await _readWindow(-hwnd, reader);
      if (closed || busy || token != epoch || host == null || win.GetForegroundWindow() != hwnd) return;
      final root = serviceRoot(host);
      final current = ref.read(WindowsAppRouting.preferences);
      if (hiddenSuggestion(host, ref.read(hiddenSites)) ||
          shown.contains(root) ||
          current.excluding ||
          covered(host, current.vpnDomains) ||
          covered(root, current.directSites)) {
        return;
      }
      await offer(hwnd, stalled: root, token: token, detected: host);
    } catch (_) {
      // A closing or inaccessible browser cannot supply a suggestion.
    } finally {
      checkingPage = false;
    }
  }

  Future<void> poll() async {
    if (closed || busy || polling) return;
    polling = true;
    final token = epoch;
    try {
      final rows = await DesktopTraffic.connections(ref.read(ConfigOptions.clashApiPort));
      if (closed || token != epoch) return;
      final root = detector.sample(rows, skip: {...shown, ...ref.read(hiddenSites)});
      if (root == null || shown.length >= 12) return;
      final current = ref.read(WindowsAppRouting.preferences);
      if (current.excluding || covered(root, current.vpnDomains) || covered(root, current.directSites)) {
        detector.previous.removeWhere((_, value) => value == root);
        return;
      }
      final hwnd = win.GetForegroundWindow();
      if (hwnd == 0) return;
      await offer(hwnd, stalled: root, token: token);
    } catch (_) {
      detector.previous.clear();
    } finally {
      polling = false;
    }
  }

  bool get _dark => switch (ref.read(themePreferencesProvider)) {
    AppThemeMode.system => PlatformDispatcher.instance.platformBrightness == Brightness.dark,
    AppThemeMode.light => false,
    _ => true,
  };

  Future<bool> _prompt(String text, {bool confirm = true}) async {
    final tr = ref.read(translationsProvider).value ?? TranslationsEn();
    final ui = tr.siteEditor;
    final answer = await _showCard([
      tr.windowsSites.caption,
      if (confirm) ui.suggestTitle else ui.sites,
      text,
      if (confirm) ui.enableHints else ui.ok,
      if (confirm) ui.cancel else '',
      '',
      '',
      '',
      ui.closeList,
    ], _dark);
    return answer == win.IDOK;
  }

  Future<void> toggleSmart() async {
    final tr = await ref.read(translationsProvider.future);
    if (closed) return;
    final enabled = ref.read(smartSites);
    if (!enabled && !await _prompt(tr.windowsSites.consent)) {
      return;
    }
    if (!closed) await ref.read(smartSites.notifier).update(!enabled);
  }

  Future<void> offer(int handle, {String? stalled, int? token, String? detected}) async {
    if (busy || closed) return;
    busy = true;
    final tr = ref.read(translationsProvider).value ?? TranslationsEn();
    try {
      final host = detected ?? await _readWindow(handle, reader);
      if (closed || token != null && token != epoch) return;
      if (stalled != null && (host == null || serviceRoot(host) != stalled || win.GetForegroundWindow() != handle)) {
        detector.previous.removeWhere((_, value) => value == stalled);
        return;
      }
      if (host == null) {
        await _prompt(tr.windowsSites.noAddress, confirm: false);
        return;
      }
      if (ref.read(ConfigOptions.serviceMode) != ServiceMode.tun) {
        if (stalled == null) await _prompt(tr.windowsSites.mode, confirm: false);
        return;
      }
      final current = ref.read(WindowsAppRouting.preferences);
      final plan = quickPlan(current, host, tr);
      if (stalled != null) {
        if (hiddenSuggestion(host, ref.read(hiddenSites)) || plan.next == null || !shown.add(stalled)) return;
      }
      if (plan.next == null) {
        await _prompt(plan.message, confirm: false);
        return;
      }
      final ui = tr.siteEditor;
      final answer = await _showPlan(plan, tr, dark: _dark, stalled: stalled != null);
      if (closed || token != null && token != epoch) return;
      if (answer == 102 && stalled != null) {
        final updated = await ref.read(changeHiddenSite)(stalled, true);
        if (!closed && updated == null) await _prompt(ui.hiddenError, confirm: false);
        return;
      }
      if (answer != win.IDOK) return;
      if (!identical(current, ref.read(WindowsAppRouting.preferences)) ||
          ref.read(ConfigOptions.serviceMode) != ServiceMode.tun) {
        await _prompt(tr.windowsSites.changed, confirm: false);
        return;
      }
      final initialGeneration = ref.read(routeApplication.notifier).generation;
      await ref.read(WindowsAppRouting.preferences.notifier).update(plan.next!);
      if (!closed && !identical(plan.next, ref.read(WindowsAppRouting.preferences))) {
        await _prompt(tr.windowsSites.failed, confirm: false);
        return;
      }
      if (closed || !ref.read(serviceRunningProvider)) return;
      final desired = ref.read(ConfigOptions.singboxConfigOptions).routeRule;
      for (var attempt = 0; attempt < 48; attempt++) {
        if (closed ||
            !ref.read(serviceRunningProvider) ||
            !identical(plan.next, ref.read(WindowsAppRouting.preferences))) {
          return;
        }
        final status = ref.read(routeApplication);
        if (status.matches(desired)) {
          if (!plan.removing && ref.read(ConfigOptions.enableClashApi)) {
            final before = current.vpnDomains;
            final after = plan.next!.vpnDomains;
            await DesktopTraffic.releaseDirectSockets(
              ref.read(ConfigOptions.clashApiPort),
              (exe, domain) =>
                  !closed &&
                  identical(plan.next, ref.read(WindowsAppRouting.preferences)) &&
                  ref.read(routeApplication).matches(desired) &&
                  ref.read(serviceRunningProvider) &&
                  WindowsAppRouting.isBrowser(exe) &&
                  covered(domain, after) &&
                  !covered(domain, before) &&
                  !covered(domain, plan.next!.directSites),
            );
          }
          return;
        }
        if (status.failed && ref.read(routeApplication.notifier).generation > initialGeneration) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (!closed && ref.read(serviceRunningProvider) && !ref.read(routeApplication).matches(desired)) {
        await _prompt(tr.windowsSites.pending, confirm: false);
      }
    } catch (_) {
      if (!closed && stalled == null) {
        await _prompt(tr.windowsSites.error, confirm: false);
      }
    } finally {
      busy = false;
    }
  }

  void close() {
    closed = true;
    timer?.cancel();
    pageTimer?.cancel();
    channel.setMethodCallHandler(null);
  }
}
