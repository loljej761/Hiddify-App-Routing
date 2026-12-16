import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hiddify/core/widget/desktop_landscape.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_picker.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_routing_page.dart';
import 'package:hiddify/features/common/general_pref_tiles.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/proxy/active/active_proxy_notifier.dart';
import 'package:hiddify/features/proxy/active/ip_widget.dart';
import 'package:hiddify/features/proxy/overview/proxies_overview_notifier.dart';
import 'package:hiddify/features/route_rules/notifier/rules_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/stats/notifier/stats_notifier.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/echo_report.dart';
import 'package:hiddify/features/windows_tools/hidden_sites.dart';
import 'package:hiddify/features/windows_tools/maintenance.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/ports.dart';
import 'package:hiddify/features/windows_tools/program_dialog.dart';
import 'package:hiddify/features/windows_tools/route_application.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/route_conflict.dart';
import 'package:hiddify/features/windows_tools/server_mode.dart';
import 'package:hiddify/features/windows_tools/site_observation.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/site_strings.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';
import 'package:hiddify/features/windows_tools/traffic_table.dart';
import 'package:hiddify/features/windows_tools/updates.dart';
import 'package:hiddify/features/windows_tools/windows_wifi.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> showWindowsPanel(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (_) => const Dialog.fullscreen(child: WindowsPanel()),
  );
}

class MiniControls extends StatelessWidget {
  const MiniControls({
    super.key,
    required this.connected,
    required this.running,
    required this.switching,
    required this.toggle,
    required this.resize,
  });
  final bool connected;
  final bool running;
  final bool switching;
  final VoidCallback toggle;
  final VoidCallback resize;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        tooltip: running ? panelStrings(context).disconnect : panelStrings(context).connect,
        onPressed: switching ? null : toggle,
        icon: const Icon(Icons.power_settings_new_rounded),
      ),
      Expanded(
        child: Text(
          connected
              ? panelStrings(context).connected
              : running
              ? panelStrings(context).waiting
              : panelStrings(context).off,
          textAlign: TextAlign.center,
        ),
      ),
      IconButton(
        tooltip: panelStrings(context).restore,
        onPressed: resize,
        icon: const Icon(Icons.open_in_full_rounded),
      ),
    ],
  );
}

class ControlLayer extends ConsumerWidget {
  const ControlLayer({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final small = ref.watch(mini);
    ref.watch(updateScheduler);
    if (Platform.isWindows) ref.watch(windowsScan);
    final keys = ref.watch(keyPair);
    SingleActivator binding(int index) => SingleActivator(
      LogicalKeyboardKey(keys.toLowerCase().codeUnitAt(index)),
      control: true,
      shift: true,
      includeRepeats: false,
    );
    Future<void> toggle() async {
      if (small && !ref.read(serviceRunningProvider)) {
        await ref.read(windowsControl).compact();
        if (!context.mounted) return;
      }
      if (ref.read(connectionNotifierProvider).valueOrNull?.isSwitching == false) {
        unawaited(ref.read(connectionNotifierProvider.notifier).toggleConnection());
      }
    }

    void resize() => unawaited(ref.read(windowsControl).compact());
    return CallbackShortcuts(
      bindings: {binding(1): resize, binding(0): toggle},
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: small,
            child: OverflowBox(
              minWidth: small ? 600 : null,
              maxWidth: small ? 600 : null,
              minHeight: small ? 640 : null,
              maxHeight: small ? 640 : null,
              child: child,
            ),
          ),
          if (small)
            Material(
              child: Focus(
                autofocus: true,
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      MiniControls(
                        connected: ref.watch(connectionNotifierProvider).valueOrNull?.isConnected == true,
                        running: ref.watch(serviceRunningProvider),
                        switching: ref.watch(connectionNotifierProvider).valueOrNull?.isSwitching != false,
                        toggle: toggle,
                        resize: resize,
                      ),
                      const LiveChart(),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class ServerModeTile extends ConsumerWidget {
  const ServerModeTile({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = panelStrings(context);
    String serverLabel(ServerMode value) => switch (value) {
      ServerMode.manual => labels.manual,
      ServerMode.fallback => labels.fallback,
      ServerMode.automatic => labels.automatic,
    };
    String serverHint(ServerMode value) => switch (value) {
      ServerMode.manual => labels.manualHint,
      ServerMode.fallback => labels.fallbackHint,
      ServerMode.automatic => labels.automaticHint,
    };
    final mode = ref.watch(serverMode);
    final saving = ref.watch(savingMode);
    final group = mode == ServerMode.manual ? null : ref.watch(proxiesOverviewNotifierProvider).valueOrNull;
    final available = supportsAutomatic(group);
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.speed_rounded),
          title: Text(panelStrings(context).server(mode: serverLabel(mode))),
          subtitle: Text(
            [
              serverHint(mode),
              if (group != null && !available) panelStrings(context).unavailable,
              if (mode != ServerMode.automatic) panelStrings(context).startup,
            ].join(' '),
          ),
          trailing: const Icon(Icons.expand_more),
          onTap: saving
              ? null
              : () async {
                  final choice = await showDialog<ServerMode>(
                    context: context,
                    builder: (ctx) => SimpleDialog(
                      title: Text(panelStrings(context).select),
                      children: [
                        for (final option in ServerMode.values)
                          ListTile(
                            title: Text(serverLabel(option)),
                            subtitle: Text(serverHint(option)),
                            selected: option == mode,
                            onTap: () => Navigator.pop(ctx, option),
                          ),
                      ],
                    ),
                  );
                  if (!context.mounted || choice == null || choice == mode) return;
                  final ok = await ref.read(saveServerMode)(choice);
                  if (!context.mounted) return;
                  if (!ok) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(panelStrings(context).saveServer)));
                  }
                },
        ),
        if (mode == ServerMode.automatic && available && group != null && !automaticSelected(group))
          TextButton(
            onPressed: saving
                ? null
                : () {
                    final current = ref.read(proxiesOverviewNotifierProvider).valueOrNull;
                    if (current != null &&
                        current.tag == group.tag &&
                        supportsAutomatic(current) &&
                        !automaticSelected(current)) {
                      ref.read(activeProxyNotifierProvider.notifier).switchToLowest(current.tag);
                    }
                  },
            child: Text(panelStrings(context).auto),
          ),
      ],
    );
  }
}

class LiveChart extends ConsumerStatefulWidget {
  const LiveChart({super.key});
  @override
  ConsumerState<LiveChart> createState() => _LiveChart();
}

class _LiveChart extends ConsumerState<LiveChart> {
  final samples = <(int, int)>[];
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final info = ref.watch(statsNotifierProvider).valueOrNull;
    ref.listen(statsNotifierProvider, (_, next) {
      final s = next.valueOrNull;
      if (s == null) return;
      samples.add((s.downlink.toInt(), s.uplink.toInt()));
      if (samples.length > 60) samples.removeAt(0);
    });
    final ping = ref.watch(activeProxyNotifierProvider).valueOrNull?.urlTestDelay ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        children: [
          Wrap(
            spacing: 16,
            children: [
              Text(
                '↓ ${formatBytes(info?.downlink.toInt() ?? 0)}/${panelStrings(context).second}',
                style: TextStyle(color: colors.primary),
              ),
              Text(
                '↑ ${formatBytes(info?.uplink.toInt() ?? 0)}/${panelStrings(context).second}',
                style: TextStyle(color: colors.tertiary),
              ),
              Text(
                ping > 0 && ping < 65000
                    ? '$ping ${panelStrings(context).millis}'
                    : '— ${panelStrings(context).millis}',
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 62,
            child: CustomPaint(painter: _Lines(List.of(samples), colors)),
          ),
        ],
      ),
    );
  }
}

class _Lines extends CustomPainter {
  _Lines(this.points, this.colors);
  final List<(int, int)> points;
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colors.outlineVariant
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (var i = 1; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    var peak = 1;
    for (final point in points) {
      peak = math.max(peak, math.max(point.$1, point.$2));
    }
    for (final down in [true, false]) {
      final path = Path();
      for (final (i, point) in points.indexed) {
        final x = size.width * (60 - points.length + i) / 59;
        final y = size.height * (1 - (down ? point.$1 : point.$2) / peak);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        paint
          ..strokeWidth = 2
          ..color = down ? colors.primary : colors.tertiary,
      );
    }
  }

  @override
  bool shouldRepaint(_Lines old) => true;
}

class WindowsPanel extends ConsumerStatefulWidget {
  const WindowsPanel({super.key});
  @override
  ConsumerState<WindowsPanel> createState() => _WindowsPanel();
}

class _WindowsPanel extends ConsumerState<WindowsPanel> {
  String? ping;
  bool ipRequested = false;
  bool probing = false;
  void note(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> probes() async {
    if (probing) return;
    final target = await showDialog<EchoTarget>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(panelStrings(context).pingTitle),
        children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Text(panelStrings(context).pingNote)),
          for (final target in [EchoTarget.cloudflare, EchoTarget.google])
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, target), child: Text(target.address)),
        ],
      ),
    );
    if (target == null || !mounted) return;
    setState(() => probing = true);
    final result = await measureEcho(target);
    if (mounted) {
      setState(() {
        probing = false;
        ping = result.summary;
      });
    }
  }

  Future<void> apps(bool exceptions, {List<String>? draft}) async {
    final config = ref.read(WindowsAppRouting.preferences);
    final List<String> initial = draft ?? (exceptions ? config.directApps : ref.read(onApps));
    final options = WindowsAppRouting.uniqueApps([
      ...config.favorites(ref.read(WindowsAppRouting.startupApps)),
      ...initial,
    ]);
    final result = await showDialog<WindowsAppSelection>(
      context: context,
      builder: (_) => WindowsAppPicker(
        favorites: options,
        quick: true,
        allowPins: false,
        initialPins: config.pinned,
        initialName: exceptions ? panelStrings(context).direct : panelStrings(context).autoConnect,
        initialApps: initial,
        allowEmpty: exceptions && config.excluding,
        emptyHint: !exceptions
            ? null
            : config.directSites.isEmpty
            ? panelStrings(context).clear
            : panelStrings(context).exclusions,
        selectionTitle: exceptions ? panelStrings(context).direct : panelStrings(context).launch,
      ),
    );
    if (result == null || !mounted) return;
    if (exceptions) {
      if (ref.read(WindowsAppRouting.preferences) != config) {
        final choice = await reviewConflict(context, result.apps);
        if (!mounted || choice == null) return;
        return apps(
          true,
          draft: choice == DraftChoice.review
              ? replayChanges(config.directApps, result.apps, ref.read(WindowsAppRouting.preferences).directApps)
              : null,
        );
      }
      await route(WindowsAppRoutingMode.except, result.apps);
    } else {
      await ref.read(onApps.notifier).update(result.apps);
    }
  }

  Future<void> route(WindowsAppRoutingMode mode, List<String> items) async {
    final config = ref.read(WindowsAppRouting.preferences);
    final updated = mode == WindowsAppRoutingMode.standard ? config.withMode(mode) : config.scope(mode, items);
    await ref.read(WindowsAppRouting.preferences.notifier).update(updated);
    if (mounted && ref.read(WindowsAppRouting.preferences) != updated) note(panelStrings(context).saveRoute);
  }

  Future<void> chooseMode(bool? direct) async {
    final before = ref.read(WindowsAppRouting.preferences);
    final next = direct == false
        ? before.resumeSelection()
        : before.withMode(direct == true ? WindowsAppRoutingMode.except : WindowsAppRoutingMode.standard);
    final empty = direct != null && !next.custom;
    final title = direct == null
        ? panelStrings(context).profile
        : direct
        ? panelStrings(context).except
        : panelStrings(context).selected;
    final message = direct == null
        ? panelStrings(context).profileHint
        : direct
        ? panelStrings(context).exceptHint
        : panelStrings(context).selectedHint;
    final count = direct == null || empty
        ? ''
        : panelStrings(context).count(
            apps: direct ? next.directApps.length : next.selected.length,
            sites: direct ? next.directSites.length : next.sites.length,
          );
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text([message, if (count.isNotEmpty) count].join(' ')),
        scrollable: true,
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(panelStrings(context).cancel)),
          if (empty)
            for (final label in [('apps', panelStrings(context).apps), ('sites', panelStrings(context).sites)])
              TextButton(onPressed: () => Navigator.pop(ctx, label.$1), child: Text(label.$2))
          else
            FilledButton(onPressed: () => Navigator.pop(ctx, 'apply'), child: Text(panelStrings(context).apply)),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (ref.read(WindowsAppRouting.preferences) != before) {
      note(panelStrings(context).changed);
      return;
    }
    if (choice == 'sites') return editSites(initialDirect: direct);
    if (choice == 'apps') {
      if (direct == true) {
        await apps(true);
      } else {
        await showProgramDialog(context, ref);
      }
      return;
    }
    await ref.read(WindowsAppRouting.preferences.notifier).update(next);
    if (!mounted) return;
    if (ref.read(WindowsAppRouting.preferences) != next) {
      note(panelStrings(context).saveMode);
      return;
    }
    if (direct == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(panelStrings(context).restored),
          action: SnackBarAction(
            label: panelStrings(context).undo,
            onPressed: () async {
              if (!mounted) return;
              if (ref.read(WindowsAppRouting.preferences) != next) {
                note(panelStrings(context).changedMode);
                return;
              }
              await ref.read(WindowsAppRouting.preferences.notifier).update(before);
            },
          ),
        ),
      );
    }
  }

  Future<void> editSites({bool? initialDirect, WindowsAppRouting? draft, bool? autoDraft}) async {
    final current = ref.read(WindowsAppRouting.preferences);
    final previousAuto = ref.read(autoScan);
    var draftAuto = autoDraft ?? previousAuto;
    SiteReview? observation;
    void protectShared(SiteReview review, WindowsScan scan) {
      review.protect([
        for (final source in scan.sources.entries)
          if (source.value.keys.any((root) => root != review.site)) source.key,
        for (final page in TabBridge.instance.pages)
          if (page.host != review.site) ...page.deps.keys,
      ]);
    }

    final next = await showDialog<WindowsAppRouting>(
      context: context,
      builder: (_) => Consumer(
        builder: (context, ref, _) => SiteEditor(
          config: draft ?? current,
          hidden: ref.watch(hiddenSites),
          saveHidden: ref.read(changeHiddenSite),
          initialDirect: initialDirect,
          discover: true,
          discoveryRunning: ref.watch(serviceRunningProvider),
          discoveryPort: ref.watch(serviceRunningProvider) && ref.watch(ConfigOptions.enableClashApi)
              ? ref.watch(ConfigOptions.clashApiPort)
              : null,
          onRemoveVpnSite: (host) => observation?.forget(host),
          observe: (sites) => showDialog<Set<String>>(
            context: context,
            builder: (_) => Consumer(
              builder: (context, ref, _) {
                final enabled = ref.watch(serviceRunningProvider) && ref.watch(ConfigOptions.enableClashApi);
                final scan = ref.watch(windowsScan);
                return SiteObservation(
                  sites: sites,
                  known: {...sites, ...current.directSites},
                  onSelection: (picked) {
                    protectShared(picked, scan);
                    observation = picked;
                  },
                  port: enabled ? ref.watch(ConfigOptions.clashApiPort) : null,
                  browserRule: (app) {
                    final saved = ref.read(WindowsAppRouting.preferences);
                    if (saved.isSelective && saved.selected.any((v) => v.toLowerCase() == app)) {
                      return panelStrings(context).browserVpn;
                    }
                    if (saved.excluding && saved.directApps.any((v) => v.toLowerCase() == app)) {
                      return panelStrings(context).browserDirect;
                    }
                    return panelStrings(context).draft;
                  },
                  related: (root, host) => scan.sources[host]?.containsKey(root) ?? false,
                );
              },
            ),
          ),

          scan: ref.watch(windowsScan),
          automatic: autoDraft ?? previousAuto,
          toggle: (v) => draftAuto = v,
        ),
      ),
    );
    if (next == null || !mounted) return;
    if (ref.read(WindowsAppRouting.preferences) != current || ref.read(autoScan) != previousAuto) {
      final choice = await reviewConflict(context, [
        ...next.sites.map((v) => 'VPN · $v'),
        ...next.directSites.map((v) => panelStrings(context).bypass(site: v)),
      ]);
      if (!mounted || choice == null) return;
      if (choice == DraftChoice.reload) return editSites();
      final latest = ref.read(WindowsAppRouting.preferences);
      final merged = latest.editDomains(
        vpn: replayChanges(current.sites, next.sites, latest.sites),
        direct: replayChanges(current.directSites, next.directSites, latest.directSites),
        excludingSites: next.excluding,
      );
      return editSites(draft: merged, autoDraft: draftAuto == previousAuto ? null : draftAuto);
    }
    final review = observation?.saved(current, next);
    if (review != null) protectShared(review, ref.read(windowsScan));
    await ref.read(WindowsAppRouting.preferences.notifier).update(next);
    if (!mounted) return;
    if (ref.read(WindowsAppRouting.preferences) != next) {
      note(panelStrings(context).saveSites);
      return;
    }
    if (draftAuto != previousAuto) {
      await ref.read(autoScan.notifier).update(draftAuto);
      if (mounted && ref.read(autoScan) != draftAuto) note(panelStrings(context).autoFailed);
    }
    if (!mounted || review == null || ref.read(WindowsAppRouting.preferences) != next) return;
    final remove = await showDialog<Set<String>>(
      context: context,
      builder: (_) => Consumer(
        builder: (context, ref, _) {
          final enabled = ref.watch(serviceRunningProvider) && ref.watch(ConfigOptions.enableClashApi);
          return SiteObservation(
            sites: [review.site],
            known: const {},
            review: review,
            related: (_, _) => false,
            port: enabled ? ref.watch(ConfigOptions.clashApiPort) : null,
          );
        },
      ),
    );
    if (!mounted || remove == null || remove.isEmpty) return;
    protectShared(review, ref.read(windowsScan));
    final rollback = review.undo(next, ref.read(WindowsAppRouting.preferences), remove);
    if (rollback == null) {
      note(panelStrings(context).conflict);
      return;
    }
    await ref.read(WindowsAppRouting.preferences.notifier).update(rollback);
    if (mounted) {
      note(
        ref.read(WindowsAppRouting.preferences) == rollback
            ? panelStrings(context).removed(count: next.sites.length - rollback.sites.length)
            : panelStrings(context).failure,
      );
    }
  }

  Future<void> editWifi() async {
    var text = ref.read(trusted).join('\n');
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(panelStrings(context).trustedTitle),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: TextFormField(
            initialValue: text,
            maxLines: 6,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'Home',
              helperText: panelStrings(context).wifiHelp,
              helperMaxLines: 2,
            ),
            onChanged: (v) => text = v,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(panelStrings(context).cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, trustedNetworks(text)),
            child: Text(panelStrings(context).apply),
          ),
        ],
      ),
    );
    if (mounted && result != null) await ref.read(trusted.notifier).update(result);
  }

  Widget item(String title, String hint, IconData icon, VoidCallback? action, {bool opens = false}) => ListTile(
    leading: DesktopGlyph(icon),
    title: Text(title),
    subtitle: hint.isEmpty ? null : Text(hint, maxLines: 2, overflow: TextOverflow.ellipsis),
    onTap: action,
    enabled: action != null,
    trailing: opens && action != null ? const Icon(Icons.chevron_right_rounded) : null,
  );
  Widget section(String title, IconData icon, List<Widget> children) => ExpansionTile(
    key: PageStorageKey(title),
    leading: Icon(icon),
    title: Text(title),
    shape: const Border(),
    collapsedShape: const Border(),
    children: children,
  );

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(serviceRunningProvider);
    final tun = ref.watch(ConfigOptions.serviceMode) == ServiceMode.tun;
    final config = ref.watch(WindowsAppRouting.preferences);
    void openPrograms() {
      showDialog<void>(
        context: context,
        builder: (_) =>
            const Dialog(child: SizedBox(width: 600, height: 620, child: WindowsAppRoutingPage(showSets: true))),
      );
    }

    final appsList = ref.watch(onApps);
    final advertisement = ref.watch(rulesNotifierProvider).where((r) => r.name == 'builtin:blockAds').firstOrNull;
    final warning = ref.watch(notice);
    return Scaffold(
      appBar: AppBar(
        title: Text(panelStrings(context).panel),
        leading: IconButton(
          tooltip: panelStrings(context).home,
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            tooltip: panelStrings(context).mini,
            icon: const Icon(Icons.picture_in_picture_alt_rounded),
            onPressed: ref.read(windowsControl).compact,
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PanelServer(),
                const PanelTimer(),
                if (warning.isNotEmpty)
                  ListTile(
                    title: Text(warning),
                    trailing: IconButton(
                      tooltip: panelStrings(context).dismiss,
                      onPressed: () => ref.read(notice.notifier).state = '',
                      icon: const Icon(Icons.close),
                    ),
                  ),
                if (tun)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                    child: Text(
                      ref
                          .watch(routeApplication)
                          .describe(
                            ref.watch(connectionNotifierProvider).valueOrNull,
                            ref.watch(ConfigOptions.singboxConfigOptions).routeRule,
                          ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                RouteChoices(
                  config: config,
                  tun: tun,
                  programs: () => showProgramDialog(context, ref),
                  web: editSites,
                  exceptions: () => apps(true),
                  reset: () => chooseMode(null),
                  switchMode: chooseMode,
                ),
                const SizedBox(height: 14),
                Card(
                  child: ExpansionTile(
                    key: const PageStorageKey('advanced-vpn'),
                    title: Text(panelStrings(context).advanced),
                    leading: const Icon(Icons.tune_rounded),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    children: [
                      RouteSlots(openPrograms: openPrograms),
                      MaintenanceSection(
                        key: ValueKey(live),
                        manual: [
                          Consumer(
                            builder: (_, ref, _) {
                              if (!ipRequested) {
                                return ListTile(
                                  leading: const Icon(Icons.public),
                                  title: Text(panelStrings(context).external),
                                  subtitle: Text(panelStrings(context).externalHint),
                                  onTap: () {
                                    setState(() => ipRequested = true);
                                    ref.read(ipInfoNotifierProvider.notifier).refresh();
                                  },
                                );
                              }
                              final address = ref.watch(ipInfoNotifierProvider);
                              final info = address.valueOrNull;
                              return ListTile(
                                leading: info == null
                                    ? const Icon(Icons.public)
                                    : IPCountryFlag(countryCode: info.countryCode, size: 30),
                                title: Text(
                                  info == null ? panelStrings(context).external : '${info.ip} · ${info.countryCode}',
                                  maxLines: 2,
                                ),
                                subtitle: Text(
                                  info?.city ??
                                      (address.hasError
                                          ? panelStrings(context).noData
                                          : panelStrings(context).externalHint),
                                ),
                                trailing: IconButton(
                                  tooltip: panelStrings(context).check,
                                  onPressed: address.isLoading
                                      ? null
                                      : ref.read(ipInfoNotifierProvider.notifier).refresh,
                                  icon: const Icon(Icons.refresh_rounded),
                                ),
                              );
                            },
                          ),
                          item(
                            panelStrings(context).ping,
                            probing ? panelStrings(context).checking : ping ?? panelStrings(context).pingHint,
                            Icons.network_check,
                            probing ? null : probes,
                          ),
                          for (final down in [true, false])
                            Consumer(
                              builder: (_, ref, _) {
                                final data = ref.watch(
                                  activeProxyNotifierProvider.select((v) {
                                    final current = v.valueOrNull;
                                    return (
                                      (down ? current?.downloadSpeed : current?.uploadSpeed)?.toInt() ?? 0,
                                      (down ? current?.downloadTesting : current?.uploadTesting) ?? false,
                                    );
                                  }),
                                );
                                return item(
                                  down ? panelStrings(context).download : panelStrings(context).upload,
                                  !live
                                      ? panelStrings(context).needConnection
                                      : data.$2
                                      ? panelStrings(context).checking
                                      : panelStrings(context).speed(
                                          speed: formatBytes(data.$1),
                                          size: ref.watch(ConfigOptions.uploadTestSize),
                                        ),
                                  down ? Icons.download : Icons.upload,
                                  live && !data.$2
                                      ? (down
                                            ? ref.read(activeProxyNotifierProvider.notifier).downloadTest
                                            : ref.read(activeProxyNotifierProvider.notifier).uploadTest)
                                      : null,
                                );
                              },
                            ),
                          item(
                            panelStrings(context).browser,
                            panelStrings(context).browserHint,
                            Icons.open_in_new,
                            () => launchUrl(Uri.https('ipleak.net', '/'), mode: LaunchMode.externalApplication),
                          ),
                        ],
                      ),
                      const UpdateSection(),
                      section(panelStrings(context).servers, Icons.dns_outlined, [
                        const ServerModeTile(),
                        const LocalPorts(),
                      ]),
                      section(panelStrings(context).traffic, Icons.bar_chart, [
                        const LiveChart(),
                        if (live && ref.watch(ConfigOptions.enableClashApi))
                          TrafficTable(
                            key: ValueKey(ref.watch(ConfigOptions.clashApiPort)),
                            port: ref.watch(ConfigOptions.clashApiPort),
                          )
                        else
                          ListTile(title: Text(live ? panelStrings(context).api : panelStrings(context).offline)),
                      ]),
                      section(panelStrings(context).timer, Icons.schedule_rounded, [
                        item(
                          panelStrings(context).sets,
                          panelStrings(context).setsHint,
                          Icons.folder_outlined,
                          openPrograms,
                          opens: true,
                        ),
                        item(
                          panelStrings(context).timerTitle,
                          live ? panelStrings(context).chooseTime : panelStrings(context).first,
                          Icons.timer_outlined,
                          live
                              ? () async {
                                  final minutes = await showDialog<int>(
                                    context: context,
                                    builder: (ctx) => SimpleDialog(
                                      title: Text(panelStrings(context).delay),
                                      children: [
                                        for (final m in [15, 30, 60, 120, 240])
                                          SimpleDialogOption(
                                            onPressed: () => Navigator.pop(ctx, m),
                                            child: Text(panelStrings(context).minutes(value: m)),
                                          ),
                                      ],
                                    ),
                                  );
                                  if (mounted && minutes != null && ref.read(serviceRunningProvider)) {
                                    ref.read(until.notifier).state = DateTime.now().add(Duration(minutes: minutes));
                                  }
                                }
                              : null,
                          opens: true,
                        ),
                        item(
                          panelStrings(context).appStart,
                          appsList.isEmpty
                              ? panelStrings(context).appStartHint
                              : panelStrings(context).appsHint(apps: appsList.join(', ')),
                          Icons.apps,
                          () => apps(false),
                          opens: true,
                        ),
                        if (appsList.isNotEmpty)
                          TextButton(
                            onPressed: () => ref.read(onApps.notifier).update([]),
                            child: Text(panelStrings(context).disableApps),
                          ),
                        SwitchListTile(
                          title: Text(panelStrings(context).wifi),
                          subtitle: Text(
                            [
                              panelStrings(context).wifiHint,
                              if (ref.watch(onWifi)) ref.watch(wifiStatus)?.message ?? panelStrings(context).waitWifi,
                            ].join('\n'),
                          ),
                          value: ref.watch(onWifi),
                          onChanged: ref.read(onWifi.notifier).update,
                        ),
                        item(
                          panelStrings(context).trusted,
                          panelStrings(context).saved(count: ref.watch(trusted).length),
                          Icons.wifi,
                          editWifi,
                          opens: true,
                        ),
                      ]),
                      section(panelStrings(context).protection, Icons.shield_outlined, [
                        SwitchListTile(
                          title: Text(panelStrings(context).podkop),
                          subtitle: Text(
                            tun && config.supportsPodkop
                                ? panelStrings(context).router
                                : tun && config.excluding
                                ? panelStrings(context).routerOff
                                : panelStrings(context).routerMode,
                          ),
                          value: ref.watch(podkop),
                          onChanged: ref.read(podkop.notifier).update,
                        ),
                        if (advertisement != null)
                          SwitchListTile(
                            title: Text(panelStrings(context).ads),
                            subtitle: Text(panelStrings(context).adsHint),
                            value: advertisement.enabled,
                            onChanged: (v) =>
                                ref.read(rulesNotifierProvider.notifier).updateEnabled(v, advertisement.listOrder),
                          ),
                        SwitchListTile(
                          title: Text(panelStrings(context).trackers),
                          subtitle: Text(panelStrings(context).trackersHint),
                          value: ref.watch(privacy),
                          onChanged: ref.read(privacy.notifier).update,
                        ),
                        SwitchListTile(
                          title: Text(panelStrings(context).strict),
                          subtitle: Text(panelStrings(context).strictHint),
                          value: ref.watch(ConfigOptions.strictRoute),
                          onChanged: ref.read(ConfigOptions.strictRoute.notifier).update,
                        ),
                        const FirewallControls(),
                      ]),
                      section(panelStrings(context).appearance, Icons.palette_outlined, [
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Wrap(
                            spacing: 10,
                            children: [
                              for (final color in windowsAccentColors)
                                IconButton.filled(
                                  style: IconButton.styleFrom(
                                    backgroundColor: Color(color),
                                    foregroundColor: Color(color).computeLuminance() > .179
                                        ? Colors.black
                                        : Colors.white,
                                  ),
                                  onPressed: () => ref.read(accent.notifier).update(color),
                                  icon: Icon(ref.watch(accent) == color ? Icons.check : Icons.palette_outlined),
                                ),
                            ],
                          ),
                        ),
                        item(
                          panelStrings(context).top,
                          'Ctrl + Shift + ${ref.watch(keyPair)[1]}',
                          Icons.picture_in_picture_alt,
                          ref.read(windowsControl).compact,
                        ),
                        const ShortcutTile(),
                        const ThemeModePrefTile(),
                      ]),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PanelServer extends ConsumerWidget {
  const PanelServer({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(serviceRunningProvider);
    final server = live ? ref.watch(activeProxyNotifierProvider.select((v) => v.valueOrNull?.tagDisplay)) : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      child: Row(
        children: [
          Icon(
            live ? Icons.verified_user_rounded : Icons.shield_outlined,
            size: 20,
            color: live ? Theme.of(context).colorScheme.primary : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              !live
                  ? panelStrings(context).off
                  : server == null || server.isEmpty
                  ? panelStrings(context).running
                  : server,
              style: Theme.of(context).textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class PanelTimer extends ConsumerWidget {
  const PanelTimer({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final end = ref.watch(until);
    if (end == null) return const SizedBox.shrink();
    final now = ref.watch(localTime).valueOrNull ?? DateTime.now();
    final seconds = math.max(0, end.difference(now).inSeconds);
    return Row(
      children: [
        const SizedBox(width: 8),
        const Icon(Icons.timer_outlined, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            panelStrings(context).until(mins: seconds ~/ 60, secs: seconds % 60),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        TextButton(
          onPressed: () => ref.read(until.notifier).state = null,
          child: Text(panelStrings(context).cancelTimer),
        ),
      ],
    );
  }
}
