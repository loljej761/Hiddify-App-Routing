import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/app_based_routing/model/mac_routing.dart';
import 'package:hiddify/features/app_based_routing/model/site_dependencies.dart';
import 'package:hiddify/features/app_based_routing/overview/mac_routing_dialog.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Only resource hosts are offered, never links, local addresses, paths or query strings', () {
    expect(
      resources('''
 <script src="//static.example.org/script.js?private=1"></script>
 <link rel="preload" href="https://static.example.org/font"/>
 <style>body{background:url("https://img.example.org/image")}</style>
 <img src="/asset"><img src="https://127.0.0.1/">
 <img src="https://router.lan/"><img src="https://user@other.example.org/">
 <a href="https://unrelated.example.org/">link</a>
 ''', Uri.https('example.com', '/')),
      {'static.example.org', 'img.example.org'},
    );
    expect(covered('web.example.com', ['example.com']), isTrue);
    expect(covered('notexample.com', ['example.com']), isFalse);
  });
  test('Only matching direct failures are marked, once per host', () {
    final data = SiteDependencies();
    addTearDown(data.dispose);
    data.sources['static.example.org'] = 'example.com';
    var changes = 0;
    data.addListener(() => changes++);
    const line = 'open connection to static.example.org:443 using outbound/direct[direct]: dial tcp: i/o timeout';
    data.observe(line.replaceFirst('direct', 'proxy'));
    data.observe(line.replaceFirst('static', 'other'));
    data.observe(line.replaceFirst('i/o timeout', 'context canceled'));
    data.observe(line.replaceFirst('tcp:', 'tcp 0.0.0.0:443:'));
    expect(changes, 0);
    data.observe(line);
    data.observe(line);
    expect(changes, 1);
    expect(data.failures, {'static.example.org'});
    data.configure([], null);
    expect(data.sources, isEmpty);
    expect(data.failures, isEmpty);
  });
  testWidgets('Adding an observed dependency edits only the draft', (tester) async {
    SharedPreferences.setMockInitialValues({
      'service-mode': 'system-proxy',
      'mac-monitored-sites-v1': 'other.example.org',
      'mac-routing-v1': const MacRouting(mode: MacMode.selected, sites: ['example.com']).encode(),
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(sharedPreferencesProvider.future);
    container.read(siteDependencies).sources['static.example.org'] = 'example.com';
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: MacRoutingDialog())),
      ),
    );
    await tester.pump();
    expect(container.read(checkAllSites), isTrue);
    expect(find.text('Check all sites in the VPN list'), findsOneWidget);
    expect(find.text('Check saved sites'), findsNothing);
    final draft = tester.widget<TextField>(find.byType(TextField).first).controller!;
    final button = find.byTooltip('Add to list');
    await tester.ensureVisible(button);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(button);
    await tester.pump();
    expect(draft.text, 'example.com\nstatic.example.org');
    expect(container.read(MacRouting.preferences).sites, ['example.com']);
  });
}
