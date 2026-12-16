import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

// Independent fixture evaluator for the selector subset used by this matrix.
// It checks what Windows serializes, not what an installed core does with packets.
Rule? firstMatch(List<Rule> rules, String host, String app, Network protocol) {
  final domain = InternetAddress.tryParse(host) == null ? host : '';
  for (final rule in rules) {
    if (!rule.enabled || rule.network != Network.all && rule.network != protocol) continue;
    if (rule.processNames.isNotEmpty && !rule.processNames.contains(app)) continue;
    if (rule.domainSuffixes.isNotEmpty && !rule.domainSuffixes.any((s) => domain == s || domain.endsWith('.$s'))) {
      continue;
    }
    if (rule.domainRegexes.isNotEmpty && !rule.domainRegexes.any((s) => RegExp(s).hasMatch(domain))) continue;
    if (rule.ipCidrs.isNotEmpty || rule.processPaths.isNotEmpty) {
      throw UnsupportedError('Unexpected selector in protocol matrix');
    }
    return rule;
  }
  return null;
}

void main() {
  const both = WindowsAppRouting(
    mode: WindowsAppRoutingMode.selected,
    selected: ['chosen.exe'],
    targets: ['example.org'],
  );
  final except = both.exceptSites(['example.org']);
  final filter = Rule(name: 'filter', enabled: true, outbound: Outbound.block, domainSuffixes: ['blocked.example.org']);
  for (final protocol in [Network.tcp, Network.udp]) {
    final fallback = protocol == Network.tcp ? 'direct TCP' : 'direct UDP';
    for (final (config, host, app, label, outbound) in [
      (both, 'example.org', 'other.exe', 'sites', Outbound.proxy),
      (both, 'sub.example.org', 'other.exe', 'sites', Outbound.proxy),
      (both, 'fakeexample.org', 'other.exe', 'direct DNS and domain traffic', Outbound.direct),
      (both, 'example.org.other.org', 'other.exe', 'direct DNS and domain traffic', Outbound.direct),
      (both, '192.0.2.1', 'other.exe', fallback, Outbound.direct),
      (both, '2001:db8::1', 'other.exe', fallback, Outbound.direct),
      (both, 'example.org', 'chosen.exe', 'sites', Outbound.proxy),
      (both, 'unrelated.org', 'chosen.exe', 'VPN apps', Outbound.proxy),
      (both, 'blocked.example.org', 'chosen.exe', 'filter', Outbound.block),
      (except, 'sub.example.org', 'other.exe', 'direct sites', Outbound.direct),
      (except, 'blocked.example.org', 'other.exe', 'filter', Outbound.block),
      (except, 'fakeexample.org', 'other.exe', 'default', null),
    ]) {
      test('J04 ${config.mode.name} ${protocol.name} $host $app', () {
        final wire = RouteRule(rules: config.effectiveRules([filter])).writeToBuffer();
        final rules = RouteRule.fromBuffer(wire).rules;
        expect(rules.map((r) => r.listOrder), List.generate(rules.length, (i) => i));
        final actual = firstMatch(rules, host, app, protocol);
        final expected = label == 'filter' || label == 'default' ? label : 'Windows · $label';
        if (const bool.fromEnvironment('ROUTE_MATRIX_REPORT')) {
          debugPrintSynchronously('WIRE|${config.mode.name}|${jsonEncode(RouteRule(rules: rules).toProto3Json())}');
          debugPrintSynchronously(
            'MATRIX|${config.mode.name}|${protocol.name}|$host|$app|$expected|${actual?.name ?? "default"}|${actual?.outbound.name ?? "default"}|',
          );
        }
        expect(actual?.name ?? 'default', expected);
        expect(actual?.outbound, outbound);
      });
    }
  }
}
