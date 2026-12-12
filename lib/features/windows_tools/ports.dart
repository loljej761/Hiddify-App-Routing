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
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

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

class PortPool extends ChangeNotifier {
  final sessions = <int, (String, Process)>{};
  int _epoch = 0;
  bool _closed = false;
  bool starting = false;
  String? error;
  void clear() {
    _epoch++;
    for (final session in sessions.values) {
      session.$2.kill();
    }
    sessions.clear();
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    clear();
    super.dispose();
  }

  Future<void> start(String single, String name, int port) async {
    if (starting || sessions.containsKey(port)) return;
    final epoch = _epoch;
    starting = true;
    error = null;
    notifyListeners();
    Process? child;
    try {
      final config = portConfig(single, port);
      final engine = p.join(p.dirname(Platform.resolvedExecutable), 'HiddifyCoreEngine.exe');
      final proc = await Process.start(engine, ['--disable-color', 'srun', '-c', 'stdin']);
      child = proc;
      if (epoch != _epoch) {
        proc.kill();
        return;
      }
      sessions[port] = (name, proc);
      final ready = Completer<bool>();
      void receive(String line) {
        if (!ready.isCompleted && line.contains('sing-box started')) ready.complete(true);
      }

      for (final source in [proc.stdout, proc.stderr]) {
        source.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen(receive);
      }
      unawaited(
        proc.exitCode.then((code) {
          if (!ready.isCompleted) ready.complete(false);
          if (sessions[port]?.$2 == proc) {
            sessions.remove(port);
            if (code != 0) error = 'Локальный прокси завершил работу.';
            if (!_closed) notifyListeners();
          }
        }),
      );
      proc.stdin.add(utf8.encode(jsonEncode(config)));
      await proc.stdin.close();
      if (!await ready.future.timeout(const Duration(seconds: 15))) throw const OSError();
    } catch (_) {
      child?.kill();
      if (epoch == _epoch) error = 'Не удалось запустить прокси. Проверьте порт и сервер.';
    } finally {
      starting = false;
      if (!_closed) notifyListeners();
    }
  }

  void stop(int port) {
    final session = sessions.remove(port);
    session?.$2.kill();
    notifyListeners();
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
          enabled: list.isNotEmpty && !pool.starting,
          onTap: list.isEmpty || pool.starting
              ? null
              : () async {
                  final profile = ref.read(activeProfileProvider).valueOrNull;
                  if (profile == null) return;
                  var port = 20810;
                  while (pool.sessions.containsKey(port)) {
                    port++;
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
                    await pool.start(single, selected.tagDisplay.isEmpty ? selected.tag : selected.tagDisplay, port);
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(const SnackBar(content: Text('Сервер не удалось извлечь из профиля.')));
                    }
                  }
                },
        ),
        if (pool.starting) const LinearProgressIndicator(),
        if (pool.error != null) ListTile(title: Text(pool.error!)),
        for (final entry in pool.sessions.entries)
          ListTile(
            leading: IconButton(
              tooltip: 'Открыть окно браузера через этот сервер',
              icon: const Icon(Icons.open_in_browser_rounded),
              onPressed: pool.starting ? null : () => openBrowser(context, pool, entry.key),
            ),
            title: Text('127.0.0.1:${entry.key}'),
            subtitle: Text(entry.value.$1),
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

class FirewallControls extends StatefulWidget {
  const FirewallControls({super.key});
  @override
  State<FirewallControls> createState() => _FirewallControlsState();
}

class _FirewallControlsState extends State<FirewallControls> {
  bool busy = false;
  String? status;

  Future<void> change(bool install) async {
    setState(() => busy = true);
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
          title: Text(install ? 'Заблокировать прямой выход?' : 'Снять блокировку?'),
          content: Text(
            install
                ? '$file\n\nПравило брандмауэра Windows запретит этой программе исходящие подключения через текущие физические адаптеры даже после закрытия Hiddify. Новые адаптеры и другие процессы не покрываются. Для отмены нажмите «Снять» или удалите правило Hiddify Routing App Guard в брандмауэре.'
                : 'Будет удалено только правило Hiddify Routing App Guard.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(install ? 'Заблокировать' : 'Снять')),
          ],
        ),
      );
      if (allow != true) return;
      final data = base64Encode(utf8.encode(file ?? ''));
      final task = install
          ? r'''
$path=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('FILE_DATA'))
$adapters=@(Get-NetAdapter -Physical | ForEach-Object { [WildcardPattern]::Escape($_.Name) })
if (!$adapters.Count -or !(Test-Path -LiteralPath $path -PathType Leaf)) {exit 2}
if (Get-NetFirewallRule -Name 'HiddifyRouting-AppGuard-v1' -ErrorAction SilentlyContinue) {exit 3}
New-NetFirewallRule -Name 'HiddifyRouting-AppGuard-v1' -DisplayName 'Hiddify Routing App Guard' -Profile Any -Enabled True -Action Block -Direction Outbound -Program $path -InterfaceAlias $adapters | Out-Null
'''
                .replaceFirst('FILE_DATA', data)
          : "Remove-NetFirewallRule -Name 'HiddifyRouting-AppGuard-v1'";
      final script = r"$ErrorActionPreference='Stop'; " + task;
      final command = script.trim().replaceAll(RegExp(r'[\r\n]+'), '; ').replaceAll("'", "''");
      final result = await Process.run(systemTool(r'WindowsPowerShell\v1.0\powershell.exe'), [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r"$ErrorActionPreference='Stop'; $p=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -Verb RunAs -Wait -PassThru -ArgumentList '-NoProfile -NonInteractive -Command " +
            command +
            r"'; exit $p.ExitCode",
      ]);
      if (!mounted) return;
      setState(
        () => status = result.exitCode == 0
            ? (install ? 'Правило добавлено для $file' : 'Правило удалено.')
            : result.exitCode == 3
            ? 'Сначала снимите предыдущее правило.'
            : 'Изменение не подтверждено. Проверьте брандмауэр и права.',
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
      ListTile(
        title: const Text('Kill Switch для одной программы'),
        subtitle: Text(
          status ??
              'Постоянное правило Windows для выбранного .exe на имеющихся физических адаптерах. Требуются права администратора.',
        ),
      ),
      Wrap(
        children: [
          TextButton(onPressed: busy ? null : () => change(true), child: const Text('Выбрать .exe')),
          TextButton(onPressed: busy ? null : () => change(false), child: const Text('Снять')),
        ],
      ),
    ],
  );
}
