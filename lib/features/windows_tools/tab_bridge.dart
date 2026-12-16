import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/hidden_sites.dart';
import 'package:hiddify/features/windows_tools/local_port.dart';
import 'package:hiddify/features/windows_tools/site_icon.dart';
import 'package:hiddify/features/windows_tools/site_input.dart' show publicSuffix;
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

class BrowserPage {
  BrowserPage(this.host, this.deps, this.icon);
  final DateTime seen = DateTime.now();
  final String host;
  final Map<String, bool> deps;
  final Uint8List? icon;
  static String? domain(Object? value) {
    if (value is! String || value.length > 253) return null;
    try {
      final names = WindowsAppRouting.domains(value);
      return names.length == 1 && names.single == value ? value : null;
    } on FormatException {
      return null;
    }
  }

  static List<BrowserPage> parse(String message) {
    final rows = jsonDecode(message);
    if (rows is! List || rows.length > 100) throw const FormatException();
    final result = <BrowserPage>[];
    for (final row in rows) {
      if (row is! Map) continue;
      final host = domain(row['host']);
      final entries = row['deps'];
      if (host == null || entries is! List || entries.length > 64) continue;
      final deps = <String, bool>{};
      for (final item in entries) {
        if (item is! List || item.length != 2 || item[1] is! bool) continue;
        final h = domain(item.first);
        if (h != null) deps[h] = item[1] as bool;
      }
      Uint8List? icon;
      final data = row['icon'];
      if (data is String && data.length <= 8000) {
        try {
          final bytes = base64Decode(data);
          final view = ByteData.sublistView(bytes);
          if (bytes.length >= 24 &&
              view.getUint32(0) == 0x89504e47 &&
              view.getUint32(16) <= 64 &&
              view.getUint32(20) <= 64) {
            icon = bytes;
          }
        } on FormatException {
          /* Use the bundled logo. */
        }
      }
      result.add(BrowserPage(host, deps, icon));
    }
    return result;
  }
}

typedef TabEvidence = ({String root, bool failed, DateTime seen});

class TabSuggestion {
  TabSuggestion(this.host);
  final String host;
  Uint8List? icon;
  bool open = false;
  final events = <TabEvidence>[];
  bool get failed => events.any((e) => e.failed);
  String? get source => events.where((e) => e.failed).firstOrNull?.root ?? events.firstOrNull?.root;
  bool get analytics => covered(host, const [
    'google-analytics.com',
    'googletagmanager.com',
    'mc.yandex.ru',
    'doubleclick.net',
    'analytics.google.com',
  ]);
  String details(String? html) {
    final failures = <String>{
      for (final event in events)
        if (event.failed) event.root,
    };
    final loaded = <String>{
      for (final event in events)
        if (!event.failed) event.root,
    };
    return [
      if (analytics) 'Возможная аналитика',
      if (failures.isNotEmpty) 'Ошибка запроса · ${failures.join(', ')}',
      if (loaded.isNotEmpty) 'Загружается страницей · ${loaded.join(', ')}',
      if (open) 'Открытая вкладка',
      if (html != null) 'Упомянут в коде · $html',
    ].join('\n');
  }
}

List<TabSuggestion> suggestTabs(
  Iterable<BrowserPage> pages,
  Set<String> sites, {
  Iterable<String> staticHosts = const [],
}) {
  bool included(String value) {
    var host = value;
    while (true) {
      if (sites.contains(host)) return true;
      final dot = host.indexOf('.');
      if (dot < 0) return false;
      host = host.substring(dot + 1);
    }
  }

  final found = <String, TabSuggestion>{};
  TabSuggestion get(String host) => found.putIfAbsent(host, () => TabSuggestion(host));
  for (final page in pages) {
    if (!included(page.host)) {
      final item = get(page.host);
      item.open = true;
      item.icon ??= page.icon;
      continue;
    }
    for (final e in page.deps.entries) {
      if (included(e.key)) continue;
      get(e.key).events.add((root: page.host, failed: e.value, seen: page.seen));
    }
  }
  for (final host in staticHosts) {
    if (!included(host)) get(host);
  }
  return [
    ...found.values.where((e) => e.failed),
    ...found.values.where((e) => !e.failed && e.events.isNotEmpty),
    ...found.values.where((e) => e.events.isEmpty),
  ];
}

const extensionFiles = ['manifest.json', 'setup.html', 'setup.js', 'tabs.js'];
Future<Directory> prepareBrowserPackage(Directory privateFolder) async {
  final files = <String, String>{
    for (final name in extensionFiles) name: await rootBundle.loadString('extensions/chromium/$name'),
  };
  final chrome = jsonDecode(files['manifest.json']!) as Map<String, dynamic>;
  final version = chrome['version'] as String;
  if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) throw const FormatException();
  final firefox = {
    ...chrome,
    'permissions': (chrome['permissions'] as List).where((v) => v != 'favicon').toList(),
    'background': {
      'scripts': ['tabs.js'],
    },
    'browser_specific_settings': {
      'gecko': {
        'id': 'tabs@hiddify-routing.local',
        'data_collection_permissions': {
          'required': ['none'],
        },
      },
    },
  };
  final expected = <String, String>{
    for (final variant in ['Chromium', 'Firefox'])
      for (final entry in files.entries)
        p.join(variant, entry.key): variant == 'Firefox' && entry.key == 'manifest.json'
            ? const JsonEncoder.withIndent('  ').convert(firefox)
            : entry.value,
  };
  await privateFolder.create(recursive: true);
  final name = 'Extension-$version';
  var dir = Directory(p.join(privateFolder.path, name));
  // Never merge with old embedded-key folders or overwrite modified installations.
  if (await dir.exists()) {
    final found = await dir.list(recursive: true, followLinks: false).toList();
    var same = found.length == expected.length + 2;
    for (final entity in found) {
      final relative = p.relative(entity.path, from: dir.path);
      if (entity is Directory && ['Firefox', 'Chromium'].contains(relative)) continue;
      if (entity is! File || expected[relative] == null || await entity.readAsString() != expected[relative]) {
        same = false;
        break;
      }
    }
    if (same) return dir;
    dir = await privateFolder.createTemp('$name-');
  }
  for (final entry in expected.entries) {
    final file = File(p.join(dir.path, entry.key));
    await file.create(recursive: true, exclusive: true);
    await file.writeAsString(entry.value);
  }
  return dir;
}

class TabBridge extends ChangeNotifier {
  static final instance = TabBridge();
  Map<String, Uint8List>? _icons;
  Uint8List? iconFor(String host) {
    final index = _icons ??= {
      for (final page in pages)
        if (page.icon != null) page.host: page.icon!,
    };
    return index[host];
  }

  @override
  void notifyListeners() {
    _icons = null;
    super.notifyListeners();
  }

  final _pages = <WebSocket, List<BrowserPage>>{};
  Iterable<BrowserPage> get pages => _pages.values.expand((e) => e);
  bool get connected => _pages.isNotEmpty;
  bool configured = false;
  String? error;
  HttpServer? _server;
  TabBridge({this.directory, this.port = browserBridgePort});
  final Directory? directory;
  final int port;
  bool busy = false;
  bool _started = false;
  int _generation = 0;
  final _clients = <WebSocket>{};
  String? _activeKey;
  String get status =>
      error ??
      (busy
          ? 'Настройка подключения…'
          : connected
          ? 'Браузер подключён'
          : !configured
          ? 'Браузер не привязан'
          : _server == null
          ? 'Связь остановлена'
          : 'Ожидание браузера');

  void startOnce() {
    if (!_started && !busy) {
      _started = true;
      unawaited(start());
    }
  }

  Directory get folder =>
      directory ?? Directory(p.join(Platform.environment['LOCALAPPDATA']!, 'HiddifyRouting', 'Tabs'));
  Future<void> _stop() async {
    _generation++;
    _activeKey = null;
    final server = _server;
    _server = null;
    _pages.clear();
    for (final socket in _clients) {
      unawaited(socket.close());
    }
    _clients.clear();
    notifyListeners();
    await server?.close(force: true);
  }

  Future<void> start({bool install = false, bool rotate = false, bool revoke = false, bool reconnect = false}) async {
    if (busy || (directory == null && (!Platform.isWindows || Platform.environment.containsKey('FLUTTER_TEST')))) {
      return;
    }
    busy = true;
    error = null;
    notifyListeners();
    try {
      final file = File(p.join(folder.path, 'pair.key'));
      if (rotate || revoke || reconnect) await _stop();
      configured = await file.exists();
      if (revoke) {
        if (configured) await file.delete();
        configured = false;
        return;
      }
      if (!configured || rotate) {
        if (_server != null) await _stop();
        if (!install && !rotate) return;
        await folder.create(recursive: true);
        final temp = await folder.createTemp('pair-');
        try {
          final next = File(p.join(temp.path, 'pair.key'));
          await next.writeAsString(randomKey(), flush: true);
          await next.rename(file.path);
        } finally {
          await temp.delete(recursive: true);
        }
        configured = true;
      }
      final String key;
      try {
        key = await file.readAsString();
        if (key.length != 44 || base64Decode(key).length != 32) throw const FormatException();
      } on FormatException {
        await _stop();
        error = 'Ключ привязки повреждён. Смените ключ и подключите браузер заново.';
        return;
      }
      if (_activeKey != null && _activeKey != key) await _stop();
      if (_server == null) {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
        _server = server;
        _activeKey = key;
        server.idleTimeout = const Duration(seconds: 5);
        server.listen(
          (request) => unawaited(accept(request, key)),
          onError: (Object _) {
            if (server != _server) return;
            error = 'Связь с браузером прервана. Повторите подключение.';
            unawaited(_stop());
          },
        );
      }
      if (install) {
        final package = await prepareBrowserPackage(folder);
        if (!await launchUrl(Uri.directory(package.path), mode: LaunchMode.externalApplication)) {
          error = 'Не удалось открыть папку расширения в Проводнике.';
        }
      }
    } on SocketException {
      error = 'Мост браузера · порт $port занят или недоступен. Проверьте Mixed и Clash API.';
    } catch (_) {
      error = revoke
          ? 'Привязку не удалось удалить. Проверьте доступ к папке.'
          : 'Проверьте доступ к папке и ключ привязки.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  static String randomKey() {
    final random = Random.secure();
    return base64Encode(List.generate(32, (_) => random.nextInt(256)));
  }

  Future<void> accept(HttpRequest request, String key) async {
    final generation = _generation;
    WebSocket? socket;
    Timer? timeout;
    try {
      final origin = request.headers.value('origin') ?? '';
      if (request.uri.path != '/tabs' ||
          !RegExp(r'^(chrome|moz)-extension://[a-z0-9-]+$').hasMatch(origin) ||
          !WebSocketTransformer.isUpgradeRequest(request) ||
          _clients.length >= 8) {
        request.response.statusCode = 403;
        await request.response.close();
        return;
      }
      final ws = socket = await WebSocketTransformer.upgrade(request, compression: CompressionOptions.compressionOff);
      if (generation != _generation || _clients.length >= 8) return;
      _clients.add(ws);
      timeout = Timer(const Duration(seconds: 5), () => unawaited(ws.close()));
      String sign(String input) => base64Encode(Hmac(sha256, utf8.encode(key)).convert(utf8.encode(input)).bytes);
      String? expected;
      await for (final message in ws) {
        if (generation != _generation || message is! String || message.length > 480000) break;
        if (expected == null) {
          if (!RegExp(r'^[a-f0-9-]{36}$').hasMatch(message)) break;
          final challenge = randomKey();
          final pair = '$message $challenge';
          expected = sign('browser $pair');
          ws.add('$challenge ${sign('app $pair')}');
        } else if (!_pages.containsKey(ws)) {
          if (message != expected) break;
          timeout.cancel();
          ws.pingInterval = const Duration(seconds: 20);
          _pages[ws] = [];
          notifyListeners();
        } else {
          if (message == 'ping') {
            ws.add('pong');
            continue;
          }
          _pages[ws] = BrowserPage.parse(message);
          notifyListeners();
        }
      }
    } catch (_) {
      /* Discard malformed or disconnected clients without logging domains. */
    } finally {
      timeout?.cancel();
      if (socket != null) {
        _clients.remove(socket);
        if (_pages.remove(socket) != null) notifyListeners();
        unawaited(socket.close());
      }
    }
  }
}

Future<void> setupBrowser(BuildContext context, TabBridge bridge) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Подключить браузер'),
      scrollable: true,
      content: SizedBox(
        width: 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListenableBuilder(
              listenable: bridge,
              builder: (context, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(bridge.status),
                  if (bridge.configured || bridge.error != null)
                    Wrap(
                      children: [
                        TextButton(
                          onPressed: bridge.busy ? null : () => bridge.start(reconnect: true),
                          child: const Text('Переподключить'),
                        ),
                        for (final rotate in [true, false])
                          TextButton(
                            onPressed: bridge.busy
                                ? null
                                : () async {
                                    final confirmed = await showDialog<bool>(
                                      context: context,
                                      builder: (dialog) => AlertDialog(
                                        title: Text(rotate ? 'Сменить ключ?' : 'Отключить браузеры?'),
                                        content: Text(
                                          rotate
                                              ? 'Все браузеры отключатся. Выберите новый pair.key в каждом расширении.'
                                              : 'Ключ на этом ПК будет удалён. Для повторного подключения потребуется новая привязка.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () => Navigator.pop(dialog, false),
                                            child: const Text('Отмена'),
                                          ),
                                          FilledButton(
                                            onPressed: () => Navigator.pop(dialog, true),
                                            child: const Text('Подтвердить'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirmed == true && context.mounted) {
                                      await bridge.start(rotate: rotate, revoke: !rotate);
                                    }
                                  },
                            child: Text(rotate ? 'Сменить ключ' : 'Отключить браузеры'),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            const Text(
              'Необязательно. Расширение передаёт на этот ПК домены и значки обычных вкладок, связанные домены и ошибки запросов. Поиск по адресу работает отдельно.',
            ),
            const SizedBox(height: 12),
            const Text(
              '1. Chrome или Edge → Расширения → Режим разработчика → Загрузить распакованное. Выберите папку Chromium.',
            ),
            const SizedBox(height: 8),
            const Text(
              '2. Нажмите значок расширения и выберите pair.key из папки уровнем выше открытой папки Extension.',
            ),
            const SizedBox(height: 8),
            const Text(
              '3. Обновите вкладку. Передавать можно только папку Extension с номером версии. Ключ и старые папки оставьте на этом ПК.',
            ),
            const ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Firefox · временно'),
              children: [
                Text(
                  'about:debugging → Этот Firefox → Загрузить временное дополнение → Firefox/manifest.json. После перезапуска загрузите снова. Для Zen установка не проверена.',
                ),
              ],
            ),
            const ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Если расширение уже установлено'),
              children: [
                Text(
                  'Отключите старую копию в браузере перед установкой новой. Выберите существующий pair.key. Старые папки могут содержать встроенный ключ.',
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Подготовить и открыть папку')),
      ],
    ),
  );
  if (yes == true && context.mounted) await bridge.start(install: true);
}

class TabSiteIcon extends StatefulWidget {
  const TabSiteIcon({super.key, required this.host, required this.bridge});
  final String host;
  final TabBridge bridge;
  @override
  State<TabSiteIcon> createState() => _TabSiteIconState();
}

class _TabSiteIconState extends State<TabSiteIcon> {
  Uint8List? bytes;
  @override
  void initState() {
    super.initState();
    bytes = widget.bridge.iconFor(widget.host);
    widget.bridge.addListener(refresh);
  }

  void refresh() {
    final next = widget.bridge.iconFor(widget.host);
    if (!listEquals(bytes, next)) setState(() => bytes = next);
  }

  @override
  void didUpdateWidget(TabSiteIcon old) {
    super.didUpdateWidget(old);
    if (old.bridge != widget.bridge) {
      old.bridge.removeListener(refresh);
      widget.bridge.addListener(refresh);
    }
    bytes = widget.bridge.iconFor(widget.host);
  }

  @override
  void dispose() {
    widget.bridge.removeListener(refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SiteIcon(widget.host, bytes: bytes);
}

class BrowserHints extends StatefulWidget {
  final List<String> hidden;
  final ValueChanged<String>? onHide;
  const BrowserHints({
    this.hidden = const [],
    this.onHide,
    super.key,
    required this.sites,
    this.routed,
    this.addGroup,
    required this.add,
    required this.bridge,
    this.scan,
    this.toggle,
    this.automatic = false,
  });
  final TabBridge bridge;
  final WindowsScan? scan;
  final bool automatic;
  final ValueChanged<bool>? toggle;
  final Set<String> sites;
  final Set<String>? routed;
  final void Function(String, Set<String>)? addGroup;
  final ValueChanged<String> add;
  @override
  State<BrowserHints> createState() => _BrowserHintsState();
}

class _BrowserHintsState extends State<BrowserHints> {
  bool more = false;
  TabBridge get bridge => widget.bridge;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([bridge, widget.scan]),
    builder: (context, _) {
      final scan = widget.scan;
      final sheets = scan?.styles.entries.where((e) => widget.sites.contains(e.key)).toList() ?? [];
      final staticHints = scan?.hints(widget.sites) ?? const <String, String>{};
      final rows = suggestTabs(bridge.pages, widget.sites, staticHosts: staticHints.keys);
      rows.removeWhere((row) => hiddenSuggestion(row.host, widget.hidden));
      if (widget.routed != null) rows.removeWhere((item) => covered(item.host, widget.routed!));
      final foundBySite = <String, Set<String>>{};
      for (final row in rows) {
        if (row.open || row.analytics) continue;
        final roots = {for (final e in row.events) e.root, ...?scan?.sources[row.host]?.keys};
        if (roots.length != 1 || !widget.sites.contains(roots.single)) continue;
        if (!publicName(row.host) || row.host.contains('xn--') || publicSuffix(row.host)) continue;
        foundBySite.putIfAbsent(roots.single, () => <String>{}).add(row.host);
      }
      return SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (scan != null && widget.sites.isNotEmpty) ...[
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (scan.scanning)
                        TextButton.icon(
                          onPressed: scan.cancel,
                          icon: const Icon(Icons.stop_circle_outlined, size: 18),
                          label: Text('Стоп · ${scan.done} из ${scan.total}'),
                        ),
                      Switch(value: widget.automatic, onChanged: widget.toggle),
                      const Text('Автопроверка'),
                    ],
                  ),
                  Text(
                    scan.reason ?? (scan.scanning ? 'Проверяем ${scan.current ?? 'сайты'}…' : scan.summary),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (scan.scanning) const LinearProgressIndicator(),
                  if (!scan.scanning && scan.reason == null && sheets.length == 1)
                    TextButton.icon(
                      icon: const Icon(Icons.layers_outlined, size: 18),
                      onPressed: () => scan.checkStyles(sheets.single.key),
                      label: Text('Проверить стили · ${sheets.single.key} (${sheets.single.value.length})'),
                    )
                  else if (!scan.scanning && scan.reason == null && sheets.length > 1)
                    PopupMenuButton<String>(
                      tooltip: 'Выбрать сайт для проверки стилей',
                      onSelected: scan.checkStyles,
                      itemBuilder: (_) => [
                        for (final entry in sheets)
                          PopupMenuItem(
                            value: entry.key,
                            child: Text(
                              '${entry.key} (${entry.value.length})',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'Проверить стили · сайтов ${sheets.length}',
                          style: TextStyle(color: Theme.of(context).colorScheme.primary),
                        ),
                      ),
                    ),
                ],
                if (widget.addGroup != null)
                  for (final entry in foundBySite.entries.where((e) => e.value.length > 1).take(3))
                    TextButton.icon(
                      icon: const Icon(Icons.playlist_add),
                      label: Text('Вместе с ${entry.key} · ${entry.value.length}'),
                      onPressed: () => widget.addGroup!(entry.key, entry.value),
                    ),
                if (bridge.error != null) Text(bridge.error!),
                if (bridge.connected || rows.isNotEmpty)
                  Text(
                    rows.isEmpty ? 'Браузер подключён' : 'Подсказки · ${rows.length}',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
              ],
            ),
          ),
          if (bridge.connected || rows.isNotEmpty) ...[
            if (rows.isNotEmpty)
              SliverList.builder(
                itemCount: more ? rows.length : rows.length.clamp(1, 3),
                itemBuilder: (context, index) {
                  final row = rows[index];
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: SiteIcon(row.host, bytes: row.icon),
                    title: Text(row.host, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Builder(
                      builder: (context) {
                        final details = row.details(staticHints[row.host]);
                        return Tooltip(
                          message: details,
                          child: Text(
                            details,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: row.failed ? TextStyle(color: Theme.of(context).colorScheme.error) : null,
                          ),
                        );
                      },
                    ),
                    trailing: SuggestionActions(host: row.host, onHide: widget.onHide, icon: Icons.add_rounded),
                    onTap: () => widget.add(row.host),
                  );
                },
              ),
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (rows.length > 3)
                    TextButton(
                      onPressed: () => setState(() => more = !more),
                      child: Text(more ? 'Свернуть' : 'Все подсказки (${rows.length})'),
                    ),
                  if (rows.any((e) => e.failed))
                    const Text('Сбой не обязательно связан с VPN. Добавляйте только нужные домены.'),
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}
