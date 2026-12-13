import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/window/notifier/window_notifier.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

const revision = 12;
const portableName = 'Hiddify-App-Routing-Windows-x64.zip';
bool get installedBuild => File(p.join(File(Platform.resolvedExecutable).parent.path, 'Uninstall.exe')).existsSync();
const installerName = 'Hiddify-App-Routing-Setup-x64.exe';
final automatic = PreferencesNotifier.create<bool, bool>('windows-release-check', false);
final releases = StateProvider<List<WinRelease>>((ref) => const []);
final updateScheduler = Provider<void>((ref) {
  if (!ref.watch(automatic)) return;
  var disposed = false;
  Future<void> check() async {
    try {
      final prefs = ref.read(sharedPreferencesProvider).requireValue;
      final last = prefs.getInt('windows-release-date') ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now >= last && now - last < const Duration(days: 1).inMilliseconds) return;
      final list = await WinRelease.fetch();
      if (disposed || list.isEmpty) return;
      ref.read(releases.notifier).state = list;
      if (list.first.version > revision) {
        ref.read(notice.notifier).state =
            'Доступно обновление r${list.first.version} · Дополнительные настройки → Обновления';
      }
      await prefs.setInt('windows-release-date', now);
    } catch (_) {
      /* Manual check reports network errors. */
    }
  }

  final first = Timer(const Duration(seconds: 15), check);
  final daily = Timer.periodic(const Duration(days: 1), (_) => unawaited(check()));
  ref.onDispose(() {
    disposed = true;
    first.cancel();
    daily.cancel();
  });
});

class WinRelease {
  const WinRelease(this.version, this.tag, this.digest, this.size, this.asset);
  final int version;
  final String asset;
  final String tag;
  final String digest;
  final int size;
  static List<WinRelease> parse(List<dynamic> data, {bool portable = false}) {
    final result = <WinRelease>[];
    for (final item in data.whereType<Map>()) {
      if (item['draft'] != false || item['assets'] is! List) continue;
      final tag = item['tag_name'].toString();
      final m = RegExp(r'^v5\.9\.15-r([1-9]\d{0,5})$').firstMatch(tag);
      if (m == null) continue;
      for (final file in (item['assets'] as List).whereType<Map>()) {
        if (file['name'] != (portable ? portableName : installerName) || file['state'] != 'uploaded') continue;
        final hash = file['digest'].toString();
        final size = file['size'];
        if (!RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(hash) || size is! int || size <= 0 || size > 256 * 1024 * 1024) {
          continue;
        }
        result.add(WinRelease(int.parse(m[1]!), tag, hash.substring(7), size, portable ? portableName : installerName));
        break;
      }
    }
    return result..sort((a, b) => b.version.compareTo(a.version));
  }

  static Future<List<WinRelease>> fetch() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse('${Constants.githubReleasesApiUrl}?per_page=30'));
      request.followRedirects = false;
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw const HttpException('Releases unavailable');
      final body = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 15));
      return parse(jsonDecode(body) as List, portable: !installedBuild);
    } finally {
      client.close(force: true);
    }
  }

  Future<File> download() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    final folder = await (await getTemporaryDirectory()).createTemp('Hiddify-$tag-');
    final file = File(p.join(folder.path, asset));
    try {
      final uri = Uri.parse('${Constants.githubUrl}/releases/download/$tag/$asset');
      final req = await client.getUrl(uri);
      final response = await req.close().timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) throw const HttpException('Download failed');
      var bytes = 0;
      final out = file.openWrite();
      try {
        await for (final chunk in response.timeout(const Duration(seconds: 30))) {
          bytes += chunk.length;
          if (bytes > size) throw const FormatException();
          out.add(chunk);
          if (bytes % 1048576 < chunk.length) await out.flush();
        }
      } finally {
        await out.close();
      }
      if (bytes != size || (await sha256.bind(file.openRead()).first).toString() != digest) {
        throw const FormatException();
      }
      return file;
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}

// Settings only. No account data, server URLs, passwords, Wi-Fi names or logs.
const _keys = [
  'windows-route-presets',
  'windows-app-routing',
  'windows-app-routing-sets',
  'windows-vpn-at-login-apps',
  'windows-shortcuts',
  'windows-accent',
  'windows-podkop',
  'windows-game',
  'windows-backup',
  'windows-trackers',
  'windows-launch-apps',
];
const _snapshot = 'routing-backup-v1';

Map<String, Object> routingBackup(Object? Function(String) get) {
  final saved = <String, Object>{};
  for (final key in _keys) {
    final value = get(key);
    if (value is String || value is bool || value is int) saved[key] = value!;
  }
  return saved;
}

class UpdateSection extends ConsumerStatefulWidget {
  const UpdateSection({super.key});
  @override
  ConsumerState<UpdateSection> createState() => _Updates();
}

class _Updates extends ConsumerState<UpdateSection> {
  bool busy = false;
  String message = '';
  Future<void> perform(Future<String> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = '';
    });
    var result = '';
    try {
      result = await task();
    } on FormatException {
      result = 'Файл не прошёл проверку или копия повреждена. Изменения остановлены.';
    } catch (_) {
      result = 'Операция не завершена. Проверьте подключение к GitHub и доступ к файлам.';
    } finally {
      if (mounted) {
        setState(() {
          message = result;
          busy = false;
        });
      }
    }
  }

  Future<bool> confirm(String title, String detail, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
          ],
        ),
      ) ??
      false;
  Future<void> backup() async {
    final prefs = ref.read(sharedPreferencesProvider).requireValue;
    final info = {'date': DateTime.now().toIso8601String(), 'values': routingBackup(prefs.get)};
    if (!await prefs.setString(_snapshot, jsonEncode(info))) throw const FileSystemException();
  }

  Future<String> restore() async {
    if (!await confirm(
          'Вернуть настройки?',
          'Текущие правила, наборы и настройки панели будут заменены последней копией. VPN может переподключиться.',
          'Вернуть',
        ) ||
        !mounted) {
      return '';
    }
    final prefs = ref.read(sharedPreferencesProvider).requireValue;
    final data = (jsonDecode(prefs.getString(_snapshot)!) as Map)['values'] as Map;
    for (final k in _keys) {
      final v = data[k];
      final ok = switch (v) {
        null => await prefs.remove(k),
        final String s => await prefs.setString(k, s),
        final int i => await prefs.setInt(k, i),
        final bool b => await prefs.setBool(k, b),
        _ => false,
      };
      if (!ok) throw const FileSystemException();
    }
    if (!mounted) return '';
    ref.invalidate(WindowsAppRouting.preferences);
    ref.invalidate(WindowsAppRouting.savedSets);
    ref.invalidate(WindowsAppRouting.startupApps);
    ref.invalidate(routePresets);
    ref.invalidate(keyPair);
    ref.invalidate(accent);
    ref.invalidate(podkop);
    ref.invalidate(game);
    ref.invalidate(autoBackup);
    ref.invalidate(privacy);
    ref.invalidate(onApps);
    return 'Настройки восстановлены.';
  }

  Future<String> prepare(WinRelease release) async {
    final file = await release.download();
    if (!mounted) return '';
    if (release.asset == portableName) {
      await backup();
      await Process.start(p.windows.join(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'explorer.exe'), [
        '/select,',
        file.path,
      ]);
      return 'ZIP проверен. Копия настроек сохранена. Закройте Hiddify через трей и распакуйте ZIP поверх текущих файлов, сохранив папку hiddify_portable_data.';
    }
    if (!await confirm(
          'Установить ${release.tag}?',
          'SHA-256 совпадает с GitHub. Установщик без подписи издателя. Сохраним копию настроек панели и закроем Hiddify. VPN отключится.',
          'Установить',
        ) ||
        !mounted) {
      return '';
    }
    await backup();
    if (!mounted) return '';
    if ((await sha256.bind(file.openRead()).first).toString() != release.digest) throw const FormatException();
    if (!mounted) return '';
    final closer = ref.read(windowNotifierProvider.notifier);
    if (!await launchUrl(Uri.file(file.path), mode: LaunchMode.externalApplication)) throw const FileSystemException();
    await closer.exit();
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(releases);
    final prefs = ref.watch(sharedPreferencesProvider).requireValue;
    final previous = list.where((e) => e.version < revision).firstOrNull;
    final update = list.where((e) => e.version > revision).firstOrNull;
    return ExpansionTile(
      title: const Text('Обновления и восстановление'),
      leading: const Icon(Icons.system_update_alt),
      children: [
        SwitchListTile(
          title: const Text('Проверять GitHub раз в день'),
          subtitle: const Text('Включая тестовые версии Windows. Установка с подтверждением.'),
          value: ref.watch(automatic),
          onChanged: ref.read(automatic.notifier).update,
        ),
        ListTile(
          title: const Text('Проверить обновления'),
          subtitle: Text(installedBuild ? 'Windows x64 · r$revision' : 'Windows x64 · Portable r$revision'),
          trailing: const Icon(Icons.refresh),
          onTap: busy
              ? null
              : () => perform(() async {
                  final data = await WinRelease.fetch();
                  if (!mounted) return '';
                  ref.read(releases.notifier).state = data;
                  if (data.isEmpty) return 'Не найдены сборки Windows с контрольной суммой.';
                  return data.first.version > revision ? 'Доступна новая версия.' : 'Более свежих сборок Windows нет.';
                }),
        ),
        if (update != null)
          ListTile(
            title: Text('Скачать обновление ${update.tag}'),
            onTap: busy ? null : () => perform(() => prepare(update)),
          ),
        if (previous != null)
          ListTile(
            title: Text('Вернуться к ${previous.tag}'),
            subtitle: Text(installedBuild ? 'Скачать предыдущий установщик Windows' : 'Скачать предыдущий ZIP Windows'),
            onTap: busy ? null : () => perform(() => prepare(previous)),
          ),
        ListTile(
          title: const Text('Сохранить настройки панели'),
          subtitle: const Text('Одна локальная копия. Не включает VPN-профили и пароли.'),
          onTap: busy
              ? null
              : () => perform(() async {
                  await backup();
                  return 'Копия сохранена.';
                }),
        ),
        if (prefs.containsKey(_snapshot))
          ListTile(title: const Text('Восстановить настройки панели'), onTap: busy ? null : () => perform(restore)),
        if (busy) const ListTile(title: Text('Подождите…')),
        if (message.isNotEmpty) ListTile(title: Text(message)),
      ],
    );
  }
}
