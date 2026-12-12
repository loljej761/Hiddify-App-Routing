import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:html/parser.dart' as html;

final checkAllSites = PreferencesNotifier.create<bool, bool>('mac-check-all-sites-v1', true);
final siteDependencies = ChangeNotifierProvider((ref) => SiteDependencies());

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
  Future<void> read(String path, {bool manifest = false}) async {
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
      if (manifest) {
        final endpoints = (jsonDecode(body) as Map)['endpoints'] as Map;
        for (final value in endpoints.values.whereType<String>()) {
          final uri = Uri.tryParse(value);
          if (uri != null && ['https', 'wss'].contains(uri.scheme) && publicName(uri.host)) result.add(uri.host);
        }
      } else {
        result.addAll(resources(body, url));
      }
      return;
    }
    throw const FormatException();
  }

  await read('/');
  if (root == 'fluxer.com') {
    for (final path in ['/app', '/.well-known/fluxer']) {
      try {
        await read(path, manifest: path != '/app');
      } catch (_) {
        /* Optional web client endpoints. */
      }
    }
  }
  return result;
}

class SiteDependencies extends ChangeNotifier {
  final sources = <String, String>{};
  final failures = <String>{};
  final unavailable = <String>{};
  bool scanning = false;
  int _revision = 0;
  HttpClient? _client;
  Timer? _timer;
  static final _direct = RegExp(r'open connection to ([a-z0-9.-]+):\d+ using outbound/direct\[', caseSensitive: false);
  static final _failure = RegExp(
    'timeout|deadline exceeded|refused|unreachable|no route|no such host|connection reset|network is down',
    caseSensitive: false,
  );
  void observe(String message) {
    if (sources.isEmpty || message.contains('0.0.0.0:') || message.contains('[::]:') || !_failure.hasMatch(message)) {
      return;
    }
    final host = _direct.firstMatch(message)?[1]?.toLowerCase();
    if (host != null && sources.containsKey(host) && failures.add(host)) notifyListeners();
  }

  void configure(List<String> rules, int? port) {
    _cancel();
    sources.clear();
    failures.clear();
    unavailable.clear();
    final roots = rules.where(publicName).toSet();
    scanning = port != null && roots.isNotEmpty;
    notifyListeners();
    if (!scanning || port == null) return;
    final revision = _revision;
    _timer = Timer(const Duration(seconds: 2), () async {
      for (final root in roots) {
        if (revision != _revision) return;
        final client = _client = HttpClient()
          ..findProxy = ((_) => 'PROXY 127.0.0.1:$port')
          ..connectionTimeout = const Duration(seconds: 5);
        try {
          final found = await scanSite(client, root).timeout(const Duration(seconds: 15));
          if (revision != _revision) return;
          for (final host in found) {
            if (!covered(host, rules) && sources.length < 256) sources.putIfAbsent(host, () => root);
          }
        } catch (_) {
          if (revision == _revision) unavailable.add(root);
        } finally {
          client.close(force: true);
        }
        if (revision == _revision) notifyListeners();
      }
      if (revision == _revision) {
        scanning = false;
        notifyListeners();
      }
    });
  }

  void _cancel() {
    _revision++;
    _timer?.cancel();
    _client?.close(force: true);
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }
}
