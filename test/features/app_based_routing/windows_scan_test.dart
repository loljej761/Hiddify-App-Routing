import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

void main() {
  const vpn = WindowsAppRouting(mode: WindowsAppRoutingMode.sites, targets: ['example.org']);
  test('site exclusions survive backup, switch and app changes', () {
    final direct = vpn.exceptSites(['example.net']);
    expect(direct.effectiveRules([]).single.domainSuffixes, ['example.net']);
    expect(direct.effectiveRules([]).single.outbound, Outbound.direct);
    final both = loadRoute(encodeRoute(direct.scope(WindowsAppRoutingMode.except, ['Demo.exe'])), vpn);
    expect(both.exceptionCount, 2);
    expect(both.effectiveRules([]).last.processNames, ['Demo.exe']);
    expect(both.sites, vpn.sites);
    final back = both.scope(WindowsAppRoutingMode.sites, both.sites);
    expect(back.directSites, direct.directSites);
    expect(back.effectiveRules([]).first.outbound, Outbound.proxy);
    expect(direct.exceptSites([]).custom, isFalse);
  });
  test('extract only public dependencies and filter covered subdomains', () {
    expect(
      resources(
        '<script src="https://cdn.example.net/a"></script><img src="http://printer.local/a"><style>a{background:url(https://example.com/a)}</style>',
        Uri.https('example.org'),
      ),
      {'cdn.example.net', 'example.com'},
    );
    expect(covered('cdn.example.net', ['example.net']), isTrue);
    expect(publicName('127.0.0.1'), isFalse);
  });
  testWidgets('compact editor offers offline suggestions and site exclusions', (t) async {
    t.view.physicalSize = const Size(620, 504);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final scan = WindowsScan(vpn.sites, null, 1)..sources['example.net'] = 'example.org';
    addTearDown(scan.dispose);
    WindowsAppRouting? result;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () async {
                result = await showDialog<WindowsAppRouting>(
                  context: c,
                  builder: (_) => SiteEditor(config: vpn, scan: scan, bridge: TabBridge()),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('example.net'), findsOneWidget);
    await t.tap(find.text('Без VPN'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'example.com');
    await t.tap(find.text('Применить'));
    await t.pumpAndSettle();
    expect(result?.directSites, ['example.com']);
    expect(result?.sites, vpn.sites);
  });
}
