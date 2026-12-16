import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/localization/fallback_localizations.dart';
import 'package:hiddify/core/localization/translations.dart' show translationsProvider;
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/quick_site.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/site_groups.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';
import 'package:hiddify/gen/translations.g.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';

String? Function(int) _reader(SendPort out) => (handle) {
  out.send(handle);
  return 'example.org';
};

void main() {
  test('hotkey sends only the window handle to the reader even when controller owns a receive port', () async {
    final port = ReceivePort();
    addTearDown(port.close);
    final reader = _reader(port.sendPort);
    final container = ProviderContainer(
      overrides: [translationsProvider.overrideWith((ref) => AppLocale.en.buildSync())],
    );
    addTearDown(container.dispose);
    final controller = container.read(
      Provider((ref) {
        ref.onDispose(port.close);
        return QuickSites(ref, reader: reader);
      }),
    );
    final read = port.first.timeout(const Duration(seconds: 3));
    final pending = controller.offer(12345);
    // Simulate disposal while the browser is being read. No native dialog in tests.
    controller.closed = true;
    await pending;
    expect(await read, 12345);
    expect(controller.busy, isFalse);
  });

  test('N02 changing prompt language preserves site routing', () async {
    final ru = await AppLocale.ru.build();
    final en = await AppLocale.en.build();
    const base = WindowsAppRouting();
    final first = quickPlan(base, 'youtube.com', ru);
    final second = quickPlan(base, 'youtube.com', en);
    expect(first.message, 'Добавить YouTube в VPN?');
    expect(first.body, contains('youtube.com'));
    expect(first.body, isNot(contains('googlevideo.com')));
    expect(first.domains, contains('googlevideo.com'));
    expect(first.domains, hasLength(5));
    expect(quickPlan(first.next!, 'youtube.com', ru).removing, isTrue);
    expect(second.message, contains('Use VPN for'));
    expect(first.next!.encode(), second.next!.encode());
    expect(quickPlan(first.next!, 'youtube.com', ru).message, contains('Убрать правило'));
    expect(quickPlan(second.next!, 'youtube.com', en).message, contains('Remove the rule'));
    expect(ru.windowsSites.current, 'Текущий сайт');
    expect(en.windowsSites.current, 'Current site');
    expect(ru.windowsSites.consent, contains('приватные'));
    expect(en.windowsSites.consent, contains('private'));
  });

  test('batch dependencies are owned by the root and respect exclusions', () {
    final route = const WindowsAppRouting().editDomains(
      vpn: ['shop.example.org', 'manual.org'],
      direct: ['direct.net'],
      excludingSites: false,
      linked: {
        'shop.example.org': ['images.net', 'direct.net', 'manual.org'],
      },
    );
    final restored = WindowsAppRouting.decode(route.encode());
    expect(restored.sites, ['shop.example.org', 'manual.org']);
    expect(restored.vpnDomains, ['shop.example.org', 'manual.org', 'images.net']);
    expect(restored.pin('demo.exe').linkedSites, route.linkedSites);
    final removed = restored.editDomains(vpn: ['manual.org'], direct: restored.directSites, excludingSites: false);
    expect(removed.linkedSites, isEmpty);
    expect(removed.vpnDomains, ['manual.org']);
    expect(WindowsAppRouting.tryDecode('{"mode":"standard","linkedSites":{"bad.org":["hidden.org"]}}'), isNull);
  });
  test('smart mode supports a public site outside the directory', () {
    final detector = StallDetector();
    final rows = [
      {
        'metadata': {'processPath': 'firefox.exe', 'host': 'www.example.org'},
        'id': 'request',
        'chains': ['direct'],
        'upload': 60,
        'download': 0,
      },
    ];
    expect(detector.sample(rows), isNull);
    expect(detector.sample(rows), 'www.example.org');
    expect(detector.sample(rows, skip: {'www.example.org'}), isNull);
  });
  test('only one public browser host, no page details', () {
    for (final input in [
      'localhost',
      '127.0.0.1',
      'a.local',
      'co.uk',
      'github.io',
      'a.com b.com',
      'a.com,evil.org',
      'file:///c:/',
      'me@example.org',
      'example.org/p?secret=1',
      '*.example.org',
    ]) {
      expect(quickHost(input), isNull, reason: input);
    }
    expect(quickHost('Example.ORG:443'), 'example.org');
    expect(serviceRoot('notyoutube.com'), 'notyoutube.com');
    expect(serviceRoot('youtube.com.evil.org'), 'youtube.com.evil.org');
  });
  test('one service survives restart, presets, paused lists and removal', () {
    const base = WindowsAppRouting(
      mode: WindowsAppRoutingMode.selected,
      selected: ['Game.exe'],
      pinned: ['other.exe'],
      savedDirectApps: ['mail.exe'],
      directSites: ['media.ytimg.com'],
    );
    final plan = quickPlan(base, 'www.youtube.com');
    final next = WindowsAppRouting.decode(plan.next!.encode());
    expect(next.sites, ['youtube.com']);
    expect(next.vpnDomains, contains('googlevideo.com'));
    expect(next.vpnDomains, isNot(contains('ytimg.com')));
    expect(next.effectiveRules([]).first.domainSuffixes, next.vpnDomains);
    expect(next.selected, base.selected);
    expect(next.directApps, base.directApps);
    expect(next.pinned, base.pinned);
    expect(next.pauseSites().vpnDomains, isEmpty);
    expect(base.applyPreset(next.encodePreset()).vpnDomains, next.vpnDomains);
    final removed = quickPlan(next, 'www.youtube.com').next!;
    expect(removed.sites, isEmpty);
    expect(removed.groupedSites, isEmpty);
    expect(removed.selected, base.selected);
  });
  test('manual hosts remain explicit and exceptions never switch modes', () {
    const manual = WindowsAppRouting(mode: WindowsAppRoutingMode.sites, targets: ['discord.com', 'unrelated.org']);
    expect(manual.vpnDomains, manual.sites);
    expect(quickPlan(manual.exceptSites(['discord.com']), 'discord.com').next, isNull);
    expect(quickPlan(manual, 'discord.com').next!.vpnDomains, contains('discordapp.net'));
    expect(quickPlan(manual.pauseSites(), 'another.org').next, isNull);
    expect(quickPlan(manual, 'another.org').next!.sites, containsAll(manual.sites));
  });
  test('smart prompt needs two observations of same unanswered direct browser request', () {
    final detector = StallDetector();
    Map<String, dynamic> row({String chain = 'direct', String app = 'chrome.exe', int bytes = 0, String id = 'one'}) =>
        {
          'id': id,
          'upload': 40,
          'download': bytes,
          'chains': [chain],
          'metadata': {'processPath': app, 'host': 'www.youtube.com'},
        };
    for (final value in [row(chain: 'block'), row(chain: 'proxy'), row(app: 'game.exe'), row(bytes: 100)]) {
      expect(detector.sample([value]), isNull);
      expect(detector.sample([value]), isNull);
    }
    expect(detector.sample([row()]), isNull);
    expect(detector.sample([row(id: 'two')]), isNull);
    expect(detector.sample([row(id: 'two')]), 'youtube.com');
    expect(detector.sample([row(id: 'two'), row(bytes: 42)]), isNull);
  });
  testWidgets('browser results collapse to one service and save as a group', (t) async {
    WindowsAppRouting? result;
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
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
                    discoveryReader: () async => [
                      for (final name in ['www.youtube.com', 'i.ytimg.com', 'r.googlevideo.com'])
                        {
                          'metadata': {'processPath': 'msedge.exe', 'host': name},
                        },
                    ],
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    for (final label in ['open', 'Найти сайты браузера', 'YouTube', 'Сохранить']) {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }
    expect(result!.sites, ['youtube.com']);
    expect(result!.vpnDomains, contains('ytimg.com'));
  });
}
