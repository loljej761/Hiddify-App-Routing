import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/windows_tools/site_observation.dart';

Map<String, dynamic> row(String name, {String exe = 'chrome.exe', String route = 'direct'}) => {
  'metadata': {'host': name, 'processPath': 'C:/Browser/$exe'},
  'chains': [route],
};
void main() {
  testWidgets('F05 F06 F08 select two of ten and mark repeat evidence', (t) async {
    int reads = 0;
    Set<String>? added;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                added = await showDialog<Set<String>>(
                  context: context,
                  builder: (_) => SiteObservation(
                    port: 1234,
                    sites: const ['example.org'],
                    known: const {},
                    related: (_, host) => host == 'x9.org',
                    reader: () async =>
                        reads++ % 10 == 0 ? [] : [for (int i = 0; i < 10; i++) row('x$i.org', route: 'custom')],
                  ),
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
    for (final label in ['Начать проверку', 'Повторить']) {
      await t.tap(find.text(label));
      await t.pump();
      for (int i = 0; i < 20; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await t.pumpAndSettle();
      expect(find.textContaining('Не удалось определить'), findsNWidgets(10));
      expect(
        t
            .widget<Text>(find.descendant(of: find.byType(CheckboxListTile).first, matching: find.byType(Text)).first)
            .data,
        'x9.org',
      );
    }
    expect(find.textContaining('Замечено повторно'), findsNWidgets(10));
    for (final host in ['x9.org', 'x0.org']) {
      await t.ensureVisible(find.text(host));
      await t.pumpAndSettle();
      await t.tap(find.text(host));
      await t.pumpAndSettle();
    }
    await t.tap(find.text('Добавить выбранные · 2'));
    await t.pumpAndSettle();
    expect(added, {'x9.org', 'x0.org'});
  });

  test('F04 F10 exclude unrelated processes, background, known sites and cap session', () {
    final data = SiteEvidence();
    void add(List<dynamic> list, {bool baseline = false}) =>
        data.sample(list, 'chrome.exe', {'saved.org'}, baseline: baseline);
    add([row('before.org')], baseline: true);
    add([
      row('before.org'),
      row('a.saved.org'),
      row('hidden.org', exe: 'other.exe'),
      row('127.0.0.1'),
      row('x.local'),
      row('cdn.org.', exe: 'CHROME.EXE'),
      row('ads.org', route: 'block'),
      row('ads.org'),
    ]);
    expect(data.routes, {'cdn.org': 'Напрямую', 'ads.org': 'Блокировка'});
    add([for (var i = 0; i < 100; i++) row('a$i.org')]);
    expect(data.routes.length, 48);
    data.clear();
    expect(data.routes, isEmpty);
    expect(data.background, isEmpty);
  });
  testWidgets('F02 F03 no poll before consent, disconnect stops collection', (t) async {
    var count = 0;
    Future<void> mount(int? port) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SiteObservation(
            port: port,
            known: const {},
            sites: const ['example.org'],
            related: (_, _) => false,
            reader: () async {
              count++;
              return [];
            },
          ),
        ),
      ),
    );
    await mount(1234);
    await t.pump(const Duration(seconds: 3));
    expect(count, 0);
    expect(find.textContaining('приватные'), findsOneWidget);
    await t.tap(find.text('Начать проверку'));
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    expect(count, 2);
    expect(find.text('Остановить'), findsOneWidget);
    await mount(null);
    await t.pump(const Duration(seconds: 30));
    expect(count, 2);
    expect(find.textContaining('Для проверки подключите VPN'), findsOneWidget);
  });
  testWidgets('F07 F08 manual selection only, expiry wipes names', (t) async {
    t.view.physicalSize = const Size(620, 435);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var count = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SiteObservation(
            port: 1234,
            known: const {},
            sites: const ['example.org'],
            related: (_, host) => host == 'cdn.org',
            reader: () async => ++count == 1 ? [] : [row('ads.org', route: 'block'), row('cdn.org')],
          ),
        ),
      ),
    );
    await t.tap(find.text('Начать проверку'));
    await t.pump();
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await t.pumpAndSettle();
    expect(count, 10);
    expect(find.textContaining('Добавить выбранные'), findsNothing);
    expect(t.widget<CheckboxListTile>(find.byType(CheckboxListTile).last).onChanged, isNull);
    await t.ensureVisible(find.text('cdn.org'));
    await t.tap(find.text('cdn.org'));
    await t.pumpAndSettle();
    expect(find.text('Добавить выбранные · 1'), findsOneWidget);
    await t.pump(const Duration(minutes: 2));
    await t.pumpAndSettle();
    expect(find.text('cdn.org'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
