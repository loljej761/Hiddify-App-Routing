import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/health.dart';
import 'package:hiddify/features/windows_tools/router_dns.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

void main() {
  test('J06 release API failure is independent of core, DNS and site response', () async {
    for (final live in [true, false]) {
      final report = await networkChecks(
        running: live,
        site: 'example.org',
        dns: (_) async => true,
        api: () async {
          if (live) throw const FormatException();
          return true;
        },
        https: (_) async => live,
      );
      expect(report[0], live ? 'Ядро запущено' : 'Ядро не запущено');
      expect(report[1], contains('адрес получен'));
      expect(report[2], contains(live ? 'не подтвердил' : 'отвечает'));
      expect(report[3], contains(live ? 'есть ответ' : 'ответ не получен'));
    }
  });

  test('J03 choose unique physical gateway on each lookup without fallback', () {
    Map<String, Object> adapter(String ip, int metric, {bool physical = true, bool dns = true}) => {
      'metric': metric,
      'physical': physical,
      'gateway': ip,
      'dns': dns ? [ip] : <String>[],
    };
    final ethernet = adapter('192.168.1.1', 10);
    final wifi = adapter('10.0.0.1', 30);
    final tunnel = adapter('172.16.0.1', 1, physical: false);
    String? lookup(List<Object> rows) => RouterDns.windowsGateway(jsonEncode(rows));
    expect(lookup([wifi, ethernet, tunnel]), '192.168.1.1');
    expect(lookup([wifi, tunnel]), '10.0.0.1');
    expect(lookup([tunnel]), isNull);
    expect(lookup([ethernet, adapter('10.0.0.1', 10)]), isNull);
    expect(lookup([wifi, adapter('192.168.1.1', 2, dns: false)]), isNull);
    expect(lookup([adapter('8.8.8.8', 1)]), isNull);
    expect(RouterDns.windowsGateway('invalid'), isNull);
  });
  test('J04 J05 first generated rule for browser, transport and filter matrix', () {
    final config = const WindowsAppRouting().useApps(['Chrome.exe']).scope(WindowsAppRoutingMode.sites, [
      'example.org',
    ]);
    expect(WindowsAppRouting.isBrowser('Chrome.exe'), isTrue);
    final rules = config.effectiveRules([
      Rule(name: 'block', enabled: true, outbound: Outbound.block, domainSuffixes: ['blocked.example.org']),
    ]);
    for (final transport in [Network.tcp, Network.udp]) {
      for (final app in ['Chrome.exe', 'other.exe']) {
        for (final host in [
          'example.org',
          'a.example.org',
          'notexample.org',
          'other.net',
          'blocked.example.org',
          '192.0.2.1',
          '2001:db8::1',
        ]) {
          final ip = host.contains(':') || host == '192.0.2.1';
          final actual = rules.firstWhere((r) {
            if (r.domainSuffixes.isNotEmpty) return r.domainSuffixes.any((s) => host == s || host.endsWith('.$s'));
            if (r.processNames.isNotEmpty) return r.processNames.contains(app);
            if (r.domainRegexes.isNotEmpty) return !ip && RegExp(r.domainRegexes.first).hasMatch(host);
            return r.network == transport;
          });
          final expected = host == 'blocked.example.org'
              ? Outbound.block
              : app == 'Chrome.exe' || host == 'example.org' || host == 'a.example.org'
              ? Outbound.proxy
              : Outbound.direct;
          expect(actual.outbound, expected, reason: '$app $transport $host -> ${actual.name}');
        }
      }
    }
  });
}
