import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/site_icon.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

class BrowserPage {
  BrowserPage(this.host, this.deps, this.icon);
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

typedef TabSuggestion = ({String host, String? source, bool failed, Uint8List? icon});
List<TabSuggestion> suggestTabs(Iterable<BrowserPage> pages, Set<String> sites) {
  bool covered(String value) {
    var host = value;
    while (true) {
      if (sites.contains(host)) return true;
      final dot = host.indexOf('.');
      if (dot < 0) return false;
      host = host.substring(dot + 1);
    }
  }

  final found = <String, TabSuggestion>{};
  for (final page in pages) {
    if (!covered(page.host)) {
      found.putIfAbsent(page.host, () => (host: page.host, source: null, failed: false, icon: page.icon));
      continue;
    }
    for (final entry in page.deps.entries) {
      final h = entry.key;
      if (covered(h) || found[h]?.failed == true) continue;
      found[h] = (host: h, source: page.host, failed: entry.value, icon: found[h]?.icon);
    }
  }
  return [
    ...found.values.where((e) => e.failed),
    ...found.values.where((e) => !e.failed && e.source != null),
    ...found.values.where((e) => e.source == null),
  ];
}

class TabBridge extends ChangeNotifier {
  static final instance = TabBridge();
  final _pages = <WebSocket, List<BrowserPage>>{};
  Iterable<BrowserPage> get pages => _pages.values.expand((e) => e);
  bool get connected => _pages.isNotEmpty;
  bool configured = false;
  String? error;
  HttpServer? _server;
  bool _starting = false;
  bool _started = false;
  void startOnce() {
    if (!_started) {
      _started = true;
      unawaited(start());
    }
  }

  Directory get folder => Directory(p.join(Platform.environment['LOCALAPPDATA']!, 'HiddifyRouting', 'Tabs'));
  Future<void> start({bool install = false}) async {
    if (!Platform.isWindows || Platform.environment.containsKey('FLUTTER_TEST') || _starting) return;
    _starting = true;
    try {
      error = null;
      final file = File(p.join(folder.path, 'pair.key'));
      if (!await file.exists()) {
        if (!install) return;
        await folder.create(recursive: true);
        await file.writeAsString(randomKey());
      }
      configured = true;
      final key = await file.readAsString();
      if (key.length != 44) throw const FormatException();
      if (install) {
        final js = await rootBundle.loadString('assets/browser/tabs.js');
        for (final firefox in [false, true]) {
          final dir = Directory(p.join(folder.path, firefox ? 'Firefox' : 'Chromium'));
          await dir.create(recursive: true);
          await File(p.join(dir.path, 'tabs.js')).writeAsString(js.replaceAll('__LOCAL_KEY__', key));
          await File(p.join(dir.path, 'manifest.json')).writeAsString(
            jsonEncode({
              'manifest_version': 3,
              'name': 'Hiddify • Вкладки',
              'version': '1.0.0',
              'incognito': 'not_allowed',
              'action': {'default_title': 'Связать с Hiddify'},
              'permissions': ['alarms', 'tabs', 'webRequest', 'scripting', if (!firefox) 'favicon'],
              'host_permissions': ['http://*/*', 'https://*/*'],
              'background': firefox
                  ? {
                      'scripts': ['tabs.js'],
                    }
                  : {'service_worker': 'tabs.js'},
              if (firefox)
                'browser_specific_settings': {
                  'gecko': {
                    'id': 'tabs@hiddify-routing.local',
                    'data_collection_permissions': {
                      'required': ['none'],
                    },
                  },
                },
            }),
          );
        }
      }
      if (_server == null) {
        _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 39761);
        _server!.idleTimeout = const Duration(seconds: 5);
        _server!.listen((request) => unawaited(accept(request, key)), onError: (Object _) {});
      }
      if (install) await launchUrl(Uri.directory(folder.path), mode: LaunchMode.externalApplication);
    } catch (_) {
      error = 'Не удалось подключить браузер. Проверьте доступ к папке и порту 39761.';
    } finally {
      _starting = false;
      notifyListeners();
    }
  }

  static String randomKey() {
    final random = Random.secure();
    return base64Encode(List.generate(32, (_) => random.nextInt(256)));
  }

  Future<void> accept(HttpRequest request, String key) async {
    WebSocket? socket;
    Timer? timeout;
    try {
      final origin = request.headers.value('origin') ?? '';
      if (request.uri.path != '/tabs' ||
          !RegExp(r'^(chrome|moz)-extension://[a-z0-9-]+$').hasMatch(origin) ||
          !WebSocketTransformer.isUpgradeRequest(request) ||
          _pages.length >= 8) {
        request.response.statusCode = 403;
        await request.response.close();
        return;
      }
      final ws = socket = await WebSocketTransformer.upgrade(request, compression: CompressionOptions.compressionOff);
      timeout = Timer(const Duration(seconds: 5), () => unawaited(ws.close()));
      String sign(String input) => base64Encode(Hmac(sha256, utf8.encode(key)).convert(utf8.encode(input)).bytes);
      String? expected;
      await for (final message in ws) {
        if (message is! String || message.length > 480000) break;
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
        if (_pages.remove(socket) != null) notifyListeners();
        unawaited(socket.close());
      }
    }
  }
}

class BrowserHints extends StatefulWidget {
  const BrowserHints({
    super.key,
    required this.sites,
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
  final ValueChanged<String> add;
  @override
  State<BrowserHints> createState() => _BrowserHintsState();
}

class _BrowserHintsState extends State<BrowserHints> {
  bool more = false;
  TabBridge get bridge => widget.bridge;
  Future<void> setup() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Подключить браузер'),
        scrollable: true,
        content: const SizedBox(
          width: 430,
          child: Text(
            'Расширение видит вкладки и запросы обычных окон. В Hiddify на этом ПК поступают только домены, значки и отметки об ошибках. Подсказки хранятся в памяти.\n\nChrome, Edge, Brave и другие Chromium — откройте «Расширения», включите режим разработчика, нажмите «Загрузить распакованное» и выберите папку Chromium.\n\nFirefox — на странице about:debugging в разделе «Этот Firefox» загрузите временное дополнение Firefox/manifest.json до перезапуска браузера.\n\nПосле установки нажмите значок расширения. Не передавайте папку другим людям — в ней ключ связи с этим ПК.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Подготовить и открыть папку')),
        ],
      ),
    );
    if (yes == true && mounted) await bridge.start(install: true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([bridge, widget.scan]),
    builder: (context, _) {
      final scan = widget.scan;
      final rows = suggestTabs([
        ...bridge.pages,
        if (scan != null)
          for (final e in scan.sources.entries)
            if (widget.sites.contains(e.value)) BrowserPage(e.value, {e.key: false}, null),
      ], widget.sites);
      return SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (scan != null) ...[
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton.icon(
                        onPressed: scan.reason == null && !scan.scanning ? scan.start : null,
                        icon: const Icon(Icons.travel_explore, size: 18),
                        label: Text(scan.scanning ? 'Проверено · ${scan.done}' : 'Проверить все сайты'),
                      ),
                      Switch(value: widget.automatic, onChanged: widget.toggle),
                      const Text('Автопроверка'),
                    ],
                  ),
                  Text(
                    scan.reason ??
                        (scan.scanning
                            ? 'Поиск связанных доменов…'
                            : scan.done > 0
                            ? 'Проверено · ${scan.done}   Не удалось · ${scan.failed}'
                            : 'Проверяем сохранённые сайты через прокси без cookies. Автоматически — при подключении и изменении списка.'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (scan.scanning) const LinearProgressIndicator(),
                ],
                if (bridge.error != null) Text(bridge.error!),
                if (!bridge.connected)
                  TextButton.icon(
                    icon: const Icon(Icons.tab_rounded, size: 18),
                    onPressed: setup,
                    label: Text(
                      bridge.configured
                          ? 'Подключить вкладки · нажмите значок расширения'
                          : 'Подключить вкладки браузера',
                    ),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          rows.isEmpty ? 'Нет новых доменов' : 'Вкладки и зависимости · ${rows.length}',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: setup,
                        tooltip: 'Подключить другой браузер',
                        icon: const Icon(Icons.add_link_rounded, size: 19),
                      ),
                    ],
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
                    subtitle: Text(
                      row.source == null
                          ? 'Открытая вкладка'
                          : row.failed
                          ? 'Сбой загрузки · ${row.source}'
                          : 'Ресурс · ${row.source}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: row.failed ? TextStyle(color: Theme.of(context).colorScheme.error) : null,
                    ),
                    trailing: const SizedBox(width: 48, child: Icon(Icons.add_rounded, size: 20)),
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
