import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/app_based_routing/model/mac_routing.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/connection/data/connection_repository.dart';
import 'package:hiddify/features/log/model/log_level.dart';
import 'package:hiddify/features/route_rules/notifier/rules_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/router_dns.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  test('Mac TUN keeps router DNS through profile merging without adding a bypass', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: [rulesNotifierProvider.overrideWith(_NoRules.new)]);
    addTearDown(container.dispose);
    final prefs = await container.read(sharedPreferencesProvider.future);
    final repo = ConfigOptionRepository(
      preferences: prefs,
      getConfigOptions: () => container.read(ConfigOptions.singboxConfigOptions),
    );
    await container.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.tun);
    for (final mode in MacMode.values) {
      await container.read(MacRouting.preferences.notifier).update(MacRouting(mode: mode, sites: [site], podkop: true));
      final options = repo.fullOptionsOverrided(null).getOrElse((e) => throw e);
      expect(options.mtu, 1400);
      expect(options.macRouterDns, isTrue);
      expect(options.toJson(), isNot(contains('mac-router-dns')));
      final applied = await RouterDns.resolve(options, lookup: () async => '192.168.10.1');
      expect(applied.directDnsAddress, 'udp://192.168.10.1');
      expect(applied.remoteDnsAddress, options.remoteDnsAddress);
      expect(applied.routeRule, options.routeRule);
      expect(applied.enableFakeDns, isFalse);
      const restart = ConnectionRepositoryImpl.macRequiresRestart;
      expect(restart(options, options), isFalse);
      expect(restart(options, options.copyWith(mtu: 1280)), isTrue);
      expect(restart(options, options.copyWith(logLevel: LogLevel.trace)), isTrue);
      expect(restart(options, options.copyWith(macRouterDns: false)), isTrue);
    }
    await container.read(ConfigOptions.mtu.notifier).update(1360);
    expect(container.read(ConfigOptions.singboxConfigOptions).mtu, 1360);
    await container.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.proxy);
    final proxy = container.read(ConfigOptions.singboxConfigOptions);
    expect(proxy.macRouterDns, isFalse);
    expect(await RouterDns.resolve(proxy, lookup: () => throw StateError('unexpected discovery')), same(proxy));
  }, skip: !Platform.isMacOS);

  test('system proxy uses desktop rules, app paths and Podkop without enabling TUN', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: [rulesNotifierProvider.overrideWith(_NoRules.new)]);
    addTearDown(container.dispose);
    final prefs = await container.read(sharedPreferencesProvider.future);
    final repo = ConfigOptionRepository(
      preferences: prefs,
      getConfigOptions: () => container.read(ConfigOptions.singboxConfigOptions),
    );
    final root = await Directory.systemTemp.createTemp('proxy-test-');
    addTearDown(() => root.delete(recursive: true));
    final app = '${root.path}/Demo.app';
    final main = '$app/Contents/MacOS/Demo';
    await File(main).create(recursive: true);
    expect((await Process.run('/bin/chmod', ['755', main])).exitCode, 0);
    await container.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.systemProxy);
    for (final m in MacMode.values) {
      final choice = MacRouting(mode: m, apps: [app], sites: [site], podkop: true);
      await container.read(MacRouting.preferences.notifier).update(choice);
      final options = repo.fullOptionsOverrided(null).getOrElse((e) => throw e);
      expect(options.enableTun, isFalse);
      expect(options.setSystemProxy, isTrue);
      expect(options.routeRule, json(choice));
      final applied = await RouterDns.resolve(await MacRouting.resolve(options), lookup: () async => '192.168.10.1');
      expect(applied.directDnsAddress, 'udp://192.168.10.1');
      expect(applied.remoteDnsAddress, options.remoteDnsAddress);
      expect(applied.enableTun, isFalse);
      expect(applied.setSystemProxy, isTrue);
      expect(ConnectionRepositoryImpl.macRequiresRestart(options, options.copyWith(macRouterDns: false)), isTrue);
      final r = (RouteRule()..mergeFromProto3Json(applied.routeRule)).rules;
      if (m == MacMode.standard) {
        expect(r, isEmpty);
      } else {
        expect(r.first.processPaths, [main]);
        expect(r[1].domainSuffixes, [site]);
        expect(r.first.outbound, m == MacMode.except ? Outbound.direct : Outbound.proxy);
      }
    }
  }, skip: !Platform.isMacOS);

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

class _NoRules extends RulesNotifier {
  @override
  List<Rule> build() => [];
}
