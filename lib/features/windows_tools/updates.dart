import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/core/widget/desktop_landscape.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/window/notifier/window_notifier.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/route_backup.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart' show autoScan;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:win32/win32.dart' as win;

export 'package:hiddify/features/windows_tools/route_backup.dart' show routingBackup;

const revision = 15;
const routingBase = '5.9.15';
// Order is explicit. Never infer compatibility from a larger upstream version.
const supportedBases = [routingBase];
int releaseOrder(String tag, int number) {
  final branch = supportedBases.indexOf(tag.substring(1, tag.lastIndexOf('-r')));
  return branch * 1000000 + number;
}

const currentTag = 'v$routingBase-r$revision';
final currentOrder = releaseOrder(currentTag, revision);

String? _registered(String name) => using((arena) {
  final key = r'Software\Microsoft\Windows\CurrentVersion\Uninstall\HiddifyAppRouting'.toNativeUtf16(allocator: arena);
  final data = arena<Uint16>(32768);
  final size = arena<Uint32>()..value = 65536;
  final status = win.RegGetValue(
    win.HKEY_LOCAL_MACHINE,
    key,
    name.toNativeUtf16(allocator: arena),
    win.RRF_RT_REG_SZ,
    nullptr,
    data.cast(),
    size,
  );
  return status == win.ERROR_SUCCESS ? data.cast<Utf16>().toDartString() : null;
});
bool ownInstallation(
  String directory, {
  required bool uninstaller,
  required String? location,
  required String? command,
}) {
  if (!uninstaller || location == null || command == null || !p.windows.isAbsolute(location)) return false;
  final expected = p.windows.join(directory, 'Uninstall.exe');
  return p.windows.equals(directory, location) &&
      (command.toLowerCase() == '"$expected"'.toLowerCase() || command.toLowerCase() == expected.toLowerCase());
}

bool _installed() {
  if (!Platform.isWindows) return false;
  final dir = File(Platform.resolvedExecutable).parent.path;
  return ownInstallation(
    dir,
    uninstaller: File(p.join(dir, 'Uninstall.exe')).existsSync(),
    location: _registered('InstallLocation'),
    command: _registered('UninstallString'),
  );
}

final installedBuild = _installed();
const portableName = 'Hiddify-App-Routing-Windows-x64.zip';

const installerName = 'Hiddify-App-Routing-Setup-x64.exe';
final automatic = PreferencesNotifier.create<bool, bool>('windows-release-check', false);

class ReleaseStatus {
  const ReleaseStatus({this.items = const [], this.checked, this.error, this.loading = false});
  final List<WinRelease> items;
  final DateTime? checked;
  final String? error;
  final bool loading;
  String get message {
    if (loading) return items.isEmpty ? 'Проверяем обновления…' : 'Проверяем обновления… Показан предыдущий список.';
    if (error != null) return items.isEmpty ? error! : '$error Показан устаревший список.';
    if (checked == null) return '';
    if (items.isEmpty) return 'Не найдены сборки Windows с контрольной суммой.';
    return items.first.order > currentOrder
        ? 'Доступна версия ${items.first.tag}.'
        : 'Более свежих сборок Windows нет.';
  }
}

final releaseChecks = StateNotifierProvider<ReleaseChecks, ReleaseStatus>((ref) => ReleaseChecks(ref));

class ReleaseChecks extends StateNotifier<ReleaseStatus> {
  ReleaseChecks(this.ref) : super(const ReleaseStatus());
  final Ref ref;
  Future<bool>? _active;
  Future<bool> check() => _active ??= _check().whenComplete(() => _active = null);
  Future<bool> _check() async {
    final old = state;
    state = ReleaseStatus(items: old.items, checked: old.checked, loading: true);
    try {
      final list = await ref.read(fetchWindowsReleases)();
      if (!mounted) return false;
      state = ReleaseStatus(items: List.unmodifiable(list), checked: DateTime.now());
      final banner = ref.read(notice);
      if (list.isNotEmpty && list.first.order > currentOrder) {
        if (banner.isEmpty || banner.startsWith('Доступно обновление ')) {
          ref.read(notice.notifier).state = 'Доступно обновление ${list.first.tag} · О программе';
        }
      } else if (banner.startsWith('Доступно обновление ')) {
        ref.read(notice.notifier).state = '';
      }
      return true;
    } catch (e) {
      if (mounted) {
        state = ReleaseStatus(
          items: old.items,
          checked: old.checked,
          error: switch (e) {
            final UpdateIssue issue => issue.message,
            final ReleaseLimit limit => limit.message,
            TimeoutException() => 'Время ожидания истекло. Повторите проверку позже.',
            SocketException() => 'Нет соединения с GitHub. Проверьте подключение.',
            _ => UpdateIssue.listing.message,
          },
        );
      }
      return false;
    }
  }
}

final updateScheduler = Provider<void>((ref) {
  if (!ref.watch(automatic)) return;
  var disposed = false;
  Future<void> check() async {
    try {
      final prefs = ref.read(sharedPreferencesProvider).requireValue;
      final last = prefs.getInt('windows-release-date') ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now >= last && now - last < const Duration(days: 1).inMilliseconds) return;
      if (!await ref.read(releaseChecks.notifier).check() || disposed) return;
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

enum UpdateIssue implements Exception {
  limit('Лимит запросов GitHub исчерпан. Повторите позже.'),
  denied('GitHub отказал в доступе. Проверьте доступ к репозиторию.'),
  listing('Не удалось получить список выпусков. Повторите проверку позже.'),
  cancelled('Загрузка отменена.'),
  transfer('Не удалось скачать файл. Проверьте соединение и повторите загрузку.'),
  length('Размер файла не совпадает. Скачайте обновление заново.'),
  hash('SHA-256 не совпадает. Не запускайте файл. Повторите загрузку.');

  const UpdateIssue(this.message);
  final String message;
}

UpdateIssue responseIssue(int status, {required bool listing, String? remaining, String? retry}) {
  if (status == 429 || (status == 403 && (remaining == '0' || retry != null))) return UpdateIssue.limit;
  if (status == 403) return UpdateIssue.denied;
  return listing ? UpdateIssue.listing : UpdateIssue.transfer;
}

class ReleaseLimit implements Exception {
  const ReleaseLimit(this.until);
  final DateTime until;
  String get message =>
      'Лимит GitHub исчерпан. Повторите после ${until.toLocal().toString().substring(0, 16)} по местному времени.';
}

DateTime? nextReleaseCheck(DateTime now, {String? reset, String? retry}) {
  final seconds = int.tryParse(retry ?? '');
  if (seconds != null && seconds > 0 && seconds <= 86400) return now.add(Duration(seconds: seconds));
  final epoch = int.tryParse(reset ?? '');
  final current = now.millisecondsSinceEpoch ~/ 1000;
  if (epoch == null || epoch <= current || epoch > current + 86400) return null;
  return DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
}

void _checkStatus(HttpClientResponse response, {required bool listing}) {
  if (response.statusCode == 200) return;
  final problem = responseIssue(
    response.statusCode,
    listing: listing,
    remaining: response.headers.value('x-ratelimit-remaining'),
    retry: response.headers.value('retry-after'),
  );
  if (problem == UpdateIssue.limit) {
    final next = nextReleaseCheck(
      DateTime.now(),
      reset: response.headers.value('x-ratelimit-reset'),
      retry: response.headers.value('retry-after'),
    );
    if (next != null) throw ReleaseLimit(next);
  }
  throw problem;
}

class WinRelease {
  const WinRelease(this.version, this.tag, this.digest, this.size, this.asset);
  final int version;
  int get order => releaseOrder(tag, version);
  final String asset;
  final String tag;
  final String digest;
  final int size;
  static List<WinRelease> parse(List<dynamic> data, {bool portable = false}) {
    final result = <WinRelease>[];
    for (final item in data.whereType<Map>()) {
      if (item['draft'] != false || item['assets'] is! List) continue;
      final tag = item['tag_name'].toString();
      final m = RegExp(r'^v([0-9]+\.[0-9]+\.[0-9]+)-r([1-9]\d{0,5})$').firstMatch(tag);
      if (m == null || !supportedBases.contains(m[1])) continue;
      for (final file in (item['assets'] as List).whereType<Map>()) {
        if (file['name'] != (portable ? portableName : installerName) || file['state'] != 'uploaded') continue;
        final hash = file['digest'].toString();
        final size = file['size'];
        if (!RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(hash) || size is! int || size <= 0 || size > 256 * 1024 * 1024) {
          continue;
        }
        result.add(WinRelease(int.parse(m[2]!), tag, hash.substring(7), size, portable ? portableName : installerName));
        break;
      }
    }
    return result..sort((a, b) => b.order.compareTo(a.order));
  }

  static Future<List<WinRelease>> fetch() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse('${Constants.githubReleasesApiUrl}?per_page=30'));
      request.followRedirects = false;
      final response = await request.close().timeout(const Duration(seconds: 15));
      _checkStatus(response, listing: true);
      final body = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 15));
      final data = jsonDecode(body);
      if (data is! List) throw UpdateIssue.listing;
      return parse(data, portable: !installedBuild);
    } on FormatException {
      throw UpdateIssue.listing;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> verify(File file) async {
    if (await file.length() != size) throw UpdateIssue.length;
    if ((await sha256.bind(file.openRead()).first).toString() != digest) throw UpdateIssue.hash;
  }

  Future<File> download(ReleaseTransfer job) async {
    final folder = await (await getTemporaryDirectory()).createTemp('Hiddify-$tag-');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    job.client = client;
    try {
      job.ensureActive();
      final uri = Uri.parse('${Constants.githubUrl}/releases/download/$tag/$asset');
      final req = await client.getUrl(uri);
      final response = await req.close().timeout(const Duration(seconds: 30));
      _checkStatus(response, listing: false);
      return await saveVerified(folder, response, job: job);
    } catch (_) {
      await removeEmptyDownload(folder);
      rethrow;
    } finally {
      job.client = null;
      client.close(force: true);
    }
  }

  Future<File> saveVerified(Directory folder, Stream<List<int>> response, {ReleaseTransfer? job}) async {
    if (asset != installerName && asset != portableName) throw UpdateIssue.transfer;
    final file = File(p.join(folder.path, asset));
    job?.ensureActive();
    await file.create(exclusive: true);
    try {
      var bytes = 0;
      final output = await file.open(mode: FileMode.write);
      try {
        await for (final chunk in response.timeout(const Duration(seconds: 30))) {
          job?.ensureActive();
          bytes += chunk.length;
          if (bytes > size) throw UpdateIssue.length;
          await output.writeFrom(chunk);
          job?.progress(bytes);
        }
      } finally {
        await output.close();
      }
      job?.ensureActive();
      if (bytes != size) throw UpdateIssue.length;
      await verify(file);
      job?.ensureActive();
      return file;
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }
}

Future<void> removeEmptyDownload(Directory folder) async {
  try {
    if (await folder.exists() && await folder.list().isEmpty) await folder.delete();
  } on FileSystemException {
    // A concurrent file in this directory belongs to another operation.
  }
}

class ReleaseTransfer {
  ReleaseTransfer(this.progress);
  final ValueChanged<int> progress;
  HttpClient? client;
  bool cancelled = false;
  void ensureActive() {
    if (cancelled) throw UpdateIssue.cancelled;
  }

  void cancel() {
    cancelled = true;
    client?.close(force: true);
  }
}

class TransferState {
  const TransferState({this.release, this.bytes = 0, this.file, this.error});
  final WinRelease? release;
  final int bytes;
  final File? file;
  final String? error;
  bool get active => release != null && file == null && error == null;
}

final transfers = StateNotifierProvider<Transfers, TransferState>((ref) => Transfers());

class Transfers extends StateNotifier<TransferState> {
  Transfers() : super(const TransferState());
  ReleaseTransfer? _job;
  void cancel() => _job?.cancel();
  @override
  void dispose() {
    cancel();
    super.dispose();
  }

  Future<void> start(WinRelease release) async {
    if (_job != null) return;
    final job = ReleaseTransfer((bytes) {
      if (mounted && bytes != state.bytes) state = TransferState(release: release, bytes: bytes);
    });
    _job = job;
    state = TransferState(release: release);
    try {
      final file = await release.download(job);
      if (mounted) state = TransferState(release: release, bytes: release.size, file: file);
    } catch (e) {
      if (mounted) {
        final error = job.cancelled
            ? UpdateIssue.cancelled.message
            : switch (e) {
                final UpdateIssue issue => issue.message,
                final ReleaseLimit limit => limit.message,
                FileSystemException() => 'Ошибка записи файла. Проверьте права и свободное место.',
                _ => UpdateIssue.transfer.message,
              };
        state = TransferState(release: release, error: error);
      }
    } finally {
      _job = null;
    }
  }
}

final fetchWindowsReleases = Provider((ref) => WinRelease.fetch);

class UpdateSection extends ConsumerStatefulWidget {
  const UpdateSection({super.key, this.compact = false});
  final bool compact;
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
    } on ReleaseLimit catch (limit) {
      result = limit.message;
    } on UpdateIssue catch (issue) {
      result = issue.message;
    } on TimeoutException {
      result = 'Время ожидания истекло. Проверьте подключение и повторите попытку.';
    } on SocketException {
      result = 'Нет соединения с GitHub. Проверьте интернет и повторите попытку.';
    } on RestoreFailure catch (failure) {
      result = failure.rolledBack
          ? 'Восстановление прервано. Возвращены прежние значения.'
          : 'Не удалось вернуть часть настроек. Проверьте копию и доступ к диску.';
    } on FileSystemException {
      result = 'Не удалось открыть или записать файл. Проверьте свободное место и права доступа.';
    } on HttpException {
      result = 'Соединение с GitHub прервалось. Повторите попытку.';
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
          scrollable: true,
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
          ],
        ),
      ) ??
      false;
  Future<void> backup({bool beforeUpdate = false}) async {
    final prefs = ref.read(sharedPreferencesProvider).requireValue;
    final raw = RouteBackup.capture(prefs.get);
    if (!await prefs.setString(beforeUpdate ? upgradeSlot : manualSlot, raw)) throw const FileSystemException();
  }

  Future<String> restore(String slot) async {
    final prefs = ref.read(sharedPreferencesProvider).requireValue;
    final raw = prefs.getString(slot);
    if (raw == null) throw const FormatException();
    final copy = RouteBackup.parse(raw);
    final before = {for (final key in copy.values.keys) key: prefs.get(key)};
    final network = copy.values.keys.any(autoKeys.contains);
    var allow = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          title: const Text('Вернуть настройки?'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Копия от ${copy.date.toLocal().toString().substring(0, 16)}. Состав · ${copy.values.keys.map((k) => backupNames[k]).join(', ')}.',
              ),
              const Text(
                'Профили, ключ браузера и сети Wi-Fi не затрагиваются. Правила могут потребовать переподключения.',
              ),
              if (network)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: allow,
                  onChanged: (v) => refresh(() => allow = v == true),
                  title: const Text('Восстановить автоподключение и фоновые проверки'),
                  subtitle: const Text(
                    'Может запустить сетевые запросы. Без отметки эти настройки останутся прежними.',
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Вернуть')),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true) return '';
    if (prefs.get(slot) != raw || before.entries.any((e) => prefs.get(e.key) != e.value)) {
      return 'Настройки изменились. Откройте копию повторно.';
    }
    final keys = await copy.apply(
      prefs.get,
      (key, value) => switch (value) {
        null => prefs.remove(key),
        final String v => prefs.setString(key, v),
        final int v => prefs.setInt(key, v),
        final bool v => prefs.setBool(key, v),
        _ => throw const FormatException(),
      },
      allowNetwork: allow,
    );
    if (!mounted) return '';
    if (keys.contains('windows-app-routing')) ref.invalidate(WindowsAppRouting.preferences);
    if (keys.contains('windows-app-routing-sets')) ref.invalidate(WindowsAppRouting.savedSets);
    if (keys.contains('windows-vpn-at-login-apps')) ref.invalidate(WindowsAppRouting.startupApps);
    if (keys.contains('windows-route-presets')) ref.invalidate(routePresets);
    if (keys.contains('windows-shortcuts')) ref.invalidate(keyPair);
    if (keys.contains('windows-accent')) ref.invalidate(accent);
    if (keys.contains('windows-podkop')) ref.invalidate(podkop);
    if (keys.contains('windows-game')) ref.invalidate(game);
    if (keys.contains('windows-backup')) ref.invalidate(autoBackup);
    if (keys.contains('windows-trackers')) ref.invalidate(privacy);
    if (keys.contains('windows-launch-apps')) ref.invalidate(onApps);
    if (keys.contains('windows-auto-site-scan')) ref.invalidate(autoScan);
    if (keys.contains('windows-release-check')) ref.invalidate(automatic);
    return keys.isEmpty ? 'Изменений нет.' : 'Настройки восстановлены.';
  }

  Future<String> prepare(WinRelease release, File file) async {
    if (release.asset == portableName) {
      await release.verify(file);
      if (!mounted) return '';
      await backup(beforeUpdate: true);
      await Process.start(p.windows.join(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'explorer.exe'), [
        '/select,',
        file.path,
      ]);
      return 'Копия настроек сохранена. Открыта папка загрузки.';
    }
    if (!await confirm(
          'Установить ${release.tag}?',
          'SHA-256 совпадает с GitHub. Подпись издателя не подтверждена. Сохраним копию настроек панели и закроем Hiddify. VPN отключится.',
          'Установить',
        ) ||
        !mounted) {
      return '';
    }
    await backup(beforeUpdate: true);
    if (!mounted) return '';
    await release.verify(file);
    if (!mounted) return '';
    final closer = ref.read(windowNotifierProvider.notifier);
    if (!await launchUrl(Uri.file(file.path), mode: LaunchMode.externalApplication)) throw const FileSystemException();
    await closer.exit();
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(releaseChecks);
    final list = status.items;
    final transfer = ref.watch(transfers);
    final ready = transfer.file;
    final target = transfer.release;
    final blocked = busy || status.loading || transfer.active;
    final checked = status.checked?.toLocal();
    final stamp = checked == null ? '' : ' · ${checked.toString().substring(0, 16)}';
    final prefs = ref.watch(sharedPreferencesProvider).valueOrNull;
    final previous = list.where((e) => e.order < currentOrder).firstOrNull;
    final update = list.where((e) => e.order > currentOrder).firstOrNull;
    final actions = <Widget>[
      ListTile(
        leading: MediaQuery.sizeOf(context).width < 460 ? null : const DesktopGlyph(Icons.system_update_alt_rounded),
        title: const Text('Проверить обновления'),
        subtitle: Text('Windows x64${installedBuild ? '' : ' · Portable'}$stamp'),
        trailing: status.loading
            ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.refresh_rounded),
        onTap: blocked
            ? null
            : () {
                setState(() => message = '');
                ref.read(releaseChecks.notifier).check();
              },
      ),
      if (status.message.isNotEmpty) ListTile(dense: true, title: Text(status.message)),
      if (update != null && !(ready != null && target?.tag == update.tag))
        ListTile(
          title: Text('Скачать обновление ${update.tag}'),
          onTap: blocked || status.error != null ? null : () => ref.read(transfers.notifier).start(update),
        ),
      if (transfer.active && target != null)
        ListTile(
          title: Text('Загрузка ${target.tag} · ${transfer.bytes} из ${target.size} Б'),
          subtitle: LinearProgressIndicator(value: transfer.bytes / target.size),
          trailing: IconButton(
            tooltip: 'Отменить загрузку',
            icon: const Icon(Icons.close),
            onPressed: ref.read(transfers.notifier).cancel,
          ),
        ),
      if (transfer.error != null) ListTile(title: Text(transfer.error!)),
      if (ready != null && target != null)
        ListTile(
          title: Text('Скачано ${target.tag} · текущая версия $currentTag'),
          subtitle: Text(
            target.asset == portableName
                ? 'ZIP проверен по SHA-256. Подпись издателя не подтверждена. Обновление не установлено. Откройте папку, закройте Hiddify через трей, сохраните hiddify_portable_data и распакуйте ZIP отдельно. После запуска проверьте версию в «О программе».'
                : 'SHA-256 совпадает. Подпись издателя не подтверждена.',
          ),
          onTap: blocked ? null : () => perform(() => prepare(target, ready)),
          trailing: Icon(target.asset == portableName ? Icons.folder_open : Icons.install_desktop),
        ),
      if (ready != null) SelectableText(ready.parent.path),
      if (previous != null && !(ready != null && target?.tag == previous.tag))
        ListTile(
          title: Text('Вернуться к ${previous.tag}'),
          subtitle: Text(installedBuild ? 'Скачать предыдущий установщик Windows' : 'Скачать предыдущий ZIP Windows'),
          onTap: blocked || status.error != null ? null : () => ref.read(transfers.notifier).start(previous),
        ),
      if (prefs != null)
        SwitchListTile(
          title: const Text('Проверять обновления раз в день'),
          subtitle: const Text('Включая тестовые версии. Установка с подтверждением.'),
          value: ref.watch(automatic),
          onChanged: ref.read(automatic.notifier).update,
        ),
      if (busy) const ListTile(title: Text('Подождите…')),
      if (message.isNotEmpty) ListTile(title: Text(message)),
    ];
    if (widget.compact) return Column(mainAxisSize: MainAxisSize.min, children: actions);
    return ExpansionTile(
      title: const Text('Обновления и восстановление'),
      leading: const Icon(Icons.system_update_alt),
      children: [
        ListTile(
          title: const Text('Обновления · О программе'),
          subtitle: Text(
            transfer.active
                ? 'Загрузка · ${transfer.bytes} Б'
                : ready != null
                ? 'Скачано ${target?.tag}'
                : status.message.isEmpty
                ? currentTag
                : status.message,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () {
            final router = GoRouter.of(context);
            if (Navigator.of(context).canPop()) Navigator.pop(context);
            router.goNamed('about');
          },
        ),
        if (message.isNotEmpty) ListTile(title: Text(message)),
        ListTile(
          title: const Text('Сохранить настройки панели'),
          subtitle: const Text('Ручная копия отдельно от копии перед обновлением. Без профилей и паролей.'),
          onTap: busy
              ? null
              : () => perform(() async {
                  await backup();
                  return 'Копия сохранена.';
                }),
        ),
        for (final slot in [manualSlot, upgradeSlot, legacySlot])
          if (prefs?.containsKey(slot) == true)
            ListTile(
              title: Text(
                slot == manualSlot
                    ? 'Восстановить настройки панели'
                    : slot == upgradeSlot
                    ? 'Копия перед обновлением'
                    : 'Копия прежнего формата',
              ),
              onTap: busy ? null : () => perform(() => restore(slot)),
            ),
      ],
    );
  }
}
