import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/app_info/app_info_provider.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/model/app_info_entity.dart';
import 'package:hiddify/core/model/environment.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/about/widget/about_page.dart';
import 'package:hiddify/features/windows_tools/control.dart' show notice;
import 'package:hiddify/features/windows_tools/updates.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Info extends AppInfo {
  @override
  Future<AppInfoEntity> build() async => const AppInfoEntity(
    name: 'App',
    version: '5.9.15',
    buildNumber: '1',
    release: Release.general,
    operatingSystem: 'Windows',
    operatingSystemVersion: '11',
    environment: Environment.prod,
  );
}

class _TestZip extends WinRelease {
  _TestZip() : super(revision + 1, 'v5.9.15-r${revision + 1}', '', 2, portableName);
  final pending = Completer<File>();
  int calls = 0;
  @override
  Future<File> download(ReleaseTransfer job) async {
    calls++;
    job.progress(1);
    final file = await pending.future;
    job.ensureActive();
    return file;
  }
}

void main() {
  testWidgets('K05 K06 shared transfer continues through navigation and ZIP is not installed', (t) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final zip = _TestZip();
    final manager = c.read(transfers.notifier);
    final task = manager.start(zip);
    await manager.start(zip);
    expect(zip.calls, 1);
    Future<void> mount() => t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: UpdateSection(compact: true))),
        ),
      ),
    );
    await mount();
    await t.pumpAndSettle();
    expect(find.byTooltip('Отменить загрузку'), findsOneWidget);
    expect(t.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.5);
    await t.pumpWidget(const SizedBox());
    zip.pending.complete(File('demo.zip'));
    await task;
    await mount();
    await t.pumpAndSettle();
    expect(find.textContaining('Скачано v5.9.15-r${revision + 1} · текущая версия $currentTag'), findsOneWidget);
    expect(find.textContaining('не установлено'), findsOneWidget);
  });

  test('K03 uninstaller alone does not identify a routing installation', () {
    const dir = r'C:\Program Files\Hiddify App Routing';
    const command = r'"C:\Program Files\Hiddify App Routing\Uninstall.exe"';
    expect(ownInstallation(dir, uninstaller: true, location: dir, command: command), isTrue);
    expect(ownInstallation(dir, uninstaller: true, location: null, command: null), isFalse);
    expect(ownInstallation(dir, uninstaller: true, location: r'C:\Other', command: command), isFalse);
    expect(ownInstallation(dir, uninstaller: true, location: dir, command: r'C:\Other\Uninstall.exe'), isFalse);
    expect(ownInstallation(dir, uninstaller: false, location: dir, command: command), isFalse);
  });
  test('K04 shared operation survives listeners and reports stale releases after throttling', () async {
    var calls = 0;
    final pending = Completer<List<WinRelease>>();
    final c = ProviderContainer(
      overrides: [
        fetchWindowsReleases.overrideWithValue(() async {
          calls++;
          if (calls == 1) return pending.future;
          if (calls == 2) throw UpdateIssue.limit;
          return [const WinRelease(revision, currentTag, '', 1, portableName)];
        }),
      ],
    );
    addTearDown(c.dispose);
    final controller = c.read(releaseChecks.notifier);
    final futures = List.generate(3, (_) => controller.check());
    expect(calls, 1);
    pending.complete([const WinRelease(revision + 1, 'v5.9.15-r${revision + 1}', '', 1, portableName)]);
    expect(await Future.wait(futures), [true, true, true]);
    final stamp = c.read(releaseChecks).checked;
    expect(stamp, isNotNull);
    expect(c.read(notice), contains('r${revision + 1}'));
    expect(await controller.check(), isFalse);
    expect(c.read(releaseChecks).items.single.version, revision + 1);
    expect(c.read(releaseChecks).message, contains('устаревший'));
    expect(c.read(releaseChecks).checked, stamp);
    expect(await controller.check(), isTrue);
    expect(c.read(notice), isEmpty);
    expect(c.read(releaseChecks).error, isNull);
  });
  test('K04 retry timing uses valid headers only', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1000000);
    expect(nextReleaseCheck(now, reset: '1100'), now.add(const Duration(seconds: 100)));
    expect(nextReleaseCheck(now, retry: '20', reset: '1100'), now.add(const Duration(seconds: 20)));
    expect(nextReleaseCheck(now, reset: '900'), isNull);
    expect(nextReleaseCheck(now, reset: '9999999999999999999'), isNull);
  });

  for (final about in [true, false]) {
    testWidgets('single request from ${about ? "About" : "advanced settings"}', (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var calls = 0;
      final pending = Completer<List<WinRelease>>();
      final c = ProviderContainer(
        overrides: [
          appInfoProvider.overrideWith(_Info.new),
          translationsProvider.overrideWith((ref) => AppLocale.en.buildSync()),
          sharedPreferencesProvider.overrideWith((ref) => prefs),
          fetchWindowsReleases.overrideWithValue(() {
            calls++;
            return pending.future;
          }),
        ],
      );
      addTearDown(c.dispose);
      await c.read(appInfoProvider.future);
      await c.read(sharedPreferencesProvider.future);
      final router = GoRouter(
        initialLocation: about ? '/about' : '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: SingleChildScrollView(child: UpdateSection())),
          ),
          GoRoute(path: '/about', name: 'about', builder: (_, _) => const AboutPage()),
        ],
      );
      addTearDown(router.dispose);
      if (about) {
        await t.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => t.binding.setSurfaceSize(null));
      }
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp.router(
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(about ? 1.3 : 1)),
              child: child!,
            ),
          ),
        ),
      );
      if (!about) {
        await t.tap(find.text('Обновления и восстановление'));
        await t.pumpAndSettle();
        expect(find.text('Проверить обновления'), findsNothing);
        await t.tap(find.text('Обновления · О программе'));
        await t.pumpAndSettle();
      }
      expect(find.text('Помощь и сообщения об ошибках'), findsOneWidget);
      expect(find.text('Лицензии компонентов'), findsNothing);
      await t.scrollUntilVisible(find.text('Ещё'), 200);
      await t.tap(find.text('Ещё'));
      await t.pumpAndSettle();
      expect(find.text('Лицензии компонентов'), findsOneWidget);
      await t.tap(find.text('Ещё'));
      await t.pumpAndSettle();
      final button = find.text('Проверить обновления');
      await t.scrollUntilVisible(button, -200);
      await t.tap(button);
      await t.tap(button);
      await t.pump();
      expect(calls, 1);
      if (!about) await t.pumpWidget(const SizedBox());
      pending.complete([const WinRelease(revision, 'v5.9.15-r$revision', '', 1, portableName)]);
      await t.pumpAndSettle();
      if (about) expect(find.text('Более свежих сборок Windows нет.'), findsOneWidget);
      expect(t.takeException(), isNull);
    }, skip: !Platform.isWindows);
  }
  test('routing filters unusable assets and sorts revisions numerically', () {
    Map item(int n, {bool draft = false, String name = installerName, int size = 8, bool valid = true}) => {
      'tag_name': 'v5.9.15-r$n',
      'draft': draft,
      'prerelease': true,
      'assets': [
        {'name': name, 'state': 'uploaded', 'size': size, 'digest': valid ? 'sha256:${"f" * 64}' : null},
      ],
    };
    expect(
      WinRelease.parse([
        {...item(99), 'tag_name': 'v5.9.16-r99'},
        {...item(99), 'tag_name': 'v5.9.15-r99-macos'},
        {...item(99), 'tag_name': 'v5.9.15-r099'},
        item(9),
        item(14),
        item(13),
        item(15, draft: true),
        item(16, name: 'test.dmg'),
        item(17, size: 0),
        item(18, valid: false),
      ]).map((e) => e.version),
      [14, 13, 9],
    );
  });
  testWidgets('About checks Windows routing revisions including GitHub pre-releases', (t) async {
    const tag = 'v5.9.15-r${revision + 1}';
    final feed = [
      {
        'tag_name': tag,
        'draft': false,
        'prerelease': true,
        'assets': [
          {'name': portableName, 'state': 'uploaded', 'size': 1024, 'digest': 'sha256:${'a' * 64}'},
        ],
      },
    ];
    await t.pumpWidget(
      ProviderScope(
        overrides: [fetchWindowsReleases.overrideWithValue(() async => WinRelease.parse(feed, portable: true))],
        child: const MaterialApp(home: Scaffold(body: UpdateSection(compact: true))),
      ),
    );
    expect(find.text('Скачать обновление $tag'), findsNothing);
    await t.tap(find.text('Проверить обновления'));
    await t.pumpAndSettle();
    expect(find.text('Скачать обновление $tag'), findsOneWidget);
    expect(find.text('Сохранить настройки панели'), findsNothing);
  });
}
