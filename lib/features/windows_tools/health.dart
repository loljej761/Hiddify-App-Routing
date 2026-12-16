import 'dart:io';
import 'package:hiddify/core/model/constants.dart';

Future<bool> siteResponds(String host) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.headUrl(Uri.https(host, '/'));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 5));
    return response.statusCode >= 100;
  } finally {
    client.close(force: true);
  }
}

Future<List<String>> networkChecks({
  void Function(int)? onFailures,
  required bool running,
  required String? site,
  required Future<bool> Function(String) dns,
  required Future<bool> Function() api,
  required Future<bool> Function(String) https,
}) async {
  Future<bool> probe(Future<bool> Function() run) async {
    try {
      return await run().timeout(const Duration(seconds: 12));
    } on Exception {
      return false;
    }
  }

  final host = site ?? Uri.parse(Constants.githubReleasesApiUrl).host;
  final checks = await Future.wait([probe(() => dns(host)), probe(api), if (site != null) probe(() => https(site))]);
  onFailures?.call(checks.where((ok) => !ok).length);
  return [
    if (running) 'Ядро запущено' else 'Ядро не запущено',
    'Системный DNS · $host · ${checks[0] ? 'адрес получен' : 'адрес не получен'}',
    if (checks[1]) 'API обновлений GitHub отвечает' else 'API обновлений GitHub не подтвердил доступность релизов',
    if (site != null) 'HTTPS · $site · ${checks[2] ? 'есть ответ' : 'ответ не получен'} · текущая сеть',
  ];
}
