import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/localization/fallback_localizations.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/browser_sites.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';

void main() {
  testWidgets('N02 browser errors follow locale without a second search', (tester) async {
    var calls = 0;
    Widget app(String lang) => MaterialApp(
      locale: Locale(lang),
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: appLocalizationsDelegates,
      home: Scaffold(
        body: BrowserSites(
          port: null,
          known: const {},
          pick: (_) {},
          reader: () {
            calls++;
            return Future.error(const FormatException());
          },
        ),
      ),
    );
    await tester.pumpWidget(app('ru'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Найти сайты браузера'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Не удалось разобрать'), findsOneWidget);
    await tester.pumpWidget(app('en'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not read connections'), findsOneWidget);
    expect(find.textContaining('Не удалось разобрать'), findsNothing);
    expect(find.byTooltip('Hide results'), findsOneWidget);
    expect(calls, 1);
  });

  for (final connected in [true, false]) {
    testWidgets('Unavailable browser search explains the next step, running=$connected', (t) async {
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          supportedLocales: const [Locale('ru'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          home: Scaffold(
            body: SiteEditor(
              config: const WindowsAppRouting(),
              discover: true,
              discoveryRunning: connected,
              bridge: TabBridge(),
            ),
          ),
        ),
      );
      expect(find.textContaining(connected ? 'Введите название сервиса' : 'подключите VPN'), findsOneWidget);
      expect(find.textContaining('API'), findsNothing);
      expect(find.text('Найти сайты браузера'), findsNothing);
      await t.enterText(find.byType(TextField), 'ютуб');
      await t.pumpAndSettle();
      expect(find.text('Справочник · youtube.com'), findsOneWidget);
    });
  }
  Map<String, dynamic> row(String name, [String app = 'chrome.exe']) => {
    'metadata': {'processPath': 'C:/Apps/$app', 'host': name},
  };
  test('Filter private IP, invalid, analytics, unrelated processes and existing domains', () {
    final hits = browserSites(
      [
        row('example.org.'),
        row('EXAMPLE.ORG', 'ZEN.EXE'),
        row('a.google-analytics.com'),
        row('game.org', 'game.exe'),
        row('192.168.0.1'),
        row('intranet.local'),
        row('a.saved.org'),
        row('co.uk'),
        row('example.org/private'),
        null,
      ],
      {'saved.org'},
    );
    expect(hits.keys, ['example.org']);
    expect(hits.values.single, {'chrome.exe', 'zen.exe'});
  });
  for (final size in [const Size(620, 504), const Size(360, 440), const Size(1280, 800)]) {
    for (final scale in [1.0, 1.3, 1.5]) {
      testWidgets('Empty editor browser discovery $size $scale', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        WindowsAppRouting? result;
        var reads = 0;
        await t.pumpWidget(
          MaterialApp(
            locale: const Locale('ru'),
            supportedLocales: const [Locale('ru'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showDialog<WindowsAppRouting>(
                      context: context,
                      builder: (_) => SiteEditor(
                        config: const WindowsAppRouting(),
                        bridge: TabBridge(),
                        discover: true,
                        discoveryReader: () async {
                          reads++;
                          return [row('example.org'), row('second.example.org')];
                        },
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        Future<void> tap(String label) async {
          final target = find.text(label).first;
          await t.ensureVisible(target);
          await t.pumpAndSettle();
          await t.tap(target);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
        }

        await tap('open');
        expect(reads, 0);
        await tap('Найти сайты браузера');
        expect(reads, 1);
        expect(result, isNull);
        await tap('example.org');
        expect(result, isNull);
        await tap('Сохранить');
        expect(result!.sites, ['example.org']);
      });
    }
  }
}
