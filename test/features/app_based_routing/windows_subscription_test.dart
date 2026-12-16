import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' show Unit, unit;
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/profile/details/profile_details_notifier.dart';
import 'package:hiddify/features/profile/details/profile_details_page.dart';
import 'package:hiddify/features/profile/details/profile_details_state.dart';
import 'package:hiddify/features/profile/model/profile_entity.dart';
import 'package:hiddify/features/profile/notifier/profile_notifier.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/maintenance.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Details extends ProfileDetailsNotifier {
  _Details(this.remote, this.date);
  final bool remote;
  final DateTime Function() date;
  @override
  Future<ProfileDetailsState> build(String id) async => ProfileDetailsState(
    loadingState: const AsyncData(null),
    profile: remote
        ? ProfileEntity.remote(id: id, name: 'Demo', url: 'https://demo.org', active: true, lastUpdate: date())
        : ProfileEntity.local(id: id, name: 'Demo', active: true, lastUpdate: date()),
    config: const AsyncData((text: 'demo', isJson: false)),
    isDetailsChanged: false,
  );
}

class _Update extends UpdateProfileNotifier {
  int calls = 0;
  @override
  AsyncValue<Unit?> build(String id) => const AsyncData(null);
  @override
  Future<void> updateProfile(RemoteProfileEntity profile, {bool isBulk = false}) async {
    calls++;
    state = const AsyncData(unit);
  }
}

void main() {
  for (final remote in [false, true]) {
    testWidgets('G06 G07 profile remote=$remote', (tester) async {
      await tester.binding.setSurfaceSize(const Size(380, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final update = _Update();
      final russian = await tester.runAsync(() => AppLocale.ru.build());
      final c = ProviderContainer(
        overrides: [
          translationsProvider.overrideWith((ref) => russian!),
          profileDetailsNotifierProvider(
            'test',
          ).overrideWith(() => _Details(remote, () => DateTime(2026, 1, 1 + update.calls))),
          updateProfileNotifierProvider('test').overrideWith(() => update),
        ],
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: ProfileDetailsPage(id: 'test')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Профиль подключения'), findsOneWidget);
      final action = find.text('Обновить подписку');
      expect(action, remote ? findsOneWidget : findsNothing);
      expect(find.text('Отключить автообновление подписки'), remote ? findsOneWidget : findsNothing);
      if (remote) {
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(update.calls, 1);
        expect(c.read(profileDetailsNotifierProvider('test')).requireValue.profile.lastUpdate.day, 2);
        c
            .read(profileDetailsNotifierProvider('test').notifier)
            .setUserOverride(const UserOverride(isAutoUpdateDisable: true));
        await tester.pumpAndSettle();
        expect(tester.widget<ListTile>(find.widgetWithText(ListTile, 'Обновить подписку')).onTap, isNull);
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('G06 saving a rule set only writes route presets', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWith((ref) => prefs)]);
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: RouteSlots())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Наборы правил'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Игры'));
    await tester.pumpAndSettle();
    expect(c.read(routePresets).keys, contains('Игры'));
    expect(prefs.getKeys(), {'windows-route-presets'});
  });
}
