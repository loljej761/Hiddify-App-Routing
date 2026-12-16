import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_routing_page.dart';
import 'package:hiddify/features/auto_start/notifier/auto_start_notifier.dart';
import 'package:hiddify/features/connection/model/connection_status.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/model/profile_entity.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/maintenance.dart';
import 'package:hiddify/features/windows_tools/windows_wifi.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Login extends AutoStartNotifier {
  @override
  Future<bool> build() async => false;
}

class _Connection extends ConnectionNotifier {
  int starts = 0;
  int stops = 0;

  @override
  Stream<ConnectionStatus> build() => Stream.value(const Disconnected());

  @override
  Future<void> toggleConnection() async {
    if (state.valueOrNull?.isRunning == true) {
      stops++;
      state = const AsyncData(Disconnected());
      return;
    }
    starts++;
    state = const AsyncData(Connected());
  }
}

class _Profile extends ActiveProfile {
  @override
  Stream<ProfileEntity?> build() =>
      Stream.value(ProfileEntity.local(id: 'test', active: true, name: 'Test', lastUpdate: DateTime(2026)));
}

Future<(ProviderContainer, _Connection)> mountPage(WidgetTester tester, Map<String, Object> initial) async {
  SharedPreferences.setMockInitialValues(initial);
  final preferences = await SharedPreferences.getInstance();
  final connection = _Connection();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWith((ref) => preferences),
      activeProfileProvider.overrideWith(_Profile.new),
      connectionNotifierProvider.overrideWith(() => connection),
      autoStartNotifierProvider.overrideWith(_Login.new),
    ],
  );
  addTearDown(container.dispose);
  await container.read(sharedPreferencesProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: WindowsAppRoutingPage()),
    ),
  );
  await tester.pumpAndSettle();
  return (container, connection);
}

void main() {
  testWidgets('M03 disabled triggers stay idle, polling is serialized across sleep', (tester) async {
    final (container, _) = await mountPage(tester, {'windows-launch-apps': 'Game.exe', 'windows-wifi': true});
    var processes = 0;
    var wifi = 0;
    final pending = Completer<List<String>>();
    final provider = Provider(
      (ref) => WindowsControl(
        ref,
        clock: tester.binding.clock.now,
        processReader: () {
          processes++;
          return pending.future;
        },
        wifiReader: () async {
          wifi++;
          return WifiReading.unavailable;
        },
      ),
    );
    final control = container.read(provider);
    addTearDown(control.close);
    control.watch(WatchJob.apps, false);
    control.watch(WatchJob.wifi, true);
    await tester.pump(const Duration(seconds: 4));
    expect(wifi, 1);
    expect(processes, 0);
    await tester.pump(const Duration(seconds: 28));
    expect(wifi, 1);
    control.watch(WatchJob.apps, true, immediate: true);
    await tester.pump(const Duration(milliseconds: 1));
    expect(processes, 1);
    await tester.pump(const Duration(hours: 2));
    expect(processes, 1);
    expect(wifi, 1);
    pending.complete([]);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(processes, 2);
    expect(wifi, 2);
    control.watch(WatchJob.apps, false);
    control.watch(WatchJob.wifi, false);
    expect(control.timer, isNull);
    await tester.pump(const Duration(minutes: 2));
    expect(processes, 2);
    expect(wifi, 2);
  });

  testWidgets('H08 controller ignores denied, absent and stale Wi-Fi without exposing names', (tester) async {
    final (container, connection) = await mountPage(tester, {'windows-wifi': true});
    final pending = Completer<WifiReading>();
    final outcomes = [WifiReading.failure(5), WifiReading.fromAdapters([]), WifiReading.unavailable];
    final provider = Provider(
      (ref) =>
          WindowsControl(ref, wifiReader: () async => outcomes.isEmpty ? await pending.future : outcomes.removeAt(0)),
    );
    final control = container.read(provider);
    addTearDown(control.close);
    for (final status in [WifiStatus.denied, WifiStatus.offline, WifiStatus.unavailable]) {
      await control.scan(wifi: true);
      expect(container.read(wifiStatus), status);
      expect(connection.starts, 0);
    }
    final task = control.scan(wifi: true);
    control.resetWifi();
    pending.complete(WifiReading.fromAdapters(['PrivateSSID'.codeUnits]));
    await task;
    expect(container.read(wifiStatus), isNull);
    expect(container.read(notice), isNot(contains('PrivateSSID')));
    expect(connection.starts, 0);
  });

  test('H06 complete and exception sets show distinct counts', () {
    final both = const WindowsAppRouting().useApps(['One.exe']).scope(WindowsAppRoutingMode.sites, ['a.org', 'b.org']);
    expect(RouteSlots.describe(both), 'Программы и сайты · программ 1 · сайтов 2');
    expect(
      RouteSlots.describe(both.scope(WindowsAppRoutingMode.except, ['Two.exe', 'Three.exe']).exceptSites(['c.org'])),
      'Исключения · программ 2 · сайтов 1',
    );
  });
  testWidgets('H06 narrow set preview shows the resulting mode and counts before connecting', (tester) async {
    await tester.binding.setSurfaceSize(const Size(370, 650));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (_, connection) = await mountPage(tester, {
      'windows-app-routing': '{"mode":"sites","targets":["demo.org"]}',
      'windows-app-routing-sets': '{"Work":["mail.exe","meet.exe"]}',
    });
    await tester.tap(find.text('App sets and startup'));
    await tester.pumpAndSettle();
    final preview = find.text('Apps and sites · Apps 2 · Sites 1');
    await tester.ensureVisible(preview);
    expect(preview, findsOneWidget);
    expect(connection.starts, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('H07 clearing sign-in does not touch startup, triggers or active routing', (tester) async {
    final (container, connection) = await mountPage(tester, {
      'windows-vpn-at-login-apps': '["Mail.exe"]',
      'windows-launch-apps': 'Demo.exe',
    });
    final before = container.read(WindowsAppRouting.preferences);
    await tester.tap(find.text('App sets and startup'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Disable sign-in list'));
    await tester.tap(find.byTooltip('Disable sign-in list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(container.read(WindowsAppRouting.startupApps), isEmpty);
    expect(container.read(onApps), ['Demo.exe']);
    expect(container.read(autoStartNotifierProvider).valueOrNull, isFalse);
    expect(container.read(WindowsAppRouting.preferences), same(before));
    expect(connection.starts, 0);
  });
  testWidgets('H07 expired timer cannot start a disconnected session or replay app events', (tester) async {
    final (container, connection) = await mountPage(tester, {'windows-launch-apps': 'Game.exe'});
    final snapshot = Completer<List<String>>();
    final provider = Provider((ref) => WindowsControl(ref, processReader: () => snapshot.future));
    final control = container.read(provider);
    addTearDown(control.close);
    control.schedule(DateTime.now());
    await tester.pump(const Duration(milliseconds: 10));
    expect(connection.starts, 0);
    await connection.toggleConnection();
    await tester.pumpAndSettle();
    final pending = control.scan();
    control.schedule(DateTime.now());
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pumpAndSettle();
    expect(connection.stops, 1);
    snapshot.complete(['Game.exe']);
    await pending;
    await control.scan();
    await control.scan();
    expect(connection.starts, 1);
    expect(container.read(onApps), ['Game.exe']);
  });

  testWidgets('H02 persisted order reloads without notifying active rule listeners', (tester) async {
    final (container, connection) = await mountPage(tester, {
      'windows-app-routing': '{"mode":"selected","selected":["Demo.exe"],"pinned":["Demo.exe","Other.exe"]}',
    });
    await connection.toggleConnection();
    await tester.pumpAndSettle();
    final before = container.read(WindowsAppRouting.preferences);
    var reloads = 0;
    final watch = container.listen(
      WindowsAppRouting.preferences.select((route) => route.encode(includePins: false)),
      (_, _) => reloads++,
    );
    addTearDown(watch.close);
    final reordered = before.pin('Demo.exe').pin('Demo.exe');
    await container.read(WindowsAppRouting.preferences.notifier).update(reordered);
    await tester.pumpAndSettle();
    expect(reloads, 0);
    expect(connection.starts, 1);
    expect(connection.stops, 0);
    final preferences = await SharedPreferences.getInstance();
    await preferences.reload();
    final fresh = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWith((ref) => preferences)]);
    addTearDown(fresh.dispose);
    await fresh.read(sharedPreferencesProvider.future);
    final restored = fresh.read(WindowsAppRouting.preferences);
    expect(restored.pinned, ['Other.exe', 'Demo.exe']);
    expect(restored.effectiveRules([]), before.effectiveRules([]));
    await container.read(WindowsAppRouting.preferences.notifier).update(reordered.useApps(['Other.exe']));
    expect(reloads, 1);
  });

  testWidgets('H01 H02 unpinning the last live application preserves connection, login and rules', (tester) async {
    final (container, connection) = await mountPage(tester, {
      'windows-app-routing': '{"mode":"selected","selected":["Demo.exe"],"pinned":["Demo.exe"]}',
      'windows-vpn-at-login-apps': '["Demo.exe"]',
    });
    await connection.toggleConnection();
    await tester.pumpAndSettle();
    final before = container.read(WindowsAppRouting.preferences);
    expect(find.text('Pinned · 1'), findsOneWidget);
    expect(find.text('Favorites'), findsNothing);
    await tester.tap(find.byTooltip('Unpin Demo.exe'));
    await tester.pumpAndSettle();
    final after = container.read(WindowsAppRouting.preferences);
    expect(after.pinned, isEmpty);
    expect(after.effectiveRules([]), before.effectiveRules([]));
    expect(container.read(WindowsAppRouting.startupApps), ['Demo.exe']);
    expect(connection.starts, 1);
    expect(connection.stops, 0);
    expect(find.byTooltip('Pin Demo.exe'), findsOneWidget);
    await tester.tap(find.byTooltip('Pin Demo.exe'));
    await tester.pumpAndSettle();
    expect(container.read(WindowsAppRouting.preferences).pinned, ['Demo.exe']);
    expect(connection.starts, 1);
    expect(connection.stops, 0);
  });

  testWidgets('Discord preserves stored sites and switching it off leaves site routing running', (tester) async {
    final (container, connection) = await mountPage(tester, {
      'windows-app-routing': '{"mode":"sites","targets":["site.example"],"pinned":["Discord.exe"]}',
    });
    final toggle = find.descendant(of: find.widgetWithText(ListTile, 'Discord.exe'), matching: find.byType(Switch));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    WindowsAppRouting stored() => WindowsAppRouting.decode(prefs.getString('windows-app-routing')!);
    expect(stored().combined, isTrue);
    expect(stored().selected, ['Discord.exe']);
    expect(stored().sites, ['site.example']);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(connection.stops, 0);
    expect(stored().mode, WindowsAppRoutingMode.sites);
    expect(stored().sites, ['site.example']);
    await container
        .read(WindowsAppRouting.preferences.notifier)
        .update(stored().withMode(WindowsAppRoutingMode.standard));
    await tester.pumpAndSettle();
    expect(stored().bySite, isFalse);
    expect(stored().sites, ['site.example']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('a set is saved offline, connected in one action and copied to sign-in independently', (tester) async {
    final (container, connection) = await mountPage(tester, {
      'windows-app-routing': '{"mode":"standard","selected":[],"pinned":["Mail.exe","Video.exe","Other.exe"]}',
    });
    expect(find.text('New set'), findsNothing);
    await tester.tap(find.text('App sets and startup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New set'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Work');
    for (final app in ['Mail.exe', 'Video.exe']) {
      await tester.tap(find.widgetWithText(CheckboxListTile, app));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final sets = container.read(WindowsAppRouting.savedSets);
    expect(sets, {
      'Work': ['Mail.exe', 'Video.exe'],
    });
    expect(container.read(WindowsAppRouting.preferences).isSelective, isFalse);
    expect(connection.starts, 0);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(connection.starts, 1);
    final applied = container.read(WindowsAppRouting.preferences);
    expect(applied.selected, ['Mail.exe', 'Video.exe']);
    expect(applied.isSelective, isTrue);
    expect(container.read(WindowsAppRouting.startupApps), isEmpty);
    await tester.tap(find.byTooltip('Set options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use at sign-in'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    expect(container.read(WindowsAppRouting.startupApps), sets['Work']);
    expect(container.read(autoStartNotifierProvider).valueOrNull, isFalse);
    expect(container.read(WindowsAppRouting.preferences), same(applied));
    await tester.tap(find.text('Disconnect VPN'));
    await tester.pumpAndSettle();
    expect(connection.stops, 1);
    expect(container.read(WindowsAppRouting.preferences).selected, sets['Work']);
    await tester.tap(find.text('Connect selected · 2'));
    await tester.pumpAndSettle();
    expect(connection.starts, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('restoring standard rules requires confirmation and keeps favorites and sets', (tester) async {
    final (container, connection) = await mountPage(tester, {
      'windows-app-routing': '{"mode":"selected","selected":[],"pinned":["chat.exe"]}',
      'windows-app-routing-sets': '{"Social":["chat.exe"]}',
    });
    await tester.tap(find.text('Standard rules'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(container.read(WindowsAppRouting.preferences).needsSelection, isTrue);
    await tester.tap(find.text('Standard rules'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(container.read(WindowsAppRouting.preferences).isSelective, isFalse);
    expect(container.read(WindowsAppRouting.preferences).pinned, ['chat.exe']);
    expect(container.read(WindowsAppRouting.savedSets).keys, ['Social']);
    expect(connection.starts, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a saved set can be renamed, edited and deleted without changing the route', (tester) async {
    final (container, connection) = await mountPage(tester, {
      'windows-app-routing': '{"mode":"selected","selected":["chat.exe"],"pinned":["chat.exe","call.exe"]}',
      'windows-app-routing-sets': '{"Work":["chat.exe"],"Calls":["call.exe"]}',
    });
    await tester.tap(find.text('App sets and startup'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Set options').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, ' calls ');
    await tester.pumpAndSettle();
    expect(find.text('This name is in use'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Team');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'call.exe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(container.read(WindowsAppRouting.savedSets).containsKey('Team'), isFalse);
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    expect(container.read(WindowsAppRouting.savedSets)['Team'], ['chat.exe', 'call.exe']);
    await tester.ensureVisible(find.byTooltip('Set options').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Set options').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(container.read(WindowsAppRouting.savedSets).keys, ['Calls']);
    expect(container.read(WindowsAppRouting.preferences).selected, ['chat.exe']);
    expect(connection.starts, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a favorite requests a VPN connection without a second action', (tester) async {
    final (container, connection) = await mountPage(tester, {
      'windows-app-routing': '{"mode":"selected","selected":["Discord.exe","browser.exe"],"pinned":["Discord.exe"]}',
    });
    expect(find.text('VPN for all'), findsNothing);
    final discordSwitch = find.descendant(
      of: find.widgetWithText(ListTile, 'Discord.exe'),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(discordSwitch).value, isFalse);
    await tester.tap(discordSwitch);
    await tester.pumpAndSettle();
    expect(connection.starts, 1);
    expect(container.read(WindowsAppRouting.preferences).selected, ['Discord.exe']);
    await tester.tap(discordSwitch);
    await tester.pumpAndSettle();
    expect(connection.starts, 1);
    expect(connection.stops, 1);
    expect(container.read(WindowsAppRouting.preferences).pinned, ['Discord.exe']);
    expect(container.read(WindowsAppRouting.preferences).selected, isEmpty);
    await tester.tap(find.byTooltip('Enable VPN at sign-in'));
    await tester.pumpAndSettle();
    expect(container.read(WindowsAppRouting.startupApps), ['Discord.exe']);
    expect(container.read(WindowsAppRouting.preferences).selected, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
