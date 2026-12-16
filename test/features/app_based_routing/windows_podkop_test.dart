import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/connection/model/connection_status.dart';
import 'package:hiddify/features/route_rules/notifier/rules_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/control.dart' as tools;
import 'package:hiddify/features/windows_tools/route_application.dart';
import 'package:hiddify/features/windows_tools/router_dns.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Empty extends RulesNotifier {
  @override
  List<Rule> build() => [];
}

void main() {
  test('B07 a stale response or failed start cannot confirm saved rules', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final tracker = c.read(routeApplication.notifier);
    const connected = Connected();
    final desired =
        RouteRule(rules: const WindowsAppRouting().exceptSites(['example.org']).effectiveRules([])).toProto3Json()!
            as Map<String, dynamic>;
    String label(ConnectionStatus status) => c.read(routeApplication).describe(status, desired);
    expect(label(const Disconnected()), contains('до подключения'));
    final old = tracker.begin();
    final latest = tracker.begin();
    tracker.finish(old, desired);
    expect(label(connected), contains('Применяется'));
    tracker.finish(latest, {});
    expect(label(connected), contains('предыдущие'));
    expect(deferRouteChange({}, desired), isTrue);
    expect(deferRouteChange(desired, desired), isFalse);
    tracker.finish(tracker.begin(), null);
    expect(label(connected), contains('не подтвердил'));
    tracker.finish(tracker.begin(), desired);
    expect(label(connected), 'Правила действуют');
    expect(c.read(routeApplication).matches(desired), isTrue);
    tracker.begin();
    expect(c.read(routeApplication).matches(desired), isFalse);
    expect(label(const HotReloading()), contains('Применяется'));
  });

  test('A04 backup before migration and guard unknown versions', () async {
    const key = 'windows-app-routing';
    const legacy = '{"mode":"except","targets":["Game.exe"]}';
    SharedPreferences.setMockInitialValues({key: legacy});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final prefs = await c.read(sharedPreferencesProvider.future);
    final provider = WindowsAppRouting.preferences;
    final old = c.read(provider);
    expect(old.directApps, ['Game.exe']);
    expect(prefs.get(key), legacy);
    await c.read(provider.notifier).update(old);
    await c.read(provider.notifier).update(old);
    expect(prefs.get('$key-before-schema-1'), legacy);
    expect(prefs.get(key), old.encode());
    for (final broken in [
      '',
      '{"schema":2,"mode":"standard"}',
      '{"mode":"sites","targets":null}',
      '{"mode":"selected","selected":["invalid"]}',
    ]) {
      await prefs.setString(key, broken);
      await c.read(provider.notifier).update(const WindowsAppRouting());
      expect(c.read(provider), old);
      expect(prefs.get(key), broken);
    }
  });

  test('Windows DNS matrix uses the router only for selective TUN and never inverts exceptions', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer(overrides: [rulesNotifierProvider.overrideWith(_Empty.new)]);
    addTearDown(c.dispose);
    await c.read(sharedPreferencesProvider.future);
    const base = WindowsAppRouting();
    final apps = base.useApps(['Demo.exe']);
    final sites = base.scope(WindowsAppRoutingMode.sites, ['example.org']);
    final except = base.exceptSites(['example.net']);
    final routes = {
      base: false,
      apps: true,
      sites: true,
      sites.useApps(['Demo.exe']): true,
      except: false,
      except.scope(WindowsAppRoutingMode.except, ['Demo.exe']): false,
    };
    for (final mode in [ServiceMode.tun, ServiceMode.proxy, ServiceMode.systemProxy]) {
      await c.read(ConfigOptions.serviceMode.notifier).update(mode);
      for (final enabled in [true, false]) {
        await c.read(tools.podkop.notifier).update(enabled);
        for (final entry in routes.entries) {
          await c.read(WindowsAppRouting.preferences.notifier).update(entry.key);
          final config = c.read(ConfigOptions.singboxConfigOptions);
          final rules = (RouteRule()..mergeFromProto3Json(config.routeRule)).rules;
          final active = mode == ServiceMode.tun && enabled && entry.value;
          expect(rules.any((r) => r.name == RouterDns.ruleName), active);
          var calls = 0;
          final applied = await RouterDns.resolve(
            config,
            lookup: () async {
              calls++;
              return '192.168.10.1';
            },
          );
          expect(calls, active ? 1 : 0);
          expect(applied.routeRule, config.routeRule);
          expect(applied.remoteDnsAddress, config.remoteDnsAddress);
          if (active) {
            expect(applied.directDnsAddress, 'udp://192.168.10.1');
            expect(applied.enableFakeDns, isFalse);
            await expectLater(RouterDns.resolve(config, lookup: () async => null), throwsStateError);
          } else {
            expect(applied, same(config));
          }
          if (entry.key.excluding && mode == ServiceMode.tun) {
            expect(rules.first.domainSuffixes, ['example.net']);
            expect(rules.length, entry.key.directApps.isEmpty ? 1 : 2);
            expect(
              rules.every((r) => r.outbound == Outbound.direct && r.domainRegexes.isEmpty && r.ipCidrs.isEmpty),
              isTrue,
            );
          }
        }
      }
    }
  }, skip: !Platform.isWindows);
}
