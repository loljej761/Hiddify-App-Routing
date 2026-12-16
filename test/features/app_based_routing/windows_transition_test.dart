import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/route_conflict.dart';

void main() {
  test('B08 profile preserves choices and pins', () {
    const both = WindowsAppRouting(
      mode: WindowsAppRoutingMode.selected,
      selected: ['a.exe'],
      targets: ['example.org'],
      pinned: ['a.exe'],
    );
    final profile = both.withMode(WindowsAppRoutingMode.standard);
    expect(profile.custom, isFalse);
    expect(profile.pinned, both.pinned);
    expect(profile.resumeSelection().combined, isTrue);
    expect(profile.resumeSelection().sites, both.sites);
  });
  test('A07 conflict preserves concurrent additions and removals', () {
    expect(replayChanges(['A', 'B'], ['A', 'C'], ['B', 'D']), ['D', 'C']);
    expect(replayChanges(['A'], ['A', 'B'], ['A', 'B', 'C']), ['A', 'B', 'C']);
  });
  test('A06 last removal affects only its own list', () {
    final both = const WindowsAppRouting().useApps(['App.exe']).scope(WindowsAppRoutingMode.sites, ['example.org']);
    final noSites = both.editDomains(vpn: [], direct: [], excludingSites: false);
    expect(noSites.selected, ['App.exe']);
    expect(noSites.isSelective, isTrue);
    expect(noSites.sites, isEmpty);
    expect(noSites.clearApps().custom, isFalse);
    expect(both.clearApps().mode, WindowsAppRoutingMode.sites);
    expect(both.pauseSites().sites, ['example.org']);
    expect(both.pauseSites().bySite, isFalse);
    final direct = both.exceptSites(['example.com']).scope(WindowsAppRoutingMode.except, ['Demo.exe']);
    expect(direct.exceptSites([]).directApps, ['Demo.exe']);
    expect(direct.scope(WindowsAppRoutingMode.except, []).directSites, ['example.com']);
    expect(direct.exceptSites([]).scope(WindowsAppRoutingMode.except, []).custom, isFalse);
    expect(direct.forLogin(['App.exe']).directApps, ['Demo.exe']);
  });

  test('A04 old records migrate on write only and invalid records cannot be applied', () {
    for (final raw in [
      '{"mode":"all","selected":["Demo.exe"]}',
      '{"mode":"sites","targets":["example.org"]}',
      '{"mode":"except","targets":["App.exe"],"directSites":["example.net"]}',
    ]) {
      final first = WindowsAppRouting.decode(raw).encode();
      expect(WindowsAppRouting.decode(first).encode(), first);
    }
    for (final raw in [
      '{',
      '{}',
      '{"schema":8,"mode":"standard"}',
      '{"mode":"except","targets":["example.org"]}',
      '{"mode":"sites","targets":[4]}',
    ]) {
      expect(WindowsAppRouting.tryDecode(raw), isNull);
      expect(() => loadRoute(raw, const WindowsAppRouting()), throwsFormatException);
    }
  });

  test('A02 A03 A08 dormant lists never become rules in another mode', () {
    final vpn = const WindowsAppRouting().useApps(['App.exe']).scope(WindowsAppRoutingMode.sites, ['example.org']);
    final direct = vpn.scope(WindowsAppRoutingMode.except, ['Demo.exe']).exceptSites(['example.net']);
    final off = direct.withMode(WindowsAppRoutingMode.standard);
    expect(off.activeVpnSites, isEmpty);
    expect(off.directApps, ['Demo.exe']);
    expect(off.selected, ['App.exe']);
    expect(off.sites, ['example.org']);
    expect(off.directSites, ['example.net']);
    expect(off.effectiveRules([]), isEmpty);
    final back = off.withMode(WindowsAppRoutingMode.except).effectiveRules([]);
    expect(back.map((r) => r.listOrder), [0, 1]);
    expect(back.first.domainSuffixes, ['example.net']);
    expect(back.last.processNames, ['Demo.exe']);
    final sites = off.withMode(WindowsAppRoutingMode.sites);
    expect(sites.effectiveRules([]).first.domainSuffixes, ['example.org']);
    expect(sites.effectiveRules([]).expand((r) => r.processNames), isEmpty);
    expect(sites.useApps(['App.exe']).effectiveRules([]).expand((r) => r.processNames), ['App.exe']);
  });

  test('A05 active exception details agree with count', () {
    final one = const WindowsAppRouting().exceptSites(['example.org']);
    expect(one.activeExceptions, ['example.org']);
    final two = one.scope(WindowsAppRoutingMode.except, ['Demo.exe']);
    expect(two.activeExceptions, ['Demo.exe', 'example.org']);
    expect(two.activeExceptions.length, two.exceptionCount);
    expect(two.useApps(['App.exe']).activeExceptions, isEmpty);
  });
  test('A01 exception apps survive profile and site round trip', () {
    final both = const WindowsAppRouting().scope(WindowsAppRoutingMode.except, ['Demo.exe']).exceptSites([
      'example.org',
    ]);
    expect(both.exceptionCount, 2);
    final off = both.withMode(WindowsAppRoutingMode.standard);
    expect(off.exceptionCount, 0);
    expect(off.effectiveRules([]), isEmpty);
    final restored = loadRoute(encodeRoute(off), off).exceptSites(off.directSites);
    expect(restored.exceptionCount, 2);
    expect(restored.effectiveRules([]).last.processNames, ['Demo.exe']);
  });
}
