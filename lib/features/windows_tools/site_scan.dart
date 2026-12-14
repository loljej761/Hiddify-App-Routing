import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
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
    ]);

Set<String> resources(String body, Uri page) {
  final hosts = <String>{};
  final document = html.parse(body);
  final base = page.resolve(document.querySelector('base[href]')?.attributes['href'] ?? '');
  void add(String? value) {
    if (value == null || hosts.length >= 64) return;
    final uri = Uri.tryParse(value.trim());
    if (uri == null) return;
    final target = base.resolveUri(uri);
    if (['http', 'https', 'wss'].contains(target.scheme) &&
        target.userInfo.isEmpty &&
        publicName(target.host) &&
        target.host != page.host) {
      hosts.add(target.host);
    }
  }

  for (final element in document.querySelectorAll(
    'script[src],img[src],source[src],video[src],audio[src],iframe[src],link[href]',
  )) {
    if (element.localName == 'link') {
      final rel = element.attributes['rel']?.toLowerCase().split(RegExp(r'\s+')) ?? [];
      if (rel.any(const {'stylesheet', 'preload', 'modulepreload', 'preconnect', 'dns-prefetch'}.contains)) {
        add(element.attributes['href']);
      }
    } else {
      add(element.attributes['src']);
    }
  }
  for (final style in document.querySelectorAll('style')) {
    for (final match in RegExp(r"""url\(\s*['"]?([^'")\s]+)""", caseSensitive: false).allMatches(style.text)) {
      add(match[1]);
    }
  }
  return hosts;
}

Future<Set<String>> scanSite(HttpClient client, String root) async {
  if (!publicName(root)) throw const FormatException();
  final result = <String>{};
  Future<void> read(String path) async {
    var url = Uri.https(root, path);
    for (var i = 0; i < 4; i++) {
      final request = await client.getUrl(url);
      request.followRedirects = false;
      final response = await request.close();
      if (response.isRedirect) {
        final next = url.resolve(response.headers.value('location') ?? '');
        if (next.scheme != 'https' || next.userInfo.isNotEmpty || next.port != 443) throw const FormatException();
        if (next.host != root && next.host != 'www.$root') {
          if (publicName(next.host)) result.add(next.host);
          return;
        }
        url = next;
        continue;
      }
      if (response.statusCode != 200) throw const FormatException();
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 1024 * 1024) throw const FormatException();
        bytes.add(chunk);
      }
      final body = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      result.addAll(await compute(parsePage, (body, url)));
      return;
    }
    throw const FormatException();
  }

  await read('/');
  return result;
}

Set<String> parsePage((String, Uri) page) => resources(page.$1, page.$2);

final autoScan = PreferencesNotifier.create<bool, bool>('windows-auto-site-scan', false);
final windowsScan = Provider.autoDispose((ref) {
  final sites = ref.watch(WindowsAppRouting.preferences.select((v) => v.bySite ? v.targets : const <String>[]));
  final enabled = ref.watch(autoScan);
  final connected = ref.watch(connectionNotifierProvider.select((v) => v.asData?.value.isConnected == true));
  final tun = ref.watch(ConfigOptions.serviceMode) == ServiceMode.tun;
  final proxy = ref.watch(ConfigOptions.enableMixedPort);
  final port = ref.watch(ConfigOptions.mixedPort);
  final scan = WindowsScan(
    sites,
    !connected || !tun
        ? 'Подключите VPN в режиме TUN'
        : !proxy || port <= 0 || port > 65535
        ? 'Включите порт прокси в настройках «Входящие»'
        : !sites.any(publicName)
        ? 'Сначала сохраните публичные сайты для VPN'
        : null,
    port,
  );
  ref.onDispose(scan.dispose);
  if (enabled && scan.reason == null) scan.start();
  return scan;
});

class WindowsScan extends ChangeNotifier {
  WindowsScan(this.sites, this.reason, this.port);
  final List<String> sites;
  final String? reason;
  final int port;
  final sources = <String, String>{};
  int done = 0;
  int failed = 0;
  bool scanning = false;
  Timer? timer;
  HttpClient? client;
  void start() {
    if (scanning || reason != null) return;
    sources.clear();
    scanning = true;
    done = failed = 0;
    notifyListeners();
    timer = Timer(const Duration(seconds: 2), () async {
      for (final host in sites.where(publicName).toSet()) {
        if (!scanning) return;
        final http = client = HttpClient()
          ..findProxy = ((_) => 'PROXY 127.0.0.1:$port')
          ..connectionTimeout = const Duration(seconds: 5);
        try {
          final found = await scanSite(http, host).timeout(const Duration(seconds: 15));
          if (!scanning) return;
          for (final name in found) {
            if (!covered(name, sites) && sources.length < 256) sources.putIfAbsent(name, () => host);
          }
        } catch (_) {
          failed++;
        } finally {
          http.close(force: true);
        }
        if (!scanning) return;
        done++;
        notifyListeners();
      }
      scanning = false;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    scanning = false;
    timer?.cancel();
    client?.close(force: true);
    super.dispose();
  }
}
