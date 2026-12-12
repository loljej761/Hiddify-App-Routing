import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;

class DesktopTraffic {
  static final _random = Random.secure();
  static final _key = base64Url.encode(List.generate(32, (_) => _random.nextInt(256)));
  static String settings(Map<String, dynamic> options) =>
      jsonEncode({...options, if (Platform.isWindows && options['enable-clash-api'] == true) 'web-secret': _key});

  static Map<String, int> totals(List<dynamic> rows) {
    final result = <String, int>{};
    for (final row in rows.whereType<Map>()) {
      final meta = row['metadata'];
      if (meta is! Map) continue;
      final path = meta['processPath']?.toString() ?? '';
      final exe = p.windows.basename(path.replaceFirst(RegExp(r'\.exe \(.*\)$', caseSensitive: false), '.exe'));
      final name = exe.isEmpty ? 'Без имени' : exe;
      result[name] = (result[name] ?? 0) + ((row['upload'] as int?) ?? 0) + ((row['download'] as int?) ?? 0);
    }
    return result;
  }

  static Future<Map<String, int>> read(int port) async => totals(await connections(port));

  static String routeLabel(Object? chain) {
    if (chain is! List || chain.isEmpty) return 'Не определён';
    final tags = chain.whereType<String>().map((e) => e.toLowerCase().split(' §').first).toSet();
    if (tags.isEmpty) return 'Не определён';
    if (tags.any((s) => s == 'block' || s == 'reject')) return 'Блокировка';
    if (tags.any((s) => s == 'direct' || s.startsWith('direct-'))) return 'Напрямую';
    if (tags.contains('select') || tags.contains('lowest') || tags.contains('proxy')) return 'VPN';
    return 'Другой маршрут';
  }

  static Map<String, int> routes(List<dynamic> rows) {
    final result = <String, int>{};
    for (final row in rows.whereType<Map>()) {
      final meta = row['metadata'];
      if (meta is! Map) continue;
      final name = totals([row]).keys.first;
      final key = '$name · ${routeLabel(row["chains"])}';
      result[key] = (result[key] ?? 0) + 1;
    }
    return result;
  }

  static Future<List<dynamic>> connections(int port) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    client.findProxy = (_) => 'DIRECT';
    try {
      final request = await client.getUrl(Uri.http('127.0.0.1:$port', '/connections'));
      request.followRedirects = false;
      request.headers.set('Authorization', 'Bearer $_key');
      final reply = await request.close().timeout(const Duration(seconds: 3));
      if (reply.statusCode != 200) throw const HttpException('No local statistics');
      final data = jsonDecode(await utf8.decoder.bind(reply).join().timeout(const Duration(seconds: 3))) as Map;
      return (data['connections'] as List?) ?? const [];
    } finally {
      client.close(force: true);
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
