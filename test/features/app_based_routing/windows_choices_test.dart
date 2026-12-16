import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/localization/fallback_localizations.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/editor_close.dart';
import 'package:hiddify/features/windows_tools/panel.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';

class _ConnectedBrowser extends TabBridge {
  @override
  bool get connected => true;
  @override
  Iterable<BrowserPage> get pages => List.generate(13, (i) => BrowserPage('tab$i.test', {}, null));
}

class _ManyTabs extends TabBridge {
  int reads = 0;
  final data = List.generate(100, (i) => BrowserPage('tab$i.org', {}, null));
  @override
  Iterable<BrowserPage> get pages {
    reads++;
    return data;
  }

  void changed() => notifyListeners();
}

void main() {
  testWidgets('G04 proxy editing uses one confirmation path for apps, sites and modes', (t) async {
    final opened = <String>[];
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: SingleChildScrollView(
            child: RouteChoices(
              config: const WindowsAppRouting(),
              tun: false,
              programs: () => opened.add('app'),
              web: () => opened.add('site'),
              exceptions: () => opened.add('except'),
              reset: () => opened.add('reset'),
              switchMode: (_) => opened.add('mode'),
            ),
          ),
        ),
      ),
    );
    for (final label in ['Программы', 'Сайты', 'Всё, кроме…']) {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      expect(find.textContaining('Сохранение не изменит подключение'), findsOneWidget);
      await t.tap(find.text('Отмена'));
      await t.pumpAndSettle();
      expect(opened, isEmpty);
    }
    for (final label in ['Программы', 'Сайты', 'Всё, кроме…']) {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      await t.tap(find.text('Настроить'));
      await t.pumpAndSettle();
    }
    expect(opened, ['app', 'site', 'mode']);
  });

  testWidgets('G12 M02 active timer cancels locally without rebuilding the adjacent controls', (t) async {
    final now = DateTime.utc(2026);
    final c = ProviderContainer(overrides: [localTime.overrideWith((_) => Stream.value(now))]);
    addTearDown(c.dispose);
    int count = 0;
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          locale: const Locale('ru'),
          supportedLocales: const [Locale('ru'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          home: Scaffold(
            body: Column(
              children: [
                const PanelTimer(),
                Builder(
                  builder: (_) {
                    count++;
                    return const Text('Программы');
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('Отменить таймер'), findsNothing);
    c.read(until.notifier).state = now.add(const Duration(seconds: 95));
    await t.pumpAndSettle();
    expect(find.textContaining('1 мин 35 с'), findsOneWidget);
    await t.tap(find.text('Отменить таймер'));
    await t.pumpAndSettle();
    expect(c.read(until), isNull);
    expect(count, 1);
  });

  testWidgets('M04 M05 one icon index per snapshot and stable viewport with 356 hints', (t) async {
    final bridge = _ManyTabs();
    addTearDown(bridge.dispose);
    for (final page in bridge.data) {
      bridge.iconFor(page.host);
    }
    expect(bridge.reads, 1);
    bridge.changed();
    bridge.iconFor('tab0.org');
    bridge.iconFor('tab99.org');
    expect(bridge.reads, 2);
    final scan = WindowsScan(['example.org'], null, 1);
    addTearDown(scan.dispose);
    for (int i = 0; i < 256; i++) {
      scan.record('example.org', 'static$i.org', 'script');
    }
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: CustomScrollView(
            controller: scroll,
            slivers: [
              BrowserHints(sites: const {'example.org'}, add: (_) {}, bridge: bridge, scan: scan),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Все подсказки (356)'));
    await t.tap(find.text('Все подсказки (356)'));
    await t.pumpAndSettle();
    scroll.jumpTo(8200);
    await t.pumpAndSettle();
    final offset = scroll.offset;
    final visible = t.widgetList<ListTile>(find.byType(ListTile)).map((tile) => (tile.title! as Text).data).toList();
    expect(visible, isNotEmpty);
    bridge.changed();
    await t.pumpAndSettle();
    expect(scroll.offset, offset);
    expect(t.widgetList<ListTile>(find.byType(ListTile)).map((tile) => (tile.title! as Text).data).toList(), visible);
  });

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
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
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
                switchMode: (v) => result(v ? config : null),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('G03 compact mode selector has only two editors', (tester) async {
    WindowsAppRouting? changed;
    await mount(tester, (value) => changed = value, width: 320);
    expect(find.byType(ListTile), findsNWidgets(2));
    await tester.tap(find.text('Всё, кроме…'));
    expect(changed, config);
    expect(tester.takeException(), isNull);
  });
  testWidgets('long browser and saved lists share one viewport above the fixed actions', (tester) async {
    WindowsAppRouting? next;
    await mount(tester, (value) => next = value, width: 365, bridge: _ConnectedBrowser());
    await tester.tap(find.text('Сайты'));
    await tester.pumpAndSettle();
    final list = find.descendant(of: find.byType(SiteEditor), matching: find.byType(CustomScrollView));
    expect(list, findsOneWidget);
    final footer = tester.getRect(find.text('Сохранить'));
    expect(tester.getRect(list).bottom, lessThan(footer.top));
    await tester.ensureVisible(find.byIcon(Icons.add_rounded).first);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byIcon(Icons.add_rounded).first).right, lessThan(tester.getRect(list).right - 14));
    await tester.tap(find.byIcon(Icons.add_rounded).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Все подсказки (12)'));
    await tester.tap(find.text('Все подсказки (12)'));
    await tester.pumpAndSettle();
    await tester.drag(list, const Offset(0, 1600));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Сохранить')), footer);
    await tester.tap(find.text('Сохранённые сайты'));
    await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'test.example');
    expect(find.byTooltip('Убрать test.example'), findsNothing);
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(next!.sites, [...config.sites, 'test.example']);
    expect(next!.selected, config.selected);
  });
  testWidgets('B06 escape, barrier and cancel protect unsaved input', (tester) async {
    await mount(tester, (_) {}, width: 345);
    await tester.tap(find.text('Сайты'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'draft.org');
    await tester.pumpAndSettle();
    for (final method in ['esc', 'barrier', 'cancel', 'native']) {
      if (method == 'native') {
        final closing = EditorClose.intercept();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Продолжить правку'));
        await tester.pumpAndSettle();
        expect(await closing, isTrue);
        expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'draft.org');
        continue;
      } else if (method == 'esc') {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      } else if (method == 'barrier') {
        await tester.tapAt(const Offset(2, 2));
      } else {
        await tester.tap(find.text('Отмена'));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Продолжить правку'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'draft.org');
    }
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.byType(SiteEditor), findsNothing);
    expect(await EditorClose.intercept(), isFalse);
  });
  testWidgets('C08 undo restores position and clearing requires confirmation', (tester) async {
    WindowsAppRouting? next;
    await mount(tester, (value) => next = value);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Сайты'));
    await tap(find.text('Сохранённые сайты'));
    await tap(find.byTooltip('Убрать example.net'));
    await tap(find.text('Вернуть'));
    expect(tester.getTopLeft(find.text('example.net')).dy, lessThan(tester.getTopLeft(find.text('example.org')).dy));
    for (final site in config.sites) {
      await tap(find.byTooltip('Убрать $site'));
    }
    await tap(find.text('Очистить список'));
    expect(find.textContaining('сайтов — 3'), findsOneWidget);
    expect(next, isNull);
    await tap(find.text('Продолжить правку'));
    await tap(find.text('Очистить список'));
    await tap(find.text('Удалить все'));
    expect(next!.sites, isEmpty);
    expect(next!.selected, config.selected);
  });
  testWidgets('C10 repeating an address reveals its existing row without duplication', (t) async {
    WindowsAppRouting? next;
    await mount(t, (v) => next = v);
    await t.tap(find.text('Сайты'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'example.org');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Добавить'));
    await t.pumpAndSettle();
    expect(find.text('Уже в списке').hitTestable(), findsOneWidget);
    await t.tap(find.text('Сохранить'));
    await t.pumpAndSettle();
    expect(next!.sites, config.sites);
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
    await tap(find.text('Сохранённые сайты'));
    await tap(find.byTooltip('Убрать example.org'));
    await tap(find.text('Отмена'));
    await tap(find.text('Не сохранять'));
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
