import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/ports.dart';
import 'package:hiddify/features/windows_tools/router_dns.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

void main() {
  test('Podkop applies to selected traffic only, with application and site rules first', () {
    const base = WindowsAppRouting();
    expect(base.effectiveRules([], podkop: true), isEmpty);
    final combined = base.useApps(['Chat.exe']).scope(WindowsAppRoutingMode.sites, ['media.example']);
    final rules = combined.effectiveRules([], podkop: true);
    expect(rules.take(2).every((r) => r.outbound == Outbound.proxy), isTrue);
    expect(rules[2].name, RouterDns.ruleName);
    expect(rules[2].ipCidrs, ['198.18.0.0/15']);
    expect(rules[2].outbound, Outbound.direct);
    expect(combined.effectiveRules([]).any((r) => r.name == RouterDns.ruleName), isFalse);
    expect(combined.scope(WindowsAppRoutingMode.except, ['Chat.exe']).effectiveRules([], podkop: true).length, 1);
    expect(RouterDns.privateGateway('192.168.10.1'), isTrue);
    for (final address in ['172.32.0.1', 'localhost', '127.0.0.1', '8.8.8.8', '10.0.0.1:53', '198.18.0.1']) {
      expect(RouterDns.privateGateway(address), isFalse);
    }
  });
  test('site and application matches are independent and inactive sites survive mode changes', () {
    final apps = const WindowsAppRouting().useApps(['Discord.exe']);
    final both = apps.scope(WindowsAppRoutingMode.sites, ['site.example']);
    final rules = both.effectiveRules([]);
    expect(rules[0].domainSuffixes, ['site.example']);
    expect(rules[0].processNames, isEmpty);
    expect(rules[1].processNames, ['Discord.exe']);
    expect(rules[1].domainSuffixes, isEmpty);
    expect(rules.take(2).every((r) => r.outbound == Outbound.proxy), isTrue);
    expect(rules.skip(2).every((r) => r.outbound == Outbound.direct), isTrue);
    expect(both.forLogin(['App.exe']).combined, isTrue);
    expect(both.pauseSites().selected, apps.selected);
    expect(both.pauseSites().bySite, isFalse);
    final other = both.scope(WindowsAppRoutingMode.except, ['Other.exe']).addFavorites(['Game.exe']).useApps([
      'Game.exe',
    ]);
    expect(other.bySite, isFalse);
    expect(other.sites, ['site.example']);
    expect(other.targets, isEmpty);
  });
  test('browser uses an isolated profile and one proxy without direct fallback', () {
    final args = browserArgs(20810, 'isolated profile');
    expect(args, contains('--user-data-dir=isolated profile'));
    expect(args, contains('--proxy-server=http://127.0.0.1:20810'));
  });
  test('domain suffixes are normalized without overmatching paths or IPs', () {
    expect(WindowsAppRouting.domains('Example.org\n*.example.org, news.example.net.'), [
      'example.org',
      'news.example.net',
    ]);
    for (final bad in ['https://test.com', '127.0.0.1', 'a..b', 'user@site.org', '*', 'example.org/path', 'x-.com']) {
      expect(() => WindowsAppRouting.domains(bad), throwsFormatException);
    }
  });
  test('site rules and bypass rules survive serialization and force the core to replace the route', () {
    const base = WindowsAppRouting(pinned: ['Editor.exe']);
    final sites = base.scope(WindowsAppRoutingMode.sites, ['example.org']);
    final except = WindowsAppRouting.decode('{"mode":"except","targets":["Editor.exe"],"pinned":["Editor.exe"]}');
    final rules = sites.effectiveRules([]);
    expect(rules.first.domainSuffixes, ['example.org']);
    expect(rules.first.outbound, Outbound.proxy);
    expect(rules.last.outbound, Outbound.direct);
    final blocked = Rule(enabled: true, name: 'policy', outbound: Outbound.block, domains: ['deny.example']);
    final bypass = except.effectiveRules([blocked]);
    expect(bypass.first.outbound, Outbound.block);
    expect(bypass.last.outbound, Outbound.direct);
    expect(bypass.last.processNames, ['Editor.exe']);
    expect(except.pin('Other.exe').targets, except.targets);
    Map<String, dynamic> encode(WindowsAppRouting value) =>
        RouteRule(rules: value.effectiveRules([])).toProto3Json()! as Map<String, dynamic>;
    expect(WindowsAppRouting.routeChanged(encode(sites), encode(except)), isTrue);
    expect(WindowsAppRouting.routeChanged(encode(sites), encode(sites.pin('Editor.exe'))), isFalse);
    expect(WindowsAppRouting.routeChanged(encode(except), encode(base)), isTrue);
  });
  test('active traffic groups by executable without showing account names or directories', () {
    expect(
      DesktopTraffic.totals([
        {
          'metadata': {'processPath': r'C:\Apps\Test.exe (Alice)'},
          'upload': 123,
          'download': 100,
        },
        {
          'metadata': {'processPath': r'C:\Apps\Test.exe'},
          'upload': 15,
        },
      ]),
      {'Test.exe': 238},
    );
  });
  test('the local connections endpoint requires the same secret used by settings', () async {
    if (!Platform.isWindows) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final settings = jsonDecode(DesktopTraffic.settings({'enable-clash-api': true})) as Map;
    expect(settings['web-secret'], isNotEmpty);
    server.listen((request) async {
      if (request.headers.value('authorization') != 'Bearer ${settings['web-secret']}') {
        request.response.statusCode = 401;
      }
      request.response.write('{"connections":[]}');
      await request.response.close();
    });
    expect(await DesktopTraffic.read(server.port), isEmpty);
  });
  test('dedicated proxy ports bind to loopback and exclude profile routing and inbound configuration', () {
    final generated = portConfig(
      '{"inbounds":[{"listen":"0.0.0.0"}],"outbounds":[{"type":"socks","tag":"work"}]}',
      20810,
    );
    expect(generated['inbounds'], [
      {'type': 'mixed', 'listen': '127.0.0.1', 'listen_port': 20810},
    ]);
    expect(generated['route'], {'final': 'work'});
    expect(() => portConfig('{"outbounds":[{"type":"direct"}]}', 20810), throwsFormatException);
  });
}
