import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/localization/fallback_localizations.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

void main() {
  testWidgets('M01 unrelated progress leaves disabled scan buttons intact', (tester) async {
    final scan = WindowsScan(['one.org', 'two.org', 'three.org'], null, 1);
    addTearDown(scan.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SiteScanButton(scan: scan, site: 'one.org'),
        ),
      ),
    );
    IconButton button() => tester.widget<IconButton>(find.byType(IconButton));
    expect(button().onPressed, isNotNull);
    scan
      ..scanning = true
      ..current = 'two.org'
      ..notifyListeners();
    await tester.pump();
    final disabled = button();
    expect(disabled.onPressed, isNull);
    scan
      ..current = 'three.org'
      ..notifyListeners();
    await tester.pump();
    expect(identical(button(), disabled), isTrue);
    scan
      ..current = 'one.org'
      ..notifyListeners();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(scan.cancelled, isTrue);
    expect(button().onPressed, isNotNull);
  });

  test('E04 E07 HTML suggests styles and imports only same-host HTTPS CSS on demand', () async {
    final (page, styles) = parsePage((
      '''
      <link rel="alternate stylesheet" href="/a.css#f">
      <link rel="stylesheet" href="https://cdn.org/a.css">
      <link rel="stylesheet" href="https://192.168.1.1/app.css">
      <link rel="stylesheet" href="https://u:pass@demo.org/b.css">
      <link rel="stylesheet" href="https://demo.org:444/a.css">
      <style>@import "/a.css";</style><script>fetch("/js")</script>
    ''',
      Uri.https('demo.org', '/'),
    ));
    expect(styles, [Uri.https('demo.org', '/a.css')]);
    expect(page.hosts, {'cdn.org': 'stylesheet'});
    final calls = <String>[];
    final result = await inspectStyles('demo.org', styles, (url, left) async {
      calls.add(url.toString());
      return url.path == '/a.css'
          ? '''
        @import url("b.css");
        @import "https://cdn.org/file";
        @import "https://printer.localdomain/p";
        @import "https://[::1]/";
        @import "https://10.1.2.3/";
        @import "https://127.0.0.1.nip.io/app";
        @import "http://demo.org/no";
        /* @import "comment.css"; */
      '''
          : '@import "a.css#other";a{background:url(//img.org/file)}';
    });
    expect(calls, ['https://demo.org/a.css', 'https://demo.org/b.css']);
    expect(result.hosts, {'cdn.org': 'CSS', 'img.org': 'CSS'});
    expect(result.issue, isNull);
    final plan = RedirectPlan('demo.org', automatic: false);
    expect(plan.follow('https://www.demo.org/')!.hosts.keys, ['www.demo.org']);
    expect(plan.current.host, 'demo.org');
  });
  test('E04 documents, depth and aggregate bytes are capped', () async {
    final urls = List.generate(9, (i) => Uri.https('demo.org', '/$i.css'));
    var calls = 0;
    final docs = await inspectStyles('demo.org', urls, (uri, left) async {
      calls++;
      return '';
    });
    expect(calls, 6);
    expect(docs.issue, contains('6 файлов'));
    calls = 0;
    final depth = await inspectStyles('demo.org', urls.take(1), (uri, left) async {
      calls++;
      return '@import "/$calls.css";';
    });
    expect(calls, 3);
    expect(depth.issue, contains('2 уровня'));
    calls = 0;
    final bytes = await inspectStyles('demo.org', urls, (uri, left) async {
      calls++;
      if (calls == 2) expect(left, 1);
      return calls == 1 ? ' ' * (512 * 1024 - 1) : 'ab';
    });
    expect(calls, 2);
    expect(bytes.issue, contains('512'));
  });
  testWidgets('E04 compact style action cancels without late hints or followups', (tester) async {
    final bridge = TabBridge();
    addTearDown(bridge.dispose);
    final pending = Completer<String>();
    var calls = 0;
    final scan = WindowsScan(
      ['demo.org'],
      null,
      8080,
      styleLoader: (url, left) {
        calls++;
        return pending.future;
      },
    );
    addTearDown(scan.dispose);
    scan.styles['demo.org'] = {Uri.https('demo.org', '/a.css')};
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: CustomScrollView(
              slivers: [
                BrowserHints(bridge: bridge, scan: scan, sites: const {'demo.org'}, add: (_) {}),
              ],
            ),
          ),
        ),
      ),
    );
    expect(calls, 0);
    await tester.tap(find.textContaining('Проверить стили'));
    await tester.pump();
    expect(calls, 1);
    await tester.tap(find.textContaining('Стоп'));
    pending.complete('@import "/new.css";a{background:url(//img.org/a)}');
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(scan.sources, isEmpty);
    expect(scan.cancelled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('E04 multiple roots share a menu, removed drafts stay hidden', (tester) async {
    final bridge = TabBridge();
    addTearDown(bridge.dispose);
    final scan = WindowsScan(['a.org', 'b.org', 'c.org'], null, 8080);
    addTearDown(scan.dispose);
    for (final host in scan.sites) {
      scan.styles[host] = {Uri.https(host, '/a.css')};
    }
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: CustomScrollView(
              slivers: [
                BrowserHints(bridge: bridge, scan: scan, sites: const {'a.org', 'b.org'}, add: (_) {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Проверить стили · сайтов 2'));
    await tester.pumpAndSettle();
    expect(find.text('a.org (1)'), findsOneWidget);
    expect(find.text('b.org (1)'), findsOneWidget);
    expect(find.text('c.org (1)'), findsNothing);
    expect(scan.scanning, isFalse);
  });
  test('E05 E07 automatic checks never follow a second target and cross-site changes remain suggestions', () {
    RedirectPlan create({bool auto = false}) => RedirectPlan('demo.org', automatic: auto);
    for (final target in [
      'http://demo.org/',
      'https://127.0.0.1/',
      'https://[::1]/',
      'https://192.168.1.1',
      'https://u:pass@demo.org',
      'https://home.local/',
      'https://demo.org:8080/',
    ]) {
      expect(() => create().follow(target), throwsA(isA<ScanProblem>()));
    }
    final plan = create();
    expect(plan.follow('/login'), isNull);
    expect(
      () => plan.follow('/#loop'),
      throwsA(isA<ScanProblem>().having((v) => v.reason, 'reason', contains('Цикл'))),
    );
    final other = plan.follow('https://other.net/login?q=hidden')!;
    expect(other.hosts.keys, ['other.net']);
    expect(other.issue, isNot(contains('hidden')));
    expect(plan.current.host, 'demo.org');
    final auto = create(auto: true);
    expect(() => auto.follow('https://www.demo.org/'), throwsA(isA<ScanProblem>()));
    expect(auto.current.host, 'demo.org');
  });
  test('E08 unconfirmed rules prevent scanning even when a proxy exists', () {
    final scan = WindowsScan.forConnection(['example.org'], activeTun: true, proxy: true, port: 8080, confirmed: false);
    addTearDown(scan.dispose);
    scan.start();
    expect(scan.reason, contains('не подтверждены'));
    expect(scan.timer, isNull);
  });

  testWidgets('E10 cache survives program changes, expires, and manual retry bypasses it', (t) async {
    var now = DateTime.utc(2026);
    final calls = <String>[];
    final cache = ScanCache();
    WindowsScan create(List<String> roots) {
      final scan = WindowsScan(
        roots,
        null,
        1,
        cache: cache,
        clock: () => now,
        loader: (client, root) async {
          calls.add(root);
          return (hosts: {'cdn.$root.net': 'script'}, issue: null);
        },
      );
      addTearDown(scan.dispose);
      return scan;
    }

    const route = WindowsAppRouting(mode: WindowsAppRoutingMode.sites, targets: ['a.org', 'b.org']);
    expect(siteSetKey(route), siteSetKey(route.useApps(['A.exe'])));
    expect(siteSetKey(route), siteSetKey(route.scope(WindowsAppRoutingMode.sites, ['b.org', 'a.org'])));
    final first = create(route.sites)..start(automatic: true);
    await t.pump(const Duration(seconds: 2));
    expect(calls, ['a.org', 'b.org']);
    expect(first.done, 2);
    final second = create(['b.org', 'a.org', 'c.org'])..start(automatic: true);
    await t.pump(const Duration(seconds: 2));
    expect(calls, ['a.org', 'b.org', 'c.org']);
    expect(second.sources.length, 3);
    second.start();
    await t.pump(Duration.zero);
    expect(calls.length, 6);
    now = now.add(const Duration(minutes: 6));
    second.start(automatic: true);
    await t.pump(const Duration(seconds: 2));
    expect(calls.length, 9);
  });
  testWidgets('M06 stale load after cancellation cannot write cache or notify disposed scan', (t) async {
    final delayed = Completer<PageReport>();
    var clients = 0;
    final scan = WindowsScan(
      ['x.org', 'y.org'],
      null,
      1,
      loader: (_, _) => delayed.future,
      clientFactory: () {
        clients++;
        return HttpClient();
      },
    );
    scan.start();
    await t.pump(Duration.zero);
    expect(clients, 1);
    scan.cancel();
    scan.dispose();
    delayed.complete((hosts: {'cdn.org': 'script'}, issue: null));
    await t.pump();
    expect(scan.sources, isEmpty);
    expect(scan.cache.pages, isEmpty);
    expect(clients, 1);
    expect(t.takeException(), isNull);
  });

  test('E01 E02 M05 preserve observation evidence and stable order at capacity', () {
    final pages = List.generate(
      100,
      (i) => BrowserPage('p$i.example.org', {'cdn.org': i == 2, 'mc.yandex.ru': false}, null),
    );
    final hosts = List.generate(256, (i) => 'static$i.org');
    final rows = suggestTabs(pages, {'example.org'}, staticHosts: hosts);
    expect(rows.map((v) => v.host), ['cdn.org', 'mc.yandex.ru', ...hosts]);
    expect(rows.first.events.length, 100);
    expect(rows.first.events[1].seen, pages[1].seen);
    final details = rows.first.details('example.org (preconnect)');
    expect(details, contains('Ошибка запроса · p2.example.org'));
    expect(details, contains('Загружается страницей · p0.example.org'));
    expect(details, contains('Упомянут в коде'));
    expect(rows[1].details(null), contains('Возможная аналитика'));
    expect(suggestTabs(pages.skip(1), {'example.org'}).first.events.length, 99);
  });

  test('E06 E11 partial results expose login and limits without false success', () {
    final page = Uri.https('example.org');
    expect(inspectPage('<input type="password">', page).issue, contains('входа'));
    final html = List.generate(65, (i) => '<script src="//s$i.example.net/a"></script>').join();
    final inspected = inspectPage(html, page);
    expect(inspected.hosts.length, 64);
    expect(inspected.issue, contains('64'));
    expect(inspectPage(html.substring(0, html.lastIndexOf('<script')), page).issue, isNull);
    final scan = WindowsScan(['example.org'], null, 1);
    addTearDown(scan.dispose);
    for (int i = 0; i < 257; i++) {
      scan.record('example.org', 'd$i.org', 'script');
    }
    expect(scan.sources.length, 256);
    expect(scan.summary, contains('256'));
    expect(scan.summary, contains('частично'));
    expect(scanIssue(const ScanProblem('HTTP 429')), contains('429'));
  });

  test('single scan does not clear unrelated sources or scan an unsaved host', () {
    final scan = WindowsScan(['example.org', 'example.com'], null, 1);
    addTearDown(scan.dispose);
    scan.record('example.com', 'example.net', 'script');
    scan.start(only: 'example.edu');
    expect(scan.timer, isNull);
    scan.start(only: 'example.org');
    expect(scan.total, 1);
    expect(scan.sources, isNotEmpty);
    scan.cancel();
    expect(scan.scanning, isFalse);
    expect(scan.timer!.isActive, isFalse);
    scan.start();
    expect(scan.total, 2);
    expect(scan.sources, isEmpty);
    scan.cancel();
  });

  test('static resources retain sources but skip navigation and internal names', () {
    final data = resourceTypes(
      '''<picture><source srcset="//a.example.net/a 1x, https://b.example.net/b 2x"></picture><video poster="//poster.example.net/a"></video><b style="background:url(//img.example.net/a)"></b><link rel="manifest" href="//app.example.net/a"><a href="//skip.example.net">link</a>''',
      Uri.https('example.org'),
    );
    expect(data.keys.toSet(), {
      'a.example.net',
      'b.example.net',
      'poster.example.net',
      'img.example.net',
      'app.example.net',
    });
    final scan = WindowsScan(['example.org', 'example.com'], null, 1);
    addTearDown(scan.dispose);
    scan.record('example.org', 'example.net', 'script');
    scan.record('example.com', 'example.net', 'CSS');
    expect(scan.hints(scan.sites.toSet())['example.net'], contains('example.org'));
    expect(scan.hints({'example.com'})['example.net'], 'example.com (CSS)');
    expect(scan.hints({'example.com', 'example.net'}), isEmpty);
  });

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
  test('blocked scans do not schedule requests', () {
    for (final scan in [
      WindowsScan.forConnection(vpn.sites, activeTun: false, proxy: true, port: 8080),
      WindowsScan.forConnection(vpn.sites, activeTun: true, proxy: false, port: 8080),
      WindowsScan.forConnection([], activeTun: true, proxy: true, port: 8080),
    ]) {
      scan.start();
      expect(scan.timer, isNull);
      expect(scan.scanning, isFalse);
      scan.dispose();
    }
  });
  test('merged suggestions prioritize browser failures and skip saved subdomains', () {
    final rows = suggestTabs([
      BrowserPage('example.org', {'cdn.example.org': true, 'example.net': true}, null),
      BrowserPage('example.org', {'example.net': false, 'example.com': false}, null),
    ], vpn.sites.toSet());
    expect(rows.map((e) => e.host), ['example.net', 'example.com']);
    expect(rows.first.failed, isTrue);
  });
  test('Podkop keeps selective and exclusion directions distinct', () {
    final rules = vpn.useApps(['Demo.exe']).effectiveRules([], podkop: true);
    expect(rules.first.domainSuffixes, vpn.sites);
    expect(rules.first.outbound, Outbound.proxy);
    expect(rules.last.outbound, Outbound.direct);
    expect(rules.any((e) => e.ipCidrs.contains('198.18.0.0/15')), isTrue);
    final excluded = vpn.exceptSites(['example.com']).effectiveRules([], podkop: true);
    expect(excluded.single.outbound, Outbound.direct);
    expect(excluded.single.domainSuffixes, ['example.com']);
  });
  for (final brightness in Brightness.values) {
    testWidgets('long list keeps cancel accessible $brightness', (t) async {
      t.view.physicalSize = const Size(620, 504);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final many = vpn.scope(WindowsAppRoutingMode.sites, List.generate(80, (n) => 'web$n.example.org'));
      final scan = WindowsScan(many.sites, 'Подключите VPN', 1);
      addTearDown(scan.dispose);
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          supportedLocales: const [Locale('ru'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          theme: ThemeData(brightness: brightness),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(620, 504), textScaler: TextScaler.linear(1.3)),
            child: Scaffold(
              body: SiteEditor(config: many, scan: scan, bridge: TabBridge()),
            ),
          ),
        ),
      );
      await t.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await t.pumpAndSettle();
      expect(find.text('Отмена').hitTestable(), findsOneWidget);
      expect(find.text('Сохранить').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('C09 last site can be removed at 620x435 and 130% text', (t) async {
    t.view.physicalSize = const Size(620, 435);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final many = vpn.scope(WindowsAppRoutingMode.sites, List.generate(30, (i) => 'web$i.example.org'));
    final scan = WindowsScan(many.sites, 'Подключите VPN', 1);
    addTearDown(scan.dispose);
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: MediaQuery(
          data: const MediaQueryData(size: Size(620, 435), textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: SiteEditor(config: many, scan: scan, bridge: TabBridge()),
          ),
        ),
      ),
    );
    await t.ensureVisible(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    await t.tap(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    final last = find.byTooltip('Убрать web0.example.org');
    await t.scrollUntilVisible(
      last,
      230,
      scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
    );
    await t.pumpAndSettle();
    await t.tap(last);
    await t.pumpAndSettle();
    expect(last, findsNothing);
    expect(find.text('Сохранить').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('C05 single check keeps the selected row visible and stops before network', (t) async {
    final route = vpn.scope(WindowsAppRoutingMode.sites, ['one.org', 'two.org']);
    final scan = WindowsScan(route.sites, null, 1);
    addTearDown(scan.dispose);
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: SiteEditor(config: route, scan: scan, bridge: TabBridge()),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    await t.tap(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Найти связанные домены').first);
    expect(scan.total, 1);
    expect(scan.current, 'two.org');
    scan.cancel();
    await t.pumpAndSettle();
    expect(scan.client, isNull);
    expect(scan.scanning, isFalse);
    await t.tap(find.byTooltip('Ещё'));
    await t.pumpAndSettle();
    expect(find.text('Проверить все сохранённые'), findsOneWidget);
  });
  testWidgets('empty editor cannot apply and pause cannot discard a changed draft', (t) async {
    final scan = WindowsScan(vpn.sites, null, 1);
    addTearDown(scan.dispose);
    Future<void> show(WindowsAppRouting config) async {
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          supportedLocales: const [Locale('ru'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          home: Scaffold(
            body: SiteEditor(key: UniqueKey(), config: config, scan: scan, toggle: (_) {}, bridge: TabBridge()),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    await show(const WindowsAppRouting());
    expect(find.text('Проверить все сайты'), findsNothing);
    expect(find.text('Подключить браузер'), findsNothing);
    expect(find.byTooltip('Ещё'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await show(vpn);
    expect(find.text('Отключить, сохранив список'), findsOneWidget);
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(find.text('Отключить, сохранив список'), findsNothing);
    await show(vpn);
    expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
  });
  testWidgets('compact editor offers offline suggestions and site exclusions', (t) async {
    t.view.physicalSize = const Size(620, 504);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final scan = WindowsScan(vpn.sites, null, 1)..record('example.org', 'example.net', 'script');
    addTearDown(scan.dispose);
    WindowsAppRouting? result;
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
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
    await t.ensureVisible(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    await t.tap(find.text('Сохранённые сайты'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Убрать example.org').hitTestable(), findsOneWidget);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -260));
    await t.pumpAndSettle();
    expect(find.text('example.net'), findsOneWidget);
    await t.tap(find.byTooltip('Изменить общий режим'));
    await t.pumpAndSettle();
    await t.tap(find.text('Сменить режим'));
    await t.pumpAndSettle();
    expect(find.textContaining('Остальной трафик через VPN'), findsOneWidget);
    expect(find.textContaining('станет неактивным'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'example.com');
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
    await t.tap(find.text('Сохранить'));
    await t.pumpAndSettle();
    expect(result?.directSites, ['example.com']);
    expect(result?.sites, vpn.sites);
  });
}
