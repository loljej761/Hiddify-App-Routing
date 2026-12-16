import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/localization/fallback_localizations.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/service_search.dart';
import 'package:hiddify/features/windows_tools/site_input.dart';
import 'package:hiddify/features/windows_tools/site_strings.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';
import 'package:hiddify/gen/translations.g.dart';

void main() {
  test('D09 public and private suffix boundaries and wildcard exceptions', () {
    expect(publicSuffix('co.uk'), isTrue);
    expect(publicSuffix('github.io'), isTrue);
    expect(publicSuffix('shop.github.io'), isFalse);
    expect(publicSuffix('a.ck'), isTrue);
    expect(publicSuffix('www.ck'), isFalse);
    expect(coveringDomain('other.github.io', {'one.github.io'}), isNull);
  });
  testWidgets('C10 keep multiple choices and query until save', (t) async {
    WindowsAppRouting? next;
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                next = await showDialog<WindowsAppRouting>(
                  context: context,
                  builder: (_) => SiteEditor(config: const WindowsAppRouting(), bridge: TabBridge()),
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
    await t.enterText(find.byType(TextField), 'git');
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'oo');
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'co');
    await t.pumpAndSettle();
    final tiles = find.byType(ListTile);
    final titles = [for (int i = 0; i < 2; i++) (t.widget<ListTile>(tiles.at(i)).title! as Text).data!];
    for (final title in titles) {
      await t.tap(find.text(title).first);
      await t.pumpAndSettle();
    }
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, 'co');
    expect(find.textContaining('В списке · 2 из'), findsOneWidget);
    await t.tap(find.text('Сохранить'));
    await t.pumpAndSettle();
    expect(next!.sites.length, 2);
  });
  testWidgets('D09 broad rule requires confirmation before save', (t) async {
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: SiteEditor(config: const WindowsAppRouting(), bridge: TabBridge()),
        ),
      ),
    );
    await t.enterText(find.byType(TextField), 'github.io');
    await t.pumpAndSettle();
    await t.tap(find.text('Сохранить'));
    await t.pumpAndSettle();
    expect(find.text('Правило для общего домена'), findsOneWidget);
    await t.tap(find.text('Продолжить правку'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    await t.tap(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Убрать github.io'), findsOneWidget);
  });

  test('D07 canonical Unicode and punycode, invalid ACE, confusables', () {
    expect(siteInput('https://пример.рф:443/путь xn--e1afmkfd.xn--p1ai'), ['xn--e1afmkfd.xn--p1ai']);
    expect(displayDomain('xn--e1afmkfd.xn--p1ai'), 'пример.рф');
    expect(mixedAlphabet('раypal.com'), isTrue);
    expect(mixedAlphabet('пример.com'), isFalse);
    expect(() => siteInput('xn--a.org'), throwsFormatException);
  }, skip: !Platform.isWindows);
  test('D08 safe line numbers and coverage across rows', () {
    final data = SiteBatch(
      'sub.example.org,abc.net\nhttps://user:password@demo.org?q=secret\nexample.org abc.net cdn.saved.com',
      {'saved.com'},
    );
    expect(data.errors, [2]);
    expect(data.fresh, ['abc.net', 'example.org']);
    expect(data.covered, 3);
    expect(batchSummary(data, TranslationsEn().siteEditor), isNot(contains('secret')));
  });
  testWidgets('D08 keep 19 valid entries only on confirmation', (t) async {
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: SiteEditor(config: const WindowsAppRouting(), bridge: TabBridge()),
        ),
      ),
    );
    final raw = List.generate(20, (i) => i == 6 ? 'https://user:password@demo.org?secret' : 'demo$i.org').join('\n');
    await t.enterText(find.byType(TextField), raw);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Добавить'));
    await t.pumpAndSettle();
    expect(find.textContaining('строки · 7'), findsOneWidget);
    await t.tap(find.text('Продолжить правку'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, raw);
    await t.tap(find.byTooltip('Добавить'));
    await t.pumpAndSettle();
    await t.tap(find.text('Добавить · 19'));
    await t.pumpAndSettle();
    expect(find.text('Сохранённые сайты'), findsOneWidget);
    expect(find.text('19'), findsOneWidget);
  });

  test('D06 delimiters inside links never create additional routes', () {
    expect(siteInput('https://Example.org.:443/a;b.org?q=x.com,y.org#z *.EXAMPLE.org;demo.net'), [
      'example.org',
      'demo.net',
    ]);
    for (final address in ['https://me:password@demo.org', 'https://foo.org,bar.org', 'demo.org:65536', 'demo.org:0']) {
      expect(() => siteInput(address), throwsFormatException);
    }
  });
  test('D05 suffix match respects label boundaries', () {
    expect(coveringDomain('a.b.demo.org', {'demo.org', 'b.demo.org'}), 'b.demo.org');
    expect(coveringDomain('notdemo.org', {'demo.org'}), isNull);
  });
  testWidgets('D05 opposing parent requires explicit confirmation', (t) async {
    final config = const WindowsAppRouting().exceptSites(['example.org']);
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: SiteEditor(config: config, initialDirect: false, bridge: TabBridge()),
        ),
      ),
    );
    await t.enterText(find.byType(TextField), 'news.example.org');
    await t.pumpAndSettle();
    expect(find.textContaining('Уже входит в example.org'), findsOneWidget);
    await t.tap(find.text('Сохранить'));
    await t.pumpAndSettle();
    expect(find.text('Направить через VPN'), findsOneWidget);
    await t.tap(find.text('Продолжить правку'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    await t.tap(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Убрать news.example.org'), findsOneWidget);
    expect(config.excluding, isTrue);
  });

  test('directory is valid, aliases are unique and typed domains win', () {
    expect(directoryEntries.length, serviceDirectory.length);
    for (final item in directoryEntries) {
      expect(DateTime.tryParse(item.reviewed), isNotNull);
      expect(Uri.parse(item.reference).scheme, 'https');
      expect(item.names.first, matches(RegExp('[A-Za-z]')));
      expect(item.names.any((s) => s.contains(RegExp('[а-я]'))), isTrue);
      expect(publicSuffix(item.host), isFalse);
    }
    final aliases = <String>{};
    for (final e in serviceDirectory.entries) {
      expect(WindowsAppRouting.domains(e.key), [e.key]);
      for (final alias in e.value) {
        expect(aliases.add(alias.toLowerCase()), isTrue);
      }
    }
    for (final name in ['ютуб', 'YouTube', 'Ю ТУБ']) {
      expect(searchServices(name, {}).first.host, 'youtube.com');
    }
    expect(searchServices('unknownservice', {}), isEmpty);
    expect(searchServices('github.com', {'gitHub.com.example.org'.toLowerCase()}).first.host, 'github.com');
    expect(searchServices('docs', {'docs.example.org'}).first.saved, isTrue);
    expect(searchServices('https://example.org/a?token=hidden', {}), isEmpty);
  });
  testWidgets('service lookup offline stages a visible domain only after tap', (t) async {
    t.view.physicalSize = const Size(620, 504);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: SiteEditor(config: const WindowsAppRouting(), bridge: TabBridge()),
        ),
      ),
    );
    await t.enterText(find.byType(TextField), 'Дискорд');
    await t.pumpAndSettle();
    expect(find.byTooltip('Убрать discord.com'), findsNothing);
    await t.tap(find.text('Справочник · discord.com'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    await t.tap(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Убрать discord.com'), findsOneWidget);
  });
}
