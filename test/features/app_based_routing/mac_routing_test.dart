import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/mac_routing.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/router_dns.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

void main() {
  const bundle = '/Applications/Example Chat.app';
  const site = 'example.org';
  const both = MacRouting(mode: MacMode.selected, apps: [bundle], sites: [site], podkop: true);
  List<Rule> rules(MacRouting choice) => choice.route.effectiveRules([], macOS: true, podkop: choice.podkop);
  Map<String, dynamic> json(MacRouting choice) =>
      RouteRule(rules: rules(choice)).toProto3Json()! as Map<String, dynamic>;

  test('preserves both lists and Podkop across sessions and standard mode', () {
    final saved = MacRouting.decode(both.encode());
    expect(saved.encode(), both.encode());
    final paused = MacRouting.decode(MacRouting(apps: saved.apps, sites: saved.sites).encode());
    expect(paused.apps, [bundle]);
    expect(paused.sites, [site]);
    expect(rules(paused), isEmpty);
    expect(() => rules(const MacRouting(mode: MacMode.selected)), throwsStateError);
  });
  test('combines app and domain as independent proxy rules before direct fallback', () {
    final result = rules(both);
    expect(result.first.processPaths, [bundle]);
    expect(result[1].domainSuffixes, [site]);
    expect(result.take(2).every((r) => r.outbound == Outbound.proxy), isTrue);
    expect(result[2].ipCidrs, ['198.18.0.0/15']);
    expect(result.skip(2).every((r) => r.outbound == Outbound.direct), isTrue);
    expect(result.map((r) => r.listOrder), List.generate(result.length, (i) => i));
    expect((RouteRule()..mergeFromProto3Json(json(both))).rules.first.processPaths, [bundle]);
  });
  test('exceptions bypass VPN without creating direct catch-all', () {
    const choice = MacRouting(mode: MacMode.except, apps: [bundle], sites: [site], podkop: true);
    final result = rules(choice);
    expect(result, hasLength(2));
    expect(result.every((r) => r.outbound == Outbound.direct), isTrue);
    expect(WindowsAppRouting.routeChanged(json(choice), json(both)), isTrue);
    expect(WindowsAppRouting.routeChanged(json(choice), json(const MacRouting())), isTrue);
  });
  test('apps or domains can be used independently', () {
    expect(rules(const MacRouting(mode: MacMode.selected, sites: [site])).first.domainSuffixes, [site]);
    expect(rules(const MacRouting(mode: MacMode.selected, apps: [bundle])).first.processPaths, [bundle]);
    expect(MacRouting.isBundle('/Applications/../bad.app'), isFalse);
    expect(MacRouting.isBundle('relative.app'), isFalse);
  });
  test('Mac router must match DNS on the physical default interface', () {
    const routes = 'default 10.1.1.1 UGSc utun4\ndefault 192.168.10.1 UGScg en0\ndefault 192.168.1.1 UGScI en1';
    const dns = 'resolver #1\n nameserver[0] : 192.168.10.1\n if_index : 4 (en0)';
    expect(RouterDns.macGateway(routes, dns), '192.168.10.1');
    expect(RouterDns.macGateway(routes, dns.replaceAll('en0', 'en1')), isNull);
    expect(RouterDns.macGateway(routes, dns.replaceAll('192.168.10.1', '1.1.1.1')), isNull);
    expect(RouterDns.macGateway('default 1.1.1.1 UGSc en0', dns), isNull);
  });
  test('macOS discovers installed applications and versioned helpers', () async {
    final catalog = await MacRouting.installed();
    expect(catalog, isNotEmpty);
    expect(catalog.every(MacRouting.isBundle), isTrue);
    final root = await Directory.systemTemp.createTemp('routing-test-');
    addTearDown(() => root.delete(recursive: true));
    final app = '${root.path}/Demo.app';
    final main = '$app/Contents/MacOS/Demo';
    final helper = '$app/Contents/Frameworks/Demo.framework/Versions/A/Helpers/Web.app/Contents/MacOS/Web';
    for (final path in [main, helper]) {
      await File(path).create(recursive: true);
      expect((await Process.run('/bin/chmod', ['755', path])).exitCode, 0);
    }
    await File('$app/Contents/MacOS/notes.txt').create();
    expect(await MacRouting.executables(app), unorderedEquals([main, helper]));
    await expectLater(MacRouting.executables('${root.path}/Missing.app'), throwsA(isA<FileSystemException>()));
  }, skip: !Platform.isMacOS);
}
