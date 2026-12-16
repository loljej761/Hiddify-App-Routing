import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:hiddify/features/windows_tools/server_mode.dart';
import 'package:path/path.dart' as p;

typedef TrafficRow = ({String name, String route, int bytes, int count});

class DesktopTraffic {
  static final _random = Random.secure();
  static final _key = base64Url.encode(List.generate(32, (_) => _random.nextInt(256)));
  static String settings(Map<String, dynamic> options) =>
      jsonEncode({...options, if (Platform.isWindows && options['enable-clash-api'] == true) 'web-secret': _key});

  static List<TrafficRow> snapshot(List<dynamic> rows) {
    final groups = <(String, String), TrafficRow>{};
    int bytes(Object? n) => n is int && n > 0 ? n : 0;
    for (final row in rows.whereType<Map>()) {
      final meta = row['metadata'];
      final path = meta is Map ? meta['processPath']?.toString() ?? '' : '';
      final exe = p.windows.basename(path.replaceFirst(RegExp(r'\.exe \(.*\)$', caseSensitive: false), '.exe'));
      final name = exe.isEmpty ? 'Без имени' : exe;
      final route = routeLabel(row['chains']);
      final key = (name.toLowerCase(), route);
      final old = groups[key];
      groups[key] = (
        name: old?.name ?? name,
        route: route,
        count: (old?.count ?? 0) + 1,
        bytes: (old?.bytes ?? 0) + bytes(row['upload']) + bytes(row['download']),
      );
    }
    return groups.values.toList()..sort((a, b) => b.bytes.compareTo(a.bytes));
  }

  static Map<String, int> totals(List<dynamic> rows) {
    final result = <String, int>{};
    for (final r in snapshot(rows)) {
      result[r.name] = (result[r.name] ?? 0) + r.bytes;
    }
    return result;
  }

  static Future<Map<String, int>> read(int port) async => totals(await connections(port));

  // Only release stale browser sockets after the core confirms the new routes.
  static Future<int> releaseDirectSockets(int port, bool Function(String, String) matches) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 1);
    final seen = <String>{};
    var count = 0;
    try {
      final rows = await connections(port, session: client).timeout(const Duration(seconds: 3));
      for (final row in rows.whereType<Map>()) {
        final id = row['id'];
        final meta = row['metadata'];
        if (id is! String ||
            !RegExp(r'^[a-zA-Z0-9_-]{1,80}$').hasMatch(id) ||
            meta is! Map ||
            routeKindForChain(row['chains']) != RouteKind.direct) {
          continue;
        }
        final host = meta['host'];
        final path = meta['processPath'];
        if (host is! String ||
            path is! String ||
            !matches(p.windows.basename(path).toLowerCase(), host.toLowerCase()) ||
            !seen.add(id)) {
          continue;
        }
        final request = await client.deleteUrl(Uri.http('127.0.0.1:$port', '/connections/$id'));
        request.followRedirects = false;
        request.headers.set('Authorization', 'Bearer $_key');
        final response = await request.close().timeout(const Duration(seconds: 1));
        if (response.statusCode != 204 && response.statusCode != 200) break;
        await response.drain<void>().timeout(const Duration(seconds: 1));
        if (++count >= 64) break;
      }
    } on Exception {
      // The local API may be disabled or temporarily unavailable during reload.
    } finally {
      client.close(force: true);
    }
    return count;
  }

  static String routeLabel(Object? chain) => routeLabelForChain(chain);

  static Map<String, int> routes(List<dynamic> rows) {
    return {for (final r in snapshot(rows)) '${r.name} · ${r.route}': r.count};
  }

  static Future<List<dynamic>> connections(int port, {HttpClient? session}) async {
    final client = session ?? (HttpClient()..connectionTimeout = const Duration(seconds: 2));
    client.findProxy = (_) => 'DIRECT';
    try {
      final request = await client.getUrl(Uri.http('127.0.0.1:$port', '/connections'));
      request.followRedirects = false;
      request.headers.set('Authorization', 'Bearer $_key');
      final reply = await request.close().timeout(const Duration(seconds: 3));
      if (reply.statusCode != 200) throw const HttpException('No local statistics');
      final bytes = <int>[];
      await for (final chunk in reply.timeout(const Duration(seconds: 3))) {
        if (bytes.length + chunk.length > 2 * 1024 * 1024) throw const FormatException('Snapshot too large');
        bytes.addAll(chunk);
      }
      final data = jsonDecode(utf8.decode(bytes)) as Map;
      return (data['connections'] as List?) ?? const [];
    } finally {
      if (session == null) client.close(force: true);
    }
  }
}

String formatBytes(int n) {
  if (n < 0) return 'ошибка';
  if (n < 1024) return '$n Б';
  if (n >= 1073741824) return '${(n / 1073741824).toStringAsFixed(2)} ГБ';
  if (n < 1048576) return '${(n / 1024).toStringAsFixed(1)} КБ';
  return '${(n / 1048576).toStringAsFixed(2)} МБ';
}
