import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/route_application.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:html/parser.dart' as html;

bool covered(String host, Iterable<String> rules) => rules.any((rule) => host == rule || host.endsWith('.$rule'));

bool publicName(String host) =>
    host.length <= 253 &&
    RegExp(r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$').hasMatch(host) &&
    !covered(host, const [
      'localhost',
      'lan',
      'local',
      'internal',
      'home',
      'arpa',
      'onion',
      'test',
      'invalid',
      'example',
      'corp',
      'localdomain',
      'intranet',
      'private',
      'router',
      'workgroup',
      'localhost.localdomain',
      'nip.io',
      'sslip.io',
      'localtest.me',
      'lvh.me',
    ]);

final _imports = RegExp(r'''@import\s+(?:url\(\s*)?["']?([^'")\s;]+)''', caseSensitive: false);
final _urls = RegExp(r'''url\(\s*["']?([^'")\s]+)''', caseSensitive: false);
Uri? _resolve(Uri base, String value) {
  try {
    final uri = base.resolve(value.trim()).removeFragment();
    if (uri.userInfo.isNotEmpty || !publicName(uri.host)) return null;
    return uri;
  } on FormatException {
    return null;
  }
}

bool _allowed(Uri uri, String root) =>
    uri.scheme == 'https' && uri.port == 443 && uri.host == root && uri.userInfo.isEmpty && publicName(root);

typedef StyleLoader = Future<String> Function(Uri url, int remaining);
Future<String> loadStyle(HttpClient client, Uri url, int remaining) async {
  final request = await client.getUrl(url);
  request.followRedirects = false;
  final response = await request.close();
  if (response.statusCode != 200 || response.headers.contentType?.mimeType != 'text/css') {
    throw const ScanProblem('Ожидался файл CSS без перенаправлений');
  }
  final data = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (data.length + chunk.length > remaining) throw const ScanProblem('Лимит CSS 512 КиБ');
    data.add(chunk);
  }
  return utf8.decode(data.takeBytes(), allowMalformed: true);
}

Future<PageReport> inspectStyles(String root, Iterable<Uri> urls, StyleLoader load) async {
  final queue = <({Uri uri, int depth})>[];
  final seen = <Uri>{};
  final hosts = <String, String>{};
  String? issue;
  void enqueue(Uri uri, int depth) {
    if (!_allowed(uri, root) || seen.contains(uri)) return;
    if (depth > 2 || seen.length >= 6) {
      issue = 'Лимит CSS · 6 файлов и 2 уровня импорта';
      return;
    }
    seen.add(uri);
    queue.add((uri: uri, depth: depth));
  }

  for (final uri in urls) {
    enqueue(uri.removeFragment(), 0);
  }
  var remaining = 512 * 1024;
  for (var i = 0; i < queue.length; i++) {
    final item = queue[i];
    if (remaining <= 0) {
      issue = 'Лимит CSS 512 КиБ';
      break;
    }
    String css;
    try {
      css = await load(item.uri, remaining);
      remaining -= utf8.encode(css).length;
      if (remaining < 0) {
        issue = 'Лимит CSS 512 КиБ';
        break;
      }
    } catch (e) {
      issue = scanIssue(e);
      break;
    }
    css = css.replaceAll(RegExp(r'/\*.*?(?:\*/|$)', dotAll: true), ' ');
    var tokens = 0;
    for (final pattern in [_imports, _urls]) {
      for (final match in pattern.allMatches(css)) {
        if (++tokens > 1024 || match[1]!.length > 4096) {
          issue = 'Лимит ссылок CSS';
          break;
        }
        final uri = _resolve(item.uri, match[1]!);
        if (uri == null || !['https', 'http'].contains(uri.scheme)) continue;
        if (uri.host != root) {
          if (hosts.length >= 64 && !hosts.containsKey(uri.host)) {
            issue = 'Лимит 64 домена CSS';
            break;
          }
          hosts[uri.host] = 'CSS';
        } else if (pattern == _imports) {
          enqueue(uri, item.depth + 1);
        }
      }
    }
  }
  return (hosts: hosts, issue: issue);
}

Set<String> resources(String body, Uri page) => resourceTypes(body, page).keys.toSet();
Map<String, String> resourceTypes(String body, Uri page) => inspectPage(body, page).hosts;
typedef PageReport = ({Map<String, String> hosts, String? issue});
PageReport inspectPage(String body, Uri page, {Set<Uri>? styles}) {
  bool truncated = false;
  final hosts = <String, String>{};
  final document = html.parse(body);
  final base = page.resolve(document.querySelector('base[href]')?.attributes['href'] ?? '');
  void add(String? value, String kind) {
    if (value == null) return;
    final uri = Uri.tryParse(value.trim());
    if (uri == null) return;
    final target = base.resolveUri(uri);
    if (kind == 'stylesheet' && target.toString().length <= 4096 && _allowed(target, page.host) && styles != null) {
      if (styles.length < 6) {
        styles.add(target.removeFragment());
      } else if (!styles.contains(target.removeFragment())) {
        truncated = true;
      }
    }
    if (['http', 'https', 'wss'].contains(target.scheme) &&
        target.userInfo.isEmpty &&
        publicName(target.host) &&
        target.host != page.host) {
      if (hosts.length >= 64 && !hosts.containsKey(target.host)) {
        truncated = true;
        return;
      }
      hosts.putIfAbsent(target.host, () => kind);
    }
  }

  for (final element in document.querySelectorAll(
    'script[src],img[src],source[src],video[src],audio[src],iframe[src],link[href]',
  )) {
    if (element.localName == 'link') {
      final rel = element.attributes['rel']?.toLowerCase().split(RegExp(r'\s+')) ?? [];
      if (rel.any(
        const {'stylesheet', 'preload', 'modulepreload', 'preconnect', 'dns-prefetch', 'manifest'}.contains,
      )) {
        add(
          element.attributes['href'],
          rel.contains('stylesheet') ? 'stylesheet' : rel.firstWhere((r) => r.isNotEmpty, orElse: () => 'link'),
        );
      }
    } else {
      add(element.attributes['src'], element.localName ?? 'src');
    }
  }
  for (final item in document.querySelectorAll('img[srcset],source[srcset],video[poster]')) {
    add(item.attributes['poster'], 'poster');
    for (final candidate in (item.attributes['srcset'] ?? '').split(',')) {
      final token = candidate.trim().split(RegExp(r'\s+')).first;
      if (token.startsWith('//') || token.startsWith('https://') || token.startsWith('http://')) add(token, 'srcset');
    }
  }
  for (final style in document.querySelectorAll('style,[style]')) {
    if (style.localName == 'style') {
      for (final match in _imports.allMatches(style.text)) {
        add(match[1], 'stylesheet');
      }
    }
    for (final match in RegExp(
      r"""url\(\s*['"]?([^'")\s]+)""",
      caseSensitive: false,
    ).allMatches(style.attributes['style'] ?? style.text)) {
      add(match[1], 'CSS');
    }
  }
  final login = document.querySelector('input[type="password"]') != null;
  return (
    hosts: hosts,
    issue: truncated
        ? 'Лимит 64 домена или 6 стилей на страницу'
        : login
        ? 'Возможна страница входа. Проверьте открытие в браузере.'
        : null,
  );
}

class ScanProblem implements Exception {
  const ScanProblem(this.reason);
  final String reason;
}

String scanIssue(Object error) => switch (error) {
  ScanProblem(:final reason) => reason,
  FormatException() => 'Проверьте адрес и формат ответа сайта',
  TimeoutException() => 'Истекло время проверки',
  HandshakeException() => 'Не удалось установить защищённое соединение TLS',
  SocketException(:final osError) when osError?.errorCode == 11001 => 'Имя не разрешено DNS',
  SocketException(:final address) when address?.isLoopback == true =>
    'Локальный прокси недоступен. Проверьте порт в настройках «Входящие»',
  SocketException() => 'Ошибка сетевого соединения',
  _ => 'Не удалось получить страницу',
};

class RedirectPlan {
  RedirectPlan(this.root, {required this.automatic}) : current = Uri.https(root, '/') {
    if (!publicName(root)) throw const ScanProblem('Непубличный адрес');
    seen.add(current);
  }
  final String root;
  final bool automatic;
  Uri current;
  final seen = <Uri>{};
  PageReport? follow(String? location) {
    if (location == null || location.isEmpty) throw const ScanProblem('В перенаправлении нет адреса');
    final next = current.resolve(location).removeFragment();
    if (next.scheme != 'https' || next.userInfo.isNotEmpty || next.port != 443 || !publicName(next.host)) {
      throw const ScanProblem('Небезопасное перенаправление остановлено');
    }
    if (!seen.add(next)) throw const ScanProblem('Цикл перенаправлений');
    if (automatic && next.host == 'www.$root') throw const ScanProblem('Перенаправление требует ручной проверки');
    if (next.host != root) {
      return (
        hosts: {next.host: 'перенаправление'},
        issue: 'Переход на ${next.host} остановлен. Проверьте домен перед добавлением',
      );
    }
    if (automatic) throw const ScanProblem('Перенаправление требует ручной проверки');
    if (seen.length > 4) throw const ScanProblem('Лимит перенаправлений');
    current = next;
    return null;
  }
}

Future<PageReport> scanSite(HttpClient client, String root, {bool automatic = false, Set<Uri>? styles}) {
  if (!publicName(root)) throw const FormatException();
  Future<PageReport> read() async {
    final plan = RedirectPlan(root, automatic: automatic);
    for (var i = 0; i < 4; i++) {
      final url = plan.current;
      final request = await client.getUrl(url);
      request.followRedirects = false;
      final response = await request.close();
      if (response.isRedirect) {
        final suggestion = plan.follow(response.headers.value('location'));
        if (suggestion != null) return suggestion;
        continue;
      }
      if (response.statusCode != 200) {
        throw ScanProblem(switch (response.statusCode) {
          401 => 'HTTP 401 · нужен вход',
          403 => 'HTTP 403 · доступ ограничен',
          429 => 'HTTP 429 · повторите позже',
          _ => 'HTTP ${response.statusCode}',
        });
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 1024 * 1024) throw const ScanProblem('Страница больше 1 МиБ');
        bytes.add(chunk);
      }
      final body = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      final result = await compute(parsePage, (body, url));
      styles?.addAll(result.$2);
      return result.$1;
    }
    throw const FormatException();
  }

  return read();
}

(PageReport, Set<Uri>) parsePage((String, Uri) page) {
  final links = <Uri>{};
  return (inspectPage(page.$1, page.$2, styles: links), links);
}

final autoScan = PreferencesNotifier.create<bool, bool>('windows-auto-site-scan', false);
typedef SiteLoader = Future<PageReport> Function(HttpClient client, String root);
typedef CachedPage = ({DateTime seen, PageReport page});

class ScanCache {
  final pages = <String, CachedPage>{};
  void trim(List<String> active, DateTime now) {
    final keep = active.toSet();
    pages.removeWhere(
      (name, entry) =>
          !keep.contains(name) || now.isBefore(entry.seen) || now.difference(entry.seen) >= const Duration(minutes: 5),
    );
  }

  void remember(String host, PageReport page, DateTime now) {
    if (pages.length >= 256 && !pages.containsKey(host)) pages.remove(pages.keys.first);
    pages[host] = (seen: now, page: page);
  }
}

final _cache = Provider.autoDispose((ref) {
  ref.watch(connectionNotifierProvider.select((v) => v.asData?.value.isConnected == true));
  ref.watch(ConfigOptions.serviceMode);
  ref.watch(ConfigOptions.enableMixedPort);
  ref.watch(ConfigOptions.mixedPort);
  ref.watch(autoScan);
  return ScanCache();
});
String siteSetKey(WindowsAppRouting routing) => (routing.activeVpnSites.toSet().toList()..sort()).join('\n');

final windowsScan = Provider.autoDispose((ref) {
  ref.watch(WindowsAppRouting.preferences.select(siteSetKey));
  final sites = ref.read(WindowsAppRouting.preferences).activeVpnSites;
  final enabled = ref.watch(autoScan);
  final connected = ref.watch(connectionNotifierProvider.select((v) => v.asData?.value.isConnected == true));
  final tun = ref.watch(ConfigOptions.serviceMode) == ServiceMode.tun;
  final proxy = ref.watch(ConfigOptions.enableMixedPort);
  final port = ref.watch(ConfigOptions.mixedPort);
  final confirmed =
      connected &&
      tun &&
      sites.isNotEmpty &&
      ref.watch(routeApplication).matches(ref.watch(ConfigOptions.singboxConfigOptions.select((v) => v.routeRule)));
  final scan = WindowsScan.forConnection(
    sites,
    activeTun: connected && tun,
    confirmed: sites.isEmpty || confirmed,
    proxy: proxy,
    port: port,
    cache: ref.watch(_cache),
  );
  scan.cache.trim(sites, scan.clock());
  ref.onDispose(scan.dispose);
  if (enabled && scan.reason == null) {
    scan.start(automatic: true);
    final refresh = Timer.periodic(const Duration(hours: 12), (_) {
      if (!scan.scanning && !scan.cancelled) scan.start(automatic: true);
    });
    ref.onDispose(refresh.cancel);
  }
  return scan;
});

class WindowsScan extends ChangeNotifier {
  factory WindowsScan.forConnection(
    List<String> sites, {
    required bool activeTun,
    required bool proxy,
    required int port,
    ScanCache? cache,
    bool confirmed = true,
  }) => WindowsScan(
    List.unmodifiable(sites),
    !activeTun
        ? 'Подключите VPN в режиме TUN'
        : !proxy || port <= 0 || port > 65535
        ? 'Включите порт прокси в настройках «Входящие»'
        : !confirmed
        ? 'Правила сайтов ещё не подтверждены ядром. Переподключитесь для проверки.'
        : !sites.any(publicName)
        ? 'Сначала сохраните публичные сайты для VPN'
        : null,
    port,
    cache: cache,
  );
  WindowsScan(
    this.sites,
    this.reason,
    this.port, {
    ScanCache? cache,
    this.loader,
    this.styleLoader,
    DateTime Function()? clock,
    HttpClient Function()? clientFactory,
  }) : cache = cache ?? ScanCache(),
       clock = clock ?? DateTime.now,
       clientFactory = clientFactory ?? HttpClient.new;
  final ScanCache cache;
  final SiteLoader? loader;
  final StyleLoader? styleLoader;
  final DateTime Function() clock;
  final HttpClient Function() clientFactory;
  final List<String> sites;
  final String? reason;
  final int port;
  final sources = <String, Map<String, ({String kind, DateTime seen})>>{};
  void record(String root, String host, String kind, {DateTime? seen}) {
    if (covered(host, sites)) return;
    if (sources.length >= 256 && !sources.containsKey(host)) {
      issues[root] = 'Лимит 256 результатов';
      return;
    }
    (sources[host] ??= {})[root] = (kind: kind, seen: seen ?? clock());
  }

  Map<String, String> hints(Set<String> draft) {
    final result = <String, String>{};
    for (final e in sources.entries) {
      if (covered(e.key, draft)) continue;
      final origins = e.value.entries.where((v) => draft.contains(v.key)).map((v) => '${v.key} (${v.value.kind})');
      if (origins.isNotEmpty) result[e.key] = origins.join(', ');
    }
    return result;
  }

  final styles = <String, Set<Uri>>{};
  bool deep = false;
  Future<void> checkStyles(String host) async {
    final urls = styles[host];
    if (scanning || reason != null || !sites.contains(host) || urls == null || urls.isEmpty) return;
    final epoch = ++_epoch;
    final http = client = clientFactory()
      ..findProxy = ((_) => 'PROXY 127.0.0.1:$port')
      ..connectionTimeout = const Duration(seconds: 5);
    scanning = deep = true;
    current = host;
    cancelled = false;
    done = failed = 0;
    total = 1;
    issues.clear();
    notifyListeners();
    try {
      final report = await inspectStyles(host, urls, (uri, left) {
        if (epoch != _epoch || !scanning) throw const ScanProblem('Проверка остановлена');
        return styleLoader?.call(uri, left) ?? loadStyle(http, uri, left);
      }).timeout(const Duration(seconds: 15));
      if (epoch != _epoch) return;
      report.hosts.forEach((name, kind) => record(host, name, kind));
      if (report.issue != null) issues[host] = report.issue!;
    } catch (e) {
      if (epoch == _epoch) {
        issues[host] = scanIssue(e);
        failed++;
      }
    } finally {
      http.close(force: true);
      if (epoch == _epoch) {
        done = 1;
        scanning = false;
        current = null;
        notifyListeners();
      }
    }
  }

  final issues = <String, String>{};
  String get summary {
    if (issues.isNotEmpty) {
      final first = issues.entries.first;
      return 'Проверено частично · ${first.key} · ${first.value}${issues.length > 1 ? ' · ещё ${issues.length - 1}' : ''}. Повторите проверку у строки сайта.';
    }
    if (cancelled) return 'Остановлено · $done из $total';
    if (deep && done > 0) return 'Стили проверены через локальный прокси';
    if (done > 0) {
      return 'Проверено · $done из $total${sources.isEmpty ? ' · в коде страницы не найдено новых доменов' : ''}';
    }
    return 'Запросы через локальный прокси, без cookies. Выход через VPN не подтверждён.';
  }

  int done = 0;
  int failed = 0;
  bool scanning = false;
  Timer? timer;
  HttpClient? client;
  int total = 0;
  int _epoch = 0;
  String? current;
  bool cancelled = false;
  void cancel() {
    if (!scanning) return;
    _epoch++;
    scanning = false;
    cancelled = true;
    current = null;
    timer?.cancel();
    client?.close(force: true);
    notifyListeners();
  }

  void start({String? only, bool automatic = false}) {
    if (scanning || reason != null) return;
    final queue = sites.where((s) => publicName(s) && (only == null || s == only)).toSet();
    cache.trim(sites, clock());
    if (queue.isEmpty) return;
    final epoch = ++_epoch;
    cancelled = false;
    deep = false;
    if (only == null) {
      styles.clear();
    } else {
      styles.remove(only);
    }
    total = queue.length;
    current = only;
    issues.clear();
    if (only == null) {
      sources.clear();
    } else {
      for (final roots in sources.values) {
        roots.remove(only);
      }
      sources.removeWhere((_, roots) => roots.isEmpty);
    }
    done = failed = 0;
    if (automatic) {
      for (final host in queue.toList()) {
        final stored = cache.pages[host];
        if (stored == null) continue;
        if (stored.page.issue != null) issues[host] = stored.page.issue!;
        stored.page.hosts.forEach((name, kind) => record(host, name, kind, seen: stored.seen));
        queue.remove(host);
        done++;
      }
    }
    if (queue.isEmpty) {
      current = null;
      notifyListeners();
      return;
    }
    for (final host in queue) {
      cache.pages.remove(host);
    }
    scanning = true;
    notifyListeners();
    timer = Timer(automatic ? const Duration(seconds: 2) : Duration.zero, () async {
      final deadline = clock().add(const Duration(minutes: 2));
      for (final host in queue) {
        if (epoch != _epoch || !scanning) return;
        final left = deadline.difference(clock());
        if (left <= Duration.zero) {
          issues[host] = 'Общий лимит 2 минуты';
          cancel();
          return;
        }
        current = host;
        notifyListeners();
        if (!scanning || epoch != _epoch) return;
        final http = client = clientFactory()
          ..findProxy = ((_) => 'PROXY 127.0.0.1:$port')
          ..connectionTimeout = const Duration(seconds: 5);
        try {
          final links = <Uri>{};
          final found = await (loader?.call(http, host) ?? scanSite(http, host, automatic: automatic, styles: links))
              .timeout(left < const Duration(seconds: 15) ? left : const Duration(seconds: 15));
          if (!scanning || epoch != _epoch) return;
          if (links.isNotEmpty) styles[host] = links;
          cache.remember(host, found, clock());
          if (found.issue != null) issues[host] = found.issue!;
          found.hosts.forEach((name, kind) => record(host, name, kind));
        } catch (e) {
          if (epoch == _epoch) {
            failed++;
            issues[host] = scanIssue(e);
          }
        } finally {
          http.close(force: true);
        }
        if (!scanning || epoch != _epoch) return;
        done++;
        notifyListeners();
      }
      if (epoch != _epoch || !scanning) return;
      current = null;
      scanning = false;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _epoch++;
    scanning = false;
    timer?.cancel();
    client?.close(force: true);
    super.dispose();
  }
}
