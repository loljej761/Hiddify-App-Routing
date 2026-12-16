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
import 'package:hiddify/features/windows_tools/server_mode.dart';
import 'package:hiddify/features/windows_tools/windows_wifi.dart';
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
String encodeRoute(WindowsAppRouting route) => route.encodePreset();
WindowsAppRouting loadRoute(String data, WindowsAppRouting current) => current.applyPreset(data);

final keyPair = PreferencesNotifier.create<String, String>(
  'windows-shortcuts',
  'KM',
  validator: (v) => RegExp(r'^[A-Z]{2}$').hasMatch(v) && v[0] != v[1],
);
const windowsAccentColors = [0xff087f7a, 0xff2258c5, 0xff8549bb, 0xffc24665, 0xffad5b05];
final accent = PreferencesNotifier.create<int, int>('windows-accent', windowsAccentColors.first);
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

final wifiStatus = StateProvider<WifiStatus?>((_) => null);

final serverMode = Provider((ref) => ServerMode.fromFlags(ref.watch(game), ref.watch(autoBackup)));
final savingMode = StateProvider<bool>((_) => false);
final saveServerMode = Provider(
  (ref) => (ServerMode mode) async {
    if (ref.read(savingMode)) return false;
    ref.read(savingMode.notifier).state = true;
    final oldBackup = ref.read(autoBackup);
    final nextBackup = mode == ServerMode.fallback;
    final nextGame = mode == ServerMode.automatic;
    try {
      if (oldBackup != nextBackup) await ref.read(autoBackup.notifier).update(nextBackup);
      if (ref.read(autoBackup) != nextBackup) return false;
      if (ref.read(game) != nextGame) await ref.read(game.notifier).update(nextGame);
      if (ref.read(game) != nextGame) {
        if (oldBackup != nextBackup) await ref.read(autoBackup.notifier).update(oldBackup);
        return false;
      }
      return true;
    } finally {
      ref.read(savingMode.notifier).state = false;
    }
  },
);
final monitorGroups = Provider((ref) {
  if (ref.watch(_watchFallback)) ref.listen(proxiesOverviewNotifierProvider, (_, _) {});
  return true;
});

enum WatchJob {
  apps(4),
  wifi(32),
  fallback(4);

  const WatchJob(this.seconds);
  final int seconds;
}

// One wake-up for all due jobs. Advance from now, never replay missed ticks after sleep.
class WatchSchedule {
  final _due = <WatchJob, DateTime>{};
  DateTime? get next => _due.values.fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
  void configure(WatchJob job, bool enabled, DateTime now, {bool immediate = false}) {
    if (!enabled) {
      _due.remove(job);
    } else if (immediate) {
      _due[job] = now;
    } else {
      _due.putIfAbsent(job, () => now.add(const Duration(seconds: 4)));
    }
  }

  Set<WatchJob> take(DateTime now) {
    final jobs = <WatchJob>{};
    for (final job in _due.keys.toList()) {
      final left = _due[job]!.difference(now);
      if (left > Duration.zero && left <= Duration(seconds: job.seconds)) continue;
      jobs.add(job);
      _due[job] = now.add(Duration(seconds: job.seconds));
    }
    return jobs;
  }
}

final _watchFallback = Provider(
  (ref) => ref.watch(serverMode) == ServerMode.fallback && ref.watch(serviceRunningProvider),
);
final windowsControl = Provider((ref) {
  ref.listen(monitorGroups, (_, _) {});
  final control = WindowsControl(ref);
  ref.listen(serverMode, (_, _) {
    control.tried = false;
    control.retryAt = null;
  });
  ref.onDispose(control.close);
  ref.listen(until, (_, end) => control.schedule(end));
  ref.listen(serviceRunningProvider, (_, running) {
    if (!running) ref.read(until.notifier).state = null;
    control.tried = false;
  });
  ref.listen(onApps, (old, apps) {
    control.launches.retain(apps);
    control.watch(WatchJob.apps, apps.isNotEmpty, immediate: old != null);
  }, fireImmediately: true);
  ref.listen(onWifi, (old, enabled) {
    if (old != null) control.resetWifi();
    control.watch(WatchJob.wifi, enabled, immediate: old != null);
  }, fireImmediately: true);
  ref.listen(_watchFallback, (_, enabled) => control.watch(WatchJob.fallback, enabled), fireImmediately: true);
  return control;
});

/// Tracks presence per executable, not process count. Keep the original spelling in core rules.
class WindowsLaunchEvents {
  Set<String> _active = {};
  Set<String> _keys(Iterable<String> names) =>
      names.where(WindowsAppRouting.isExecutable).map((name) => name.toLowerCase()).toSet();
  void retain(Iterable<String> watched) => _active.retainAll(_keys(watched));
  bool update(Iterable<String> watched, Iterable<String> running) {
    final next = _keys(watched).intersection(_keys(running));
    final launched = next.any((key) => !_active.contains(key));
    _active = next;
    return launched;
  }
}

enum BackgroundIssue {
  processes('Не удалось получить список программ. Проверьте доступ к процессам.'),
  wifi('Не удалось определить сеть Wi-Fi. Проверьте доступ к сведениям о сети.'),
  connection('Не удалось запустить VPN. Проверьте профиль и подключитесь вручную.'),
  server('Не удалось сменить сервер. Выберите доступный сервер вручную.'),
  route('Для автоподключения выберите режим VPN и непустой маршрут.');

  const BackgroundIssue(this.message);
  final String message;
}

class BackgroundNotices {
  final _last = <BackgroundIssue, DateTime>{};
  bool allow(BackgroundIssue issue, DateTime now) {
    final previous = _last[issue];
    if (previous != null && !now.isBefore(previous) && now.difference(previous) < const Duration(minutes: 1)) {
      return false;
    }
    _last[issue] = now;
    return true;
  }
}

class WindowsControl {
  WindowsControl(
    this.ref, {
    this.fitBounds = accessibleBounds,
    this.processReader = runningWindowsApps,
    this.wifiReader = readWindowsWifi,
    this.clock = DateTime.now,
  });
  final Future<List<String>> Function() processReader;
  bool _baselineApps = false;
  bool _baselineWifi = false;
  int _stopGeneration = 0;
  final Ref ref;
  Timer? timer;
  final DateTime Function() clock;
  final _jobs = WatchSchedule();
  void watch(WatchJob job, bool enabled, {bool immediate = false}) {
    _jobs.configure(job, enabled, clock(), immediate: immediate);
    _arm();
  }

  void _arm() {
    timer?.cancel();
    timer = null;
    final next = _jobs.next;
    if (next == null || closed || scanning) return;
    timer = Timer(next.difference(clock()), () {
      if (closed || scanning) return;
      final due = _jobs.take(clock());
      if (due.isEmpty) {
        _arm();
        return;
      }
      unawaited(
        scan(
          wifi: due.contains(WatchJob.wifi),
          apps: due.contains(WatchJob.apps),
          fallback: due.contains(WatchJob.fallback),
        ),
      );
    });
  }

  Timer? stop;
  bool scanning = false;
  bool closed = false;
  bool tried = false;
  String? lastServer;
  DateTime? retryAt;
  final launches = WindowsLaunchEvents();
  final Future<WifiReading> Function() wifiReader;
  int _wifiEpoch = 0;
  WifiEvents networks = WifiEvents();
  void resetWifi() {
    _wifiEpoch++;
    _baselineWifi = false;
    networks = WifiEvents();
    ref.read(wifiStatus.notifier).state = null;
  }

  final Future<Rect> Function(Rect) fitBounds;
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
        _stopGeneration++;
        _baselineApps = ref.read(onApps).isNotEmpty;
        _baselineWifi = ref.read(onWifi);
        // Never toggle an error or a disconnected session into a new connection.
        final state = ref.read(connectionNotifierProvider);
        if (state is AsyncData<ConnectionStatus> && state.value.isRunning) {
          unawaited(ref.read(connectionNotifierProvider.notifier).toggleConnection());
        }
      });
    }
  }

  bool _resizing = false;
  Future<void> compact() async {
    if (_resizing || closed) return;
    _resizing = true;
    try {
      await _resize();
    } finally {
      _resizing = false;
    }
  }

  Future<void> _resize() async {
    if (!ref.read(mini)) {
      wasMax = await windowManager.isMaximized();
      wasTop = await windowManager.isAlwaysOnTop();
      if (wasMax) await windowManager.unmaximize();
      final current = await windowManager.getBounds();
      bounds = current;
      final compactBounds = await fitBounds(current.topLeft & const Size(380, 254));
      ref.read(mini.notifier).state = true;
      await windowManager.setMinimumSize(const Size(320, 210));
      await windowManager.setBounds(compactBounds);
      await windowManager.setAlwaysOnTop(true);
    } else {
      await windowManager.setAlwaysOnTop(wasTop);
      await windowManager.setMinimumSize(minimumWindowSize);
      // Display work areas may change while compact, e.g. after undocking.
      final previous = bounds;
      if (previous != null) await windowManager.setBounds(await fitBounds(previous));
      if (wasMax) await windowManager.maximize();
      ref.read(mini.notifier).state = false;
    }
  }

  final _notices = BackgroundNotices();
  void _report(BackgroundIssue issue) {
    if (!closed && _notices.allow(issue, DateTime.now())) ref.read(notice.notifier).state = issue.message;
  }

  Future<void> scan({bool wifi = false, bool apps = true, bool fallback = true}) async {
    if (scanning || closed) return;
    scanning = true;
    var stage = BackgroundIssue.processes;
    try {
      final generation = _stopGeneration;
      final names = apps ? ref.read(onApps) : const <String>[];
      final running = names.isEmpty ? const <String>[] : await processReader();
      if (closed || generation != _stopGeneration) return;
      var unknown = false;
      if (wifi && ref.read(onWifi)) {
        stage = BackgroundIssue.wifi;
        final epoch = _wifiEpoch;
        final result = await wifiReader();
        if (closed || generation != _stopGeneration) return;
        if (epoch == _wifiEpoch && ref.read(onWifi)) {
          ref.read(wifiStatus.notifier).state = result.status;
          unknown = networks.update(result, ref.read(trusted));
          if (_baselineWifi && (result.status == WifiStatus.connected || result.status == WifiStatus.offline)) {
            unknown = false;
            _baselineWifi = false;
          }
        }
      }
      // A late snapshot must not re-enable a trigger removed while Wi-Fi was queried.
      stage = BackgroundIssue.processes;
      var launch = false;
      if (apps && identical(names, ref.read(onApps))) {
        launch = launches.update(names, running) && !_baselineApps;
        _baselineApps = false;
      }
      stage = BackgroundIssue.connection;
      final status = ref.read(connectionNotifierProvider).valueOrNull;
      if (status is Disconnected && (launch || unknown) && ref.read(activeProfileProvider).valueOrNull != null) {
        if (ref.read(ConfigOptions.serviceMode) != ServiceMode.tun ||
            ref.read(WindowsAppRouting.preferences).needsSelection) {
          _report(BackgroundIssue.route);
          return;
        }
        await ref.read(connectionNotifierProvider.notifier).toggleConnection();
      } else if (fallback &&
          status != null &&
          status.isRunning &&
          !ref.read(savingMode) &&
          ref.read(serverMode) == ServerMode.fallback) {
        stage = BackgroundIssue.server;
        final group = ref.read(proxiesOverviewNotifierProvider).valueOrNull;
        if (group == null || !group.selectable) return;
        if (group.selected != lastServer) {
          lastServer = group.selected;
          tried = false;
          retryAt = null;
        }
        if (automaticSelected(group) || (tried && retryAt == null) || (retryAt?.isAfter(DateTime.now()) ?? false)) {
          return;
        }
        if (shouldFailOver(ref.read(serverMode), group)) {
          tried = true;
          retryAt = DateTime.now().add(const Duration(minutes: 1));
          final result = await ref.read(proxyRepositoryProvider).selectProxy(group.tag, lowestGroupTag).run();
          if (result.isRight()) retryAt = null;
          if (!closed && result.isLeft()) {
            _report(BackgroundIssue.server);
          }
        }
      }
    } catch (_) {
      _report(stage);
    } finally {
      scanning = false;
      _arm();
    }
  }
}
