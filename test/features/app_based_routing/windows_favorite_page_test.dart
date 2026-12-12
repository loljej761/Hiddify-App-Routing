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
    expect(container.read(WindowsAppRouting.savedSets)['Team'], ['chat.exe', 'call.exe']);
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
