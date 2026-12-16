import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/data/profile_data_providers.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/proxy/data/single_proxy_config.dart';
import 'package:hiddify/features/proxy/overview/proxies_overview_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/local_port.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

final portAssignments = Provider(
  (ref) => LocalPortMap(
    mixed: ref.watch(ConfigOptions.enableMixedPort) ? ref.watch(ConfigOptions.mixedPort) : null,
    clash: ref.watch(ConfigOptions.enableClashApi) ? ref.watch(ConfigOptions.clashApiPort) : null,
  ),
);

final portPool = ChangeNotifierProvider((ref) {
  final pool = PortPool();
  ref.listen(serviceRunningProvider, (_, active) {
    if (!active) pool.clear();
  });
  ref.listen(activeProfileProvider.select((v) => v.valueOrNull?.id), (_, _) => pool.clear());
  return pool;
});

Map<String, dynamic> portConfig(String single, int port) {
  final json = jsonDecode(single) as Map<String, dynamic>;
  final list = (json['outbounds'] as List?)?.cast<Map<String, dynamic>>();
  if (list == null || list.isEmpty || list.first['type'] == 'direct' || list.first['type'] == 'block') {
    throw const FormatException();
  }
  return {
    'log': {'level': 'info'},
    'inbounds': [
      {'type': 'mixed', 'listen': '127.0.0.1', 'listen_port': port},
    ],
    'route': {'final': list.first['tag']},
    'outbounds': list,
    if (json.containsKey('endpoints')) 'endpoints': json['endpoints'],
  };
}

Future<Process> _spawnCore() => Process.start(p.join(p.dirname(Platform.resolvedExecutable), 'HiddifyCoreEngine.exe'), [
  '--disable-color',
  'srun',
  '-c',
  'stdin',
]);

class PortPool extends ChangeNotifier {
  PortPool({
    this.spawn = _spawnCore,
    this.available = canBindLocalPort,
    this.ready = localProxyReady,
    this.timeout = const Duration(seconds: 15),
  });
  final Future<Process> Function() spawn;
  final Future<bool> Function(int) available;
  final Future<bool> Function(int, int) ready;
  final Duration timeout;
  final sessions = <int, (String, Process)>{};
  int _epoch = 0;
  bool _closed = false;
  int? pending;
  Process? _child;
  bool get starting => pending != null;
  String? error;
  void clear() {
    _epoch++;
    pending = null;
    _child?.kill();
    _child = null;
    for (final entry in sessions.values) {
      entry.$2.kill();
    }
    sessions.clear();
    error = null;
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    clear();
    super.dispose();
  }

  Future<void> start(String single, String name, int port, {LocalPortMap ports = const LocalPortMap()}) async {
    if (_closed || starting) return;
    final reserved = [...ports.uses(port), if (sessions.containsKey(port)) 'Отдельный сервер'];
    if (reserved.isNotEmpty || port < 1 || port > 65535) {
      error = reserved.isEmpty ? 'Недопустимый порт' : 'Порт $port уже используется · ${reserved.join(' / ')}';
      notifyListeners();
      return;
    }
    final epoch = ++_epoch;
    pending = port;
    error = null;
    notifyListeners();
    bool current() => !_closed && epoch == _epoch && pending == port;
    try {
      final config = portConfig(single, port);
      if (!await available(port)) {
        if (current()) error = 'Отдельный сервер · порт $port занят или недоступен. Другие подключения сохранены.';
        return;
      }
      if (!current()) return;
      final spawned = spawn();
      unawaited(
        spawned.then<void>((proc) {
          if (!current()) {
            proc.kill();
            return;
          }
          _child = proc;
        }, onError: (Object _) {}),
      );
      final proc = await spawned.timeout(timeout);
      if (!current()) return;
      for (final source in [proc.stdout, proc.stderr]) {
        source.listen((_) {}, onError: (Object _) {});
      }
      var exited = false;
      final exit = proc.exitCode.then((_) {
        exited = true;
        if (sessions[port]?.$2 == proc) {
          sessions.remove(port);
          error = 'Отдельный сервер · процесс на порту $port завершил работу.';
          if (!_closed) notifyListeners();
        }
        return false;
      });
      Future<bool> wait() async {
        proc.stdin.add(utf8.encode(jsonEncode(config)));
        await proc.stdin.close();
        while (current() && !exited) {
          if (await ready(port, proc.pid)) return true;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        return false;
      }

      final ok = await Future.any([exit, wait()]).timeout(timeout);
      if (!current()) return;
      if (!ok || exited) throw const ProcessException('HiddifyCoreEngine', []);
      sessions[port] = (name, proc);
      _child = null;
    } catch (_) {
      if (current()) error = 'Отдельный сервер · порт $port не готов. Проверьте сервер и занятость порта.';
    } finally {
      if (current()) {
        pending = null;
        _child?.kill();
        _child = null;
        notifyListeners();
      }
    }
  }

  void stop(int port) {
    if (pending == port) {
      _epoch++;
      pending = null;
      _child?.kill();
      _child = null;
    }
    sessions.remove(port)?.$2.kill();
    if (!_closed) notifyListeners();
  }
}

List<String> browserArgs(int port, String profile) => [
  '--user-data-dir=$profile',
  '--proxy-server=http://127.0.0.1:$port',
  '--no-first-run',
  '--new-window',
  'about:blank',
];

Future<void> openBrowser(BuildContext context, PortPool pool, int port) async {
  final env = Platform.environment;
  final local = env['LOCALAPPDATA'];
  if (local == null) return;
  const paths = {
    'Chrome': r'Google\Chrome\Application\chrome.exe',
    'Edge': r'Microsoft\Edge\Application\msedge.exe',
    'Яндекс Браузер': r'Yandex\YandexBrowser\Application\browser.exe',
    'Brave': r'BraveSoftware\Brave-Browser\Application\brave.exe',
    'Vivaldi': r'Vivaldi\Application\vivaldi.exe',
    'Opera': r'Opera\opera.exe',
    'Opera GX': r'Opera GX\opera.exe',
  };
  final candidates = <String, String>{};
  for (final root in [
    env['ProgramFiles'],
    env['ProgramFiles(x86)'],
    local,
    p.join(local, 'Programs'),
  ].whereType<String>()) {
    for (final entry in paths.entries) {
      final file = p.join(root, entry.value);
      if (File(file).existsSync()) candidates.putIfAbsent(entry.key, () => file);
    }
  }
  final session = pool.sessions[port];
  final browser = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Отдельное окно браузера'),
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            'Все вкладки нового профиля используют локальный HTTP-прокси. Обычные окна сохраняют свои правила. Закройте отдельное окно до остановки порта.',
          ),
        ),
        if (candidates.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Браузер Chromium не найден. Укажите прокси вручную в настройках браузера.'),
          ),
        for (final name in candidates.keys)
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, name), child: Text(name)),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
      ],
    ),
  );
  if (browser == null || !context.mounted || session == null || pool.sessions[port] != session) return;
  try {
    if (!await pool.ready(port, session.$2.pid) || !context.mounted || pool.sessions[port] != session) return;
    final folder = p.join(local, 'HiddifyRouting', 'Browsers', browser, '$port');
    await Process.start(candidates[browser]!, browserArgs(port, folder), mode: ProcessStartMode.detached);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не удалось открыть браузер.')));
    }
  }
}

class LocalPorts extends ConsumerWidget {
  const LocalPorts({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pool = ref.watch(portPool);
    final ports = ref.watch(portAssignments);
    final live = ref.watch(serviceRunningProvider);
    final conflicts = ports.conflicts(pool.sessions.keys);
    final list =
        ref
            .watch(proxiesOverviewNotifierProvider)
            .valueOrNull
            ?.items
            .where((i) => !i.isGroup && i.isVisible)
            .toList() ??
        [];
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.hub_outlined),
          title: const Text('Отдельные серверы'),
          subtitle: const Text(
            'Запустите локальный порт и укажите его как HTTP или SOCKS5 в нужной программе. Порты доступны локальным программам до отключения VPN.',
          ),
          trailing: const Icon(Icons.add),
          enabled: live && list.isNotEmpty && !pool.starting,
          onTap: !live || list.isEmpty || pool.starting
              ? null
              : () async {
                  final profile = ref.read(activeProfileProvider).valueOrNull;
                  if (profile == null) return;
                  var port = 20810;
                  while (port < 20842 &&
                      (pool.sessions.containsKey(port) ||
                          ports.uses(port).isNotEmpty ||
                          !await canBindLocalPort(port))) {
                    port++;
                  }
                  if (!context.mounted) return;
                  if (port >= 20842) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Отдельный сервер · нет свободного порта в диапазоне 20810–20841')),
                    );
                    return;
                  }
                  final choice = await showDialog<int>(
                    context: context,
                    builder: (ctx) => SimpleDialog(
                      title: Text('Сервер для 127.0.0.1:$port'),
                      children: [
                        for (final (i, server) in list.indexed)
                          SimpleDialogOption(
                            onPressed: () => Navigator.pop(ctx, i),
                            child: Text(server.tagDisplay.isEmpty ? server.tag : server.tagDisplay),
                          ),
                      ],
                    ),
                  );
                  if (choice == null || !context.mounted) return;
                  try {
                    final raw = await ref.read(profilePathResolverProvider).file(profile.id).readAsString();
                    final selected = list[choice];
                    final single = singleProxyConfig(selected.tag, host: selected.host, port: selected.port, raw: raw);
                    if (single == null) throw const FormatException();
                    if (!context.mounted ||
                        !ref.read(serviceRunningProvider) ||
                        ref.read(activeProfileProvider).valueOrNull?.id != profile.id) {
                      return;
                    }
                    await pool.start(
                      single,
                      selected.tagDisplay.isEmpty ? selected.tag : selected.tagDisplay,
                      port,
                      ports: ref.read(portAssignments),
                    );
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(const SnackBar(content: Text('Сервер не удалось извлечь из профиля.')));
                    }
                  }
                },
        ),
        for (final conflict in conflicts) ListTile(dense: true, title: Text(conflict)),
        if (pool.pending case final int pending)
          ListTile(
            title: Text('Запускается · 127.0.0.1:$pending'),
            subtitle: const LinearProgressIndicator(),
            trailing: IconButton(
              tooltip: 'Отменить запуск',
              onPressed: () => pool.stop(pending),
              icon: const Icon(Icons.close),
            ),
          ),
        if (pool.error != null) ListTile(title: Text(pool.error!)),
        for (final entry in pool.sessions.entries)
          ListTile(
            leading: IconButton(
              tooltip: 'Открыть окно браузера через этот сервер',
              icon: const Icon(Icons.open_in_browser_rounded),
              onPressed: () => openBrowser(context, pool, entry.key),
            ),
            title: Text('127.0.0.1:${entry.key}'),
            subtitle: Text('Работает · ${entry.value.$1}'),
            trailing: IconButton(
              tooltip: 'Остановить',
              onPressed: () => pool.stop(entry.key),
              icon: const Icon(Icons.stop_circle_outlined),
            ),
          ),
      ],
    );
  }
}

const guardName = 'HiddifyRouting-AppGuard-v1';
const guardTitle = 'Hiddify Routing App Guard';
const guardScope =
    'Постоянное правило Windows для одного .exe на текущих физических адаптерах. Действует и после закрытия Hiddify. Новые адаптеры и дочерние процессы не охватываются.';

enum GuardResult { added, removed, exists, missing, unconfirmed }

String guardCommand(String? file) {
  final data = base64Encode(utf8.encode(file ?? ''));
  const common = r'''
$ErrorActionPreference='Stop'
$name='GUARD_ID'
$title='GUARD_TITLE'
function Get-AppGuardRule {
  Get-NetFirewallRule -PolicyStore PersistentStore | Where-Object { $_.Name -eq $name }
}
$before=@(Get-AppGuardRule)
''';
  final operation = file != null
      ? r'''
if($before.Count -ne 0){exit 3}
$path=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('FILE_DATA'))
$adapters=@(Get-NetAdapter -Physical | ForEach-Object { [WildcardPattern]::Escape($_.Name) })
if (!$adapters.Count -or !(Test-Path -LiteralPath $path -PathType Leaf)) {exit 2}
New-NetFirewallRule -PolicyStore PersistentStore -Name $name -DisplayName $title -Profile Any -Enabled True -Action Block -Direction Outbound -Program $path -InterfaceAlias $adapters | Out-Null
$after=@(Get-AppGuardRule)
if($after.Count -ne 1 -or $after[0].DisplayName -ne $title -or $after[0].Enabled -ne 'True' -or $after[0].Action -ne 'Block' -or $after[0].Direction -ne 'Outbound'){exit 2}
$apps=@($after[0] | Get-NetFirewallApplicationFilter)
if($apps.Count -ne 1 -or $apps[0].Program -ne $path){exit 2}
exit 10
'''
            .replaceFirst('FILE_DATA', data)
      : r'''
if($before.Count -eq 0){exit 4}
if($before.Count -ne 1 -or $before[0].DisplayName -ne $title -or $before[0].Action -ne 'Block' -or $before[0].Direction -ne 'Outbound'){exit 2}
Remove-NetFirewallRule -PolicyStore PersistentStore -Name $name
$after=@(Get-AppGuardRule)
if($after.Count -ne 0){exit 2}
exit 11
''';
  return (common + operation).replaceFirst('GUARD_ID', guardName).replaceFirst('GUARD_TITLE', guardTitle);
}

Future<GuardResult> changeGuard(String? file) async {
  final script = guardCommand(file);
  final encoded = base64Encode([
    for (final unit in script.codeUnits) ...[unit & 255, unit >> 8],
  ]);
  final result = await Process.run(systemTool(r'WindowsPowerShell\v1.0\powershell.exe'), [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    r"$ErrorActionPreference='Stop'; $p=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -Verb RunAs -Wait -PassThru -ArgumentList '-NoProfile -NonInteractive -EncodedCommand " +
        encoded +
        r"'; exit $p.ExitCode",
  ]);
  return guardOutcome(result.exitCode, install: file != null);
}

GuardResult guardOutcome(int code, {required bool install}) => switch (code) {
  10 when install => GuardResult.added,
  11 when !install => GuardResult.removed,
  3 when install => GuardResult.exists,
  4 when !install => GuardResult.missing,
  _ => GuardResult.unconfirmed,
};

class FirewallControls extends StatefulWidget {
  const FirewallControls({super.key, this.apply = changeGuard});
  final Future<GuardResult> Function(String?) apply;
  @override
  State<FirewallControls> createState() => _FirewallControlsState();
}

class _FirewallControlsState extends State<FirewallControls> {
  bool busy = false;
  String? status;

  Future<void> change(bool install) async {
    setState(() {
      busy = true;
      status = null;
    });
    try {
      String? file;
      if (install) {
        final choice = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['exe']);
        file = choice?.files.single.path;
        if (file == null) return;
        if (!p.windows.isAbsolute(file) ||
            p.extension(file).toLowerCase() != '.exe' ||
            file.startsWith(r'\\') ||
            file.contains('*')) {
          throw const FormatException();
        }
      }
      if (!mounted) return;
      final allow = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(install ? 'Заблокировать прямой выход?' : 'Снять правило $guardTitle?'),
          content: Text(
            install
                ? '$file\n\nПравило брандмауэра Windows запретит этой программе исходящие подключения через текущие физические адаптеры даже после закрытия Hiddify. Новые адаптеры и другие процессы не покрываются. Для отмены нажмите «Снять правило App Guard» или удалите правило Hiddify Routing App Guard в брандмауэре.'
                : 'Будет удалено только правило $guardTitle ($guardName). Программа снова сможет выходить напрямую.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(install ? 'Заблокировать' : 'Снять')),
          ],
        ),
      );
      if (allow != true) return;
      final result = await widget.apply(file);
      if (!mounted) return;
      setState(
        () => status = switch (result) {
          GuardResult.added => 'Добавление правила для $file подтверждено.',
          GuardResult.removed => 'Удаление правила $guardTitle подтверждено.',
          GuardResult.exists => 'Правило с таким именем уже существует. Проверьте его в брандмауэре Windows.',
          GuardResult.missing => 'Правило $guardTitle не найдено.',
          GuardResult.unconfirmed => 'Изменение не подтверждено. Проверьте правило в брандмауэре Windows.',
        },
      );
    } catch (_) {
      if (mounted) setState(() => status = 'Ошибка изменения правила Windows.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const ListTile(
        title: Text('Блокировка прямого выхода для одной программы'),
        subtitle: Text('$guardScope Требуются права администратора.'),
      ),
      if (status != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(status!)),
      Wrap(
        children: [
          TextButton(onPressed: busy ? null : () => change(true), child: const Text('Выбрать .exe')),
          TextButton(onPressed: busy ? null : () => change(false), child: const Text('Снять правило App Guard')),
        ],
      ),
    ],
  );
}
