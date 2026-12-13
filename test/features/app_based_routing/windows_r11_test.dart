import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/maintenance.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/updates.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('work and browser routes keep independent programs and sites', () {
    const games = WindowsAppRouting(
      mode: WindowsAppRoutingMode.selected,
      selected: ['Game.exe'],
      targets: ['games.example'],
    );
    const work = WindowsAppRouting(
      mode: WindowsAppRoutingMode.selected,
      selected: ['Mail.exe'],
      targets: ['work.example'],
    );
    final loaded = loadRoute(encodeRoute(games), work);
    expect(loaded.targets, ['games.example']);
    expect(loaded.selected, ['Game.exe']);
    expect(loaded.pinned, containsAll(['Game.exe', 'Mail.exe']));
    expect(loadRoute(encodeRoute(work), loaded).sites, ['work.example']);
  });

  test('paste keeps only valid domains, including bare hosts and links', () {
    expect(siteInput('Example.org,*.example.net https://EXAMPLE.org/p?x=3#page example.net:443/path'), [
      'example.org',
      'example.net',
    ]);
    expect(siteInput('https://www.example.org/folder?name=alice'), ['www.example.org']);
    for (final invalid in [
      'https://name:password@example.org',
      'file:///etc/test',
      'not-a-domain',
      'example.org 127.0.0.1',
    ]) {
      expect(() => siteInput(invalid), throwsFormatException);
    }
  });
  test('traffic is classified from active chains, not saved apps', () {
    Map<String, dynamic> row(List<String> chains) => {
      'metadata': {'processPath': r'D:\Example\Demo.exe', 'host': 'test.example'},
      'chains': chains,
    };
    final routes = DesktopTraffic.routes([
      row(['node', 'select']),
      row(['node', 'lowest']),
      row(['direct §hide§']),
      row([]),
      row(['other']),
    ]);
    expect(routes, {
      'Demo.exe · VPN': 2,
      'Demo.exe · Напрямую': 1,
      'Demo.exe · Не определён': 1,
      'Demo.exe · Другой маршрут': 1,
    });
  });
  test('release selection skips other platforms, invalid data and drafts', () {
    Map<String, dynamic> release(String tag, String filename, {bool draft = false, String? hash}) => {
      'tag_name': tag,
      'draft': draft,
      'assets': [
        {'name': filename, 'size': 15, 'state': 'uploaded', 'digest': hash ?? 'sha256:${"f" * 64}'},
      ],
    };
    final all = [
      release('v5.9.15-r9', installerName),
      release('v5.9.15-r10', 'mac.dmg'),
      release('v5.9.15-r11', installerName),
      release('v5.9.15-r12', portableName),
      release('v5.9.15-r13', installerName, draft: true),
      release('v5.9.15-r14', installerName, hash: 'invalid'),
      release('v5.9.15-r15/other', installerName),
    ];
    expect(WinRelease.parse(all).map((e) => e.version), [11, 9]);
    expect(WinRelease.parse(all, portable: true).single.version, 12);
  });
  test('backup only contains allowlisted routing settings', () {
    final values = {
      'windows-podkop': true,
      'windows-app-routing': '{}',
      'windows-shortcuts': 'AK',
      'profile': 'secret',
      'lan-password': 'secret',
      'trusted-wifi': 'home',
    };
    expect(routingBackup((k) => values[k]), {
      'windows-podkop': true,
      'windows-app-routing': '{}',
      'windows-shortcuts': 'AK',
    });
  });
  testWidgets('shortcuts, backup and restore operate locally', (tester) async {
    SharedPreferences.setMockInitialValues({'windows-shortcuts': 'QP'});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWith((ref) => prefs)]);
    addTearDown(c.dispose);
    await c.read(sharedPreferencesProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: Column(children: [ShortcutTile(), UpdateSection()])),
          ),
        ),
      ),
    );
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('Обновления и восстановление');
    await tap('Сохранить настройки панели');
    await tap('Горячие клавиши в окне Hiddify');
    await tap('Сбросить');
    await tap('Сохранить');
    expect(c.read(keyPair), 'KM');
    await tap('Восстановить настройки панели');
    await tap('Вернуть');
    expect(c.read(keyPair), 'QP');
  });
}
