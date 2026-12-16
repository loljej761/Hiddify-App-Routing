import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/site_observation.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';

// Local fixtures only. Reserved example domains are never resolved.
const pages = {
  'a.example.org': '''
   <link rel="stylesheet" href="/main.css">
   <script src="https://cdn.example.org/shared.js"></script>
   <script>fetch('https://js.example.org/dynamic')</script>
   <img src="https://ads.example.org/ad">
   <a href="https://out.example.org">skip</a>
   <link rel="stylesheet" href="https://foreign.example.org/style.css">
 ''',
  'b.example.org': '<script src="https://cdn.example.org/shared.js"></script>',
  'auth.example.org': '<form><input type="password"></form>',
};
const styles = {
  '/main.css': '@import "theme.css";body{background:url(//images.example.org/pic)}',
  '/theme.css': '@import "main.css";@import "missing.css";',
};
Map<String, Object> sample(String host, String route) => {
  'metadata': {'host': host, 'processPath': 'C:/Browser/chrome.exe'},
  'chains': [route],
};

void main() {
  test('N05 synthetic HTML, redirect, auth, CSS error, shared CDN and ad noise', () async {
    final root = Uri.https('a.example.org', '/');
    final (page, links) = parsePage((pages[root.host]!, root));
    final auth = inspectPage(pages['auth.example.org']!, Uri.https('auth.example.org'));
    expect(auth.issue, contains('входа'));
    final redirect = RedirectPlan(root.host, automatic: false);
    expect(redirect.follow('https://auth.example.org/account')!.hosts.keys, ['auth.example.org']);
    expect(redirect.current, root);
    final requests = <Uri>[];
    final report = await inspectStyles(root.host, links, (uri, remaining) async {
      requests.add(uri);
      final text = styles[uri.path];
      if (text == null) throw const ScanProblem('HTTP 404');
      return text;
    });
    expect(requests.map((v) => v.path), ['/main.css', '/theme.css', '/missing.css']);
    expect(requests.every((v) => v.host == root.host), isTrue);
    expect(report.issue, 'HTTP 404');
    final hints = {...page.hosts.keys, ...report.hosts.keys};
    const requiredHosts = {'cdn.example.org', 'images.example.org', 'foreign.example.org', 'js.example.org'};
    expect(hints.intersection(requiredHosts).length, 3);
    expect(hints.difference(requiredHosts), {'ads.example.org'});
    expect(requiredHosts.difference(hints), {'js.example.org'});
    final dynamicEvidence = SiteEvidence();
    dynamicEvidence.sample(
      [sample('js.example.org', 'direct'), sample('ads.example.org', 'block')],
      'chrome.exe',
      {},
      baseline: false,
    );
    expect(dynamicEvidence.routes['js.example.org'], 'Напрямую');
    expect(dynamicEvidence.routes['ads.example.org'], 'Блокировка');
  });
  test('F09 rollback never removes existing, shared, manually added or changed rules', () {
    final original = const WindowsAppRouting().useApps(['Game.exe']).scope(WindowsAppRoutingMode.sites, [
      'a.example.org',
      'b.example.org',
      'old.example.org',
    ]);
    final saved = original.scope(WindowsAppRoutingMode.sites, [
      ...original.sites,
      'cdn.example.org',
      'js.example.org',
      'manual.example.org',
    ]);
    final action = SiteReview('a.example.org', 'chrome.exe', {
      'cdn.example.org': 'Напрямую',
      'old.example.org': 'VPN',
      'js.example.org': 'Напрямую',
    });
    action.protect(resources(pages['b.example.org']!, Uri.https('b.example.org')));
    final review = action.saved(original, saved)!;
    final changed = saved.pin('Mail.exe');
    expect(review.undo(saved, changed, saved.sites.toSet()), isNull);
    final back = review.undo(saved, saved, saved.sites.toSet())!;
    expect(back.sites, [...original.sites, 'cdn.example.org', 'manual.example.org']);
    expect(back.selected, original.selected);
    expect(back.mode, original.mode);
    action.forget('js.example.org');
    final reentered = action.saved(original, saved)!;
    expect(reentered.before.keys, isNot(contains('js.example.org')));
    expect(reentered.undo(saved, saved, saved.sites.toSet()), isNull);
    action.forget('a.example.org');
    expect(action.saved(original, saved), isNull);
  });
  for (final api in [true, false]) {
    testWidgets('F09 N05 explicit outcome and limited rollback with API=$api', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var calls = 0;
      Set<String>? removed;
      final review = SiteReview('a.example.org', 'chrome.exe', {
        'js.example.org': 'Напрямую',
        'cdn.example.org': 'Напрямую',
      })..protect(['cdn.example.org']);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  removed = await showDialog<Set<String>>(
                    context: context,
                    builder: (_) => SiteObservation(
                      sites: [review.site],
                      known: const {},
                      review: review,
                      related: (_, _) => false,
                      port: api ? 1234 : null,
                      reader: () async => ++calls == 1
                          ? []
                          : [sample('js.example.org', 'proxy'), sample('irrelevant.example.org', 'proxy')],
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(calls, 0);
      if (api) {
        await tester.tap(find.text('Начать проверку'));
        await tester.pump();
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.pumpAndSettle();
        expect(find.text('Напрямую → VPN'), findsOneWidget);
        expect(find.textContaining('irrelevant'), findsNothing);
      } else {
        expect(find.textContaining('Откройте его в браузере'), findsOneWidget);
      }
      expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile).first).onChanged, isNull);
      await tester.tap(find.text('Нет'));
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile).last).onChanged, isNull);
      await tester.ensureVisible(find.text('js.example.org'));
      await tester.tap(find.text('js.example.org'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Убрать выбранные · 1'));
      await tester.pumpAndSettle();
      expect(removed, {'js.example.org'});
      expect(tester.takeException(), isNull);
    });
  }
}
