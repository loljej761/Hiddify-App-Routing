import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/localization/fallback_localizations.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/hidden_sites.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('hidden suggestions persist across provider restarts and respect labels', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Future<ProviderContainer> session() async {
      final c = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWith((ref) => prefs)]);
      await c.read(sharedPreferencesProvider.future);
      addTearDown(c.dispose);
      return c;
    }

    final first = await session();
    await first.read(hiddenSites.notifier).update(['youtube.com', 'demo.org']);
    final update = first.read(changeHiddenSite);
    await Future.wait([update('a.org', true), update('b.org', true), update('a.org', false)]);
    final next = await session();
    expect(next.read(hiddenSites), ['b.org', 'demo.org', 'youtube.com']);
    final list = next.read(hiddenSites);
    expect(hiddenSuggestion('music.youtube.com', list), isTrue);
    expect(hiddenSuggestion('i.ytimg.com', list), isTrue);
    expect(hiddenSuggestion('notdemo.org', list), isFalse);
    expect(hiddenSuggestion('img.demo.org', list), isTrue);
  });

  testWidgets('hidden list fits a short window and the service can be restored', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(368, 440);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final scan = WindowsScan([], 'offline', 1);
    addTearDown(scan.dispose);
    var hidden = <String>['youtube.com'];
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: SiteEditor(
            config: const WindowsAppRouting(),
            bridge: TabBridge(),
            scan: scan,
            hidden: hidden,
            saveHidden: (host, hide) async {
              return hidden = hide ? [...hidden, host] : hidden.where((h) => h != host).toList();
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'ютуб');
    await t.pumpAndSettle();
    await t.drag(find.byType(CustomScrollView).first, const Offset(0, -300));
    await t.pumpAndSettle();
    expect(find.text('Справочник · youtube.com'), findsNothing);
    await t.ensureVisible(find.byTooltip('Скрытые сайты'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Скрытые сайты'));
    await t.pumpAndSettle();
    final restore = find.byTooltip('Вернуть youtube.com');
    await t.ensureVisible(restore);
    await t.pumpAndSettle();
    await t.tap(restore);
    await t.pumpAndSettle();
    expect(hidden, isEmpty);
    await t.drag(find.byType(CustomScrollView).first, const Offset(0, -300));
    await t.pumpAndSettle();
    expect(find.text('Справочник · youtube.com'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('failed write leaves the browser suggestion visible', (t) async {
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: SiteEditor(
            config: const WindowsAppRouting(),
            bridge: TabBridge(),
            discover: true,
            saveHidden: (_, _) => Future<List<String>?>.value(),
            discoveryReader: () async => [
              {
                'metadata': {'host': 'demo.org', 'processPath': 'chrome.exe'},
              },
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Найти сайты браузера'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Скрыть demo.org'));
    await t.pumpAndSettle();
    expect(find.textContaining('Не удалось сохранить список'), findsOneWidget);
    expect(find.text('demo.org'), findsOneWidget);
    expect(find.byTooltip('Скрытые сайты'), findsNothing);
  });
  testWidgets('collapsed on reopen, hide and restore without touching saved routes', (t) async {
    var hidden = <String>[];
    const config = WindowsAppRouting(mode: WindowsAppRoutingMode.sites, targets: ['saved.org']);
    Future<void> open() async {
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          supportedLocales: const [Locale('ru'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          home: Scaffold(
            body: SiteEditor(
              key: UniqueKey(),
              config: config,
              bridge: TabBridge(),
              hidden: hidden,
              saveHidden: (host, hide) async {
                return hidden = hide ? [...hidden, host] : hidden.where((h) => h != host).toList();
              },
              discover: true,
              discoveryReader: () async => [
                {
                  'metadata': {'processPath': 'chrome.exe', 'host': 'demo.org'},
                },
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await open();
    expect(find.byTooltip('Убрать saved.org'), findsNothing);
    await tap(find.text('Сохранённые сайты'));
    expect(find.byTooltip('Убрать saved.org'), findsOneWidget);
    await tap(find.text('Найти сайты браузера'));
    await tap(find.byTooltip('Скрыть demo.org'));
    expect(hidden, ['demo.org']);
    expect(find.text('demo.org'), findsNothing);
    await open();
    expect(find.byTooltip('Убрать saved.org'), findsNothing);
    await tap(find.text('Найти сайты браузера'));
    expect(find.text('demo.org'), findsNothing);
    await tap(find.byTooltip('Скрытые сайты'));
    await tap(find.byTooltip('Вернуть demo.org'));
    expect(hidden, isEmpty);
    expect(find.text('demo.org'), findsOneWidget);
    expect(config.sites, ['saved.org']);
  });
}
