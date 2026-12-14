import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/app_based_routing/data/windows_processes.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/connection/model/connection_status.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/proxy/data/proxy_data_providers.dart';
import 'package:hiddify/features/proxy/model/proxy_entity.dart';
import 'package:hiddify/features/proxy/overview/proxies_overview_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/window/notifier/window_notifier.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:window_manager/window_manager.dart';

const routeSlots = ['Игры', 'Работа', 'Браузер'];
final routePresets = PreferencesNotifier.create<Map<String, String>, String>(
  'windows-route-presets',
  const {},
  mapTo: jsonEncode,
  mapFrom: (raw) => (jsonDecode(raw) as Map).cast<String, String>(),
);
String encodeRoute(WindowsAppRouting route) => jsonEncode({
  'mode': route.mode.name,
  'selected': route.selected,
  'targets': route.targets,
  'sites': route.sites,
  'directSites': route.directSites,
});
WindowsAppRouting loadRoute(String data, WindowsAppRouting current) {
  final saved = WindowsAppRouting.decode(data);
  if (saved.needsSelection || (saved.bySite && saved.targets.isEmpty)) throw const FormatException();
  return WindowsAppRouting(
    mode: saved.mode,
    selected: saved.selected,
    targets: saved.targets,
    savedSites: saved.sites,
    directSites: saved.directSites,
    pinned: WindowsAppRouting.uniqueApps([...current.pinned, ...current.selected, ...saved.selected]),
  );
}

final keyPair = PreferencesNotifier.create<String, String>(
  'windows-shortcuts',
  'KM',
  validator: (v) => RegExp(r'^[A-Z]{2}$').hasMatch(v) && v[0] != v[1],
);
final accent = PreferencesNotifier.create<int, int>('windows-accent', 0xff087f7a);
final game = PreferencesNotifier.create<bool, bool>('windows-game', false);
final autoBackup = PreferencesNotifier.create<bool, bool>('windows-backup', false);
final onApps = PreferencesNotifier.create<List<String>, String>(
  'windows-launch-apps',
  const [],
  mapFrom: (s) => s.isEmpty ? [] : s.split('\n'),
  mapTo: (v) => v.join('\n'),
);
final onWifi = PreferencesNotifier.create<bool, bool>('windows-wifi', false);
final trusted = PreferencesNotifier.create<List<String>, String>(
  'windows-known-wifi',
  const [],
  mapFrom: (s) => s.isEmpty ? [] : s.split('\n'),
  mapTo: (v) => v.join('\n'),
);
final privacy = PreferencesNotifier.create<bool, bool>('windows-trackers', false);
final podkop = PreferencesNotifier.create<bool, bool>('windows-podkop', false);
final mini = StateProvider<bool>((_) => false);
final notice = StateProvider<String>((_) => '');
final until = StateProvider<DateTime?>((_) => null);
final localTime = StreamProvider.autoDispose<DateTime>((_) async* {
  yield DateTime.now();
  yield* Stream.periodic(const Duration(seconds: 1), (_) => DateTime.now());
});

String systemTool(String name) => '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\$name';

Future<String?> wifiName() async {
  final res = await Process.run(systemTool('netsh.exe'), [
    'wlan',
    'show',
    'interfaces',
  ]).timeout(const Duration(seconds: 8));
  if (res.exitCode != 0) throw const OSError('Wi-Fi');
  return RegExp(r'^\s*SSID\s*:\s*(.+?)\s*$', multiLine: true).firstMatch(res.stdout as String)?.group(1)?.trim();
}

final monitorGroups = Provider((ref) {
  if (ref.watch(game) || ref.watch(autoBackup)) ref.listen(proxiesOverviewNotifierProvider, (_, _) {});
  return true;
});
final _needWatch = Provider(
  (ref) => ref.watch(onWifi) || ref.watch(onApps).isNotEmpty || ref.watch(game) || ref.watch(autoBackup),
);
final windowsControl = Provider((ref) {
  ref.listen(monitorGroups, (_, _) {});
  final control = WindowsControl(ref);
  ref.listen(game, (_, enabled) {
    control.tried = false;
  });
  ref.listen(autoBackup, (_, enabled) {
    control.tried = false;
  });
  ref.onDispose(control.close);
  ref.listen(until, (_, end) => control.schedule(end));
  ref.listen(serviceRunningProvider, (_, running) {
    if (!running) ref.read(until.notifier).state = null;
    control.tried = false;
  });
  ref.listen(onApps, (_, apps) {
    control.lastApps.clear();
    unawaited(control.scan());
  });
  ref.listen(onWifi, (_, enabled) {
    control.lastWifi = null;
    unawaited(control.scan(wifi: true));
  });
  ref.listen(_needWatch, (_, enabled) {
    control.timer?.cancel();
    if (enabled) {
      control.timer = Timer.periodic(const Duration(seconds: 4), (t) => unawaited(control.scan(wifi: t.tick % 8 == 1)));
    }
  }, fireImmediately: true);
  return control;
});

class WindowsControl {
  WindowsControl(this.ref);
  final Ref ref;
  Timer? timer;
  Timer? stop;
  bool scanning = false;
  bool closed = false;
  bool tried = false;
  String? lastServer;
  DateTime? retryAt;
  final lastApps = <String>{};
  String? lastWifi;
  Rect? bounds;
  bool wasMax = false;
  bool wasTop = false;
  void close() {
    closed = true;
    timer?.cancel();
    stop?.cancel();
  }

  void schedule(DateTime? end) {
    stop?.cancel();
    if (end != null) {
      stop = Timer(end.difference(DateTime.now()), () {
        ref.read(until.notifier).state = null;
        if (ref.read(serviceRunningProvider)) {
          unawaited(ref.read(connectionNotifierProvider.notifier).toggleConnection());
        }
      });
    }
  }

  Future<void> compact() async {
    if (!ref.read(mini)) {
      wasMax = await windowManager.isMaximized();
      wasTop = await windowManager.isAlwaysOnTop();
      if (wasMax) await windowManager.unmaximize();
      bounds = await windowManager.getBounds();
      ref.read(mini.notifier).state = true;
      await windowManager.setMinimumSize(const Size(320, 210));
      await windowManager.setSize(const Size(380, 254));
      await windowManager.setAlwaysOnTop(true);
    } else {
      await windowManager.setAlwaysOnTop(wasTop);
      await windowManager.setMinimumSize(minimumWindowSize);
      if (bounds != null) await windowManager.setBounds(bounds);
      if (wasMax) await windowManager.maximize();
      ref.read(mini.notifier).state = false;
    }
  }

  Future<void> scan({bool wifi = false}) async {
    if (scanning || closed) return;
    scanning = true;
    try {
      final names = ref.read(onApps);
      var launch = false;
      if (names.isNotEmpty) {
        final running = (await runningWindowsApps()).toSet();
        if (closed) return;
        final active = names.where(running.contains).toSet();
        if (!identical(names, ref.read(onApps))) return;
        launch = active.difference(lastApps).isNotEmpty;
        lastApps
          ..clear()
          ..addAll(active);
      }
      var unknown = false;
      if (wifi && ref.read(onWifi)) {
        final ssid = await wifiName();
        if (closed) return;
        unknown =
            ref.read(onWifi) &&
            ssid != null &&
            ssid.isNotEmpty &&
            ssid != lastWifi &&
            !ref.read(trusted).contains(ssid);
        lastWifi = ssid;
      }
      final status = ref.read(connectionNotifierProvider).valueOrNull;
      if (status is Disconnected && (launch || unknown) && ref.read(activeProfileProvider).valueOrNull != null) {
        if (ref.read(ConfigOptions.serviceMode) != ServiceMode.tun ||
            ref.read(WindowsAppRouting.preferences).needsSelection) {
          ref.read(notice.notifier).state = 'Для автоподключения выберите режим VPN и непустой маршрут.';
          return;
        }
        await ref.read(connectionNotifierProvider.notifier).toggleConnection();
      } else if (status != null && status.isRunning && (ref.read(game) || ref.read(autoBackup))) {
        final group = ref.read(proxiesOverviewNotifierProvider).valueOrNull;
        if (group == null || !group.selectable) return;
        if (group.selected != lastServer) {
          lastServer = group.selected;
          tried = false;
          retryAt = null;
        }
        if (group.selected == lowestGroupTag ||
            (tried && retryAt == null) ||
            (retryAt?.isAfter(DateTime.now()) ?? false)) {
          return;
        }
        final selected = group.items.where((item) => item.tag == group.selected).firstOrNull;
        final failed =
            selected != null &&
            (selected.urlTestDelay < 0 || selected.urlTestDelay >= 65000 || selected.error.isNotEmpty) &&
            !selected.isGroup;
        if ((ref.read(game) || failed) && group.items.any((item) => item.tag == lowestGroupTag)) {
          tried = true;
          retryAt = DateTime.now().add(const Duration(minutes: 1));
          final result = await ref.read(proxyRepositoryProvider).selectProxy(group.tag, lowestGroupTag).run();
          if (result.isRight()) retryAt = null;
          if (!closed && result.isLeft()) {
            ref.read(notice.notifier).state = 'Ядро не смогло выбрать сервер с низкой задержкой.';
          }
        }
      }
    } catch (_) {
      if (!closed) {
        ref.read(notice.notifier).state =
            'Не удалось проверить автоподключение. Проверьте доступ к Wi-Fi и списку программ.';
      }
    } finally {
      scanning = false;
    }
  }
}
