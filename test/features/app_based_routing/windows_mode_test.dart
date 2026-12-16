import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/localization/fallback_localizations.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/proxy/model/proxy_entity.dart';
import 'package:hiddify/features/proxy/overview/proxies_overview_notifier.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/panel.dart';
import 'package:hiddify/features/windows_tools/server_mode.dart';
import 'package:hiddify/hiddifycore/generated/v2/hcore/hcore.pb.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

OutboundGroup group({bool isGroup = true, String tag = lowestGroupTag, int delay = 15}) => OutboundGroup(
  tag: 'select',
  selected: 'manual',
  selectable: true,
  items: [
    OutboundInfo(tag: 'manual', urlTestDelay: delay),
    OutboundInfo(tag: tag, isGroup: isGroup),
  ],
);

class _Overview extends ProxiesOverviewNotifier {
  @override
  Stream<OutboundGroup?> build() => Stream.value(group());
}

void main() {
  test('I06 tag variants are display hints, not commands', () {
    for (final label in ['LOWEST § 3', ' lowest§hide§ ', 'balance', 'select', 'proxy']) {
      expect(DesktopTraffic.routeLabel([label]), 'VPN');
    }
    expect(DesktopTraffic.routeLabel(['direct §hide§', 'select']), 'Напрямую');
    expect(DesktopTraffic.routeLabel(['direct', 'reject']), 'Блокировка');
    for (final unknown in ['lowest-custom', 'direct-london', 'lowest § unrelated', 'untagged']) {
      expect(DesktopTraffic.routeLabel([unknown]), 'Другой маршрут');
    }
    expect(supportsAutomatic(group(tag: 'lowest § 3')), isFalse);
    expect(supportsAutomatic(group(isGroup: false)), isFalse);
    expect(supportsAutomatic(group()), isTrue);
  });
  test('I05 manual selection is never forced back by periodic scans in automatic mode', () {
    for (final mode in ServerMode.values) {
      expect(shouldFailOver(mode, group()), isFalse);
      expect(shouldFailOver(mode, group(delay: 0)), isFalse);
      expect(shouldFailOver(mode, group(delay: 65000)), mode == ServerMode.fallback);
      expect(shouldFailOver(mode, group(delay: -1)..selectable = false), isFalse);
      expect(shouldFailOver(mode, group(delay: -1)..selected = lowestGroupTag), isFalse);
    }
    expect(ServerMode.fromFlags(true, true), ServerMode.automatic);
  });
  for (final ru in [true, false]) {
    testWidgets('I05 N02 N04 ru=$ru narrow server picker persists exclusive modes without editing core preferences', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'windows-game': true,
        'windows-backup': true,
        'default-proxy': 'first',
        'url-test-interval': 300,
      });
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWith((ref) => prefs),
          proxiesOverviewNotifierProvider.overrideWith(_Overview.new),
        ],
      );
      addTearDown(c.dispose);
      await c.read(sharedPreferencesProvider.future);
      await tester.binding.setSurfaceSize(const Size(340, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            locale: Locale(ru ? 'ru' : 'en'),
            supportedLocales: const [Locale('ru'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(ru ? 1 : 1.5)),
              child: child!,
            ),
            home: const Scaffold(body: SingleChildScrollView(child: ServerModeTile())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(ru ? 'Применить автовыбор сейчас' : 'Apply automatic selection now'), findsOneWidget);
      for (final mode in [ServerMode.manual, ServerMode.fallback, ServerMode.automatic]) {
        final label = ru ? mode.title : ['Manual', 'On failure', 'Automatic'][mode.index];
        await tester.tap(find.textContaining(ru ? 'Выбор сервера ·' : 'Server selection ·'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(c.read(serverMode), mode);
        expect(prefs.getBool('windows-game'), mode == ServerMode.automatic);
        expect(prefs.getBool('windows-backup'), mode == ServerMode.fallback);
        expect(prefs.getString('default-proxy'), 'first');
        expect(prefs.getInt('url-test-interval'), 300);
        expect(tester.takeException(), isNull);
      }
    });
  }
}
