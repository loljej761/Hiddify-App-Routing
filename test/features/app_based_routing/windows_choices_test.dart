import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';

class _ConnectedBrowser extends TabBridge {
  @override
  bool get connected => true;
  @override
  Iterable<BrowserPage> get pages => List.generate(13, (i) => BrowserPage('tab$i.test', {}, null));
}

void main() {
  const config = WindowsAppRouting(
    mode: WindowsAppRoutingMode.selected,
    selected: ['Chat.exe'],
    targets: ['example.org', 'example.net', 'example.com'],
  );
  Future<void> mount(
    WidgetTester tester,
    ValueChanged<WindowsAppRouting?> result, {
    double width = 540,
    TabBridge? bridge,
  }) async {
    tester.view.physicalSize = Size(width, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: RouteChoices(
                config: config,
                tun: true,
                web: () async => result(
                  await showDialog<WindowsAppRouting>(
                    context: context,
                    builder: (_) => SiteEditor(config: config, bridge: bridge),
                  ),
                ),
                programs: () {},
                exceptions: () {},
                reset: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('long browser and saved lists share one viewport above the fixed actions', (tester) async {
    WindowsAppRouting? next;
    await mount(tester, (value) => next = value, width: 365, bridge: _ConnectedBrowser());
    await tester.tap(find.text('Сайты'));
    await tester.pumpAndSettle();
    final list = find.descendant(of: find.byType(SiteEditor), matching: find.byType(CustomScrollView));
    expect(list, findsOneWidget);
    final footer = tester.getRect(find.text('Сохранить'));
    expect(tester.getRect(list).bottom, lessThan(footer.top));
    expect(tester.getRect(find.byIcon(Icons.add_rounded).first).right, lessThan(tester.getRect(list).right - 14));
    await tester.tap(find.byIcon(Icons.add_rounded).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Все подсказки (12)'));
    await tester.tap(find.text('Все подсказки (12)'));
    await tester.pumpAndSettle();
    await tester.drag(list, const Offset(0, -1600));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Сохранить')), footer);
    await tester.tap(find.byTooltip('Убрать example.org'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(next!.sites, contains('tab0.test'));
    expect(next!.sites, isNot(contains('example.org')));
    expect(next!.selected, config.selected);
  });
  testWidgets('site editor saves a pasted address without retaining the query or losing active apps', (tester) async {
    WindowsAppRouting? next;
    await mount(tester, (value) => next = value);
    await tester.tap(find.text('Сайты'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://TEST.example/any?q=ignored');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(next!.sites, [...config.sites, 'test.example']);
    expect(next!.selected, config.selected);
  });
  testWidgets('pause keeps the list, cancel discards staged deletions', (tester) async {
    WindowsAppRouting? next;
    await mount(tester, (value) => next = value, width: 345);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Сайты'));
    await tap(find.byTooltip('Убрать example.org'));
    await tap(find.text('Отмена'));
    expect(next, isNull);
    await tap(find.text('Сайты'));
    await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -320));
    await tester.pumpAndSettle();
    await tap(find.text('Отключить, сохранив список'));
    expect(next!.sites, config.sites);
    expect(next!.bySite, isFalse);
    expect(next!.selected, config.selected);
    expect(tester.takeException(), isNull);
  });
}
