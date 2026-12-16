import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_picker.dart';
import 'package:hiddify/features/windows_tools/control.dart';

void main() {
  test('H05 application starts are case independent and require a new appearance', () {
    final events = WindowsLaunchEvents();
    const watched = ['Game.Exe', 'game.exe', 'Браузер.exe'];
    expect(events.update(watched, ['Other.exe']), isFalse);
    expect(events.update(watched, ['GAME.EXE', 'game.exe']), isTrue);
    expect(events.update(watched, ['Game.exe']), isFalse);
    events.retain(['GAME.exe', 'Браузер.exe', 'New.exe']);
    expect(events.update(['GAME.exe', 'New.exe'], ['game.exe', 'Game.exe']), isFalse);
    expect(events.update(watched, ['game.exe', 'БРАУЗЕР.EXE']), isTrue);
    expect(events.update(watched, ['браузер.exe', 'GAME.EXE']), isFalse);
    expect(events.update(watched, []), isFalse);
    expect(events.update(watched, ['game.exe']), isTrue);
    events.retain([]);
    expect(events.update(watched, ['Game.exe']), isTrue);
  });
  test('H04 core and login rules keep the original spelling, including exceptions', () {
    const names = ['Studio.EXE', 'studio.exe', 'STUDIO.EXE'];
    for (final route in [
      const WindowsAppRouting().useApps(names),
      const WindowsAppRouting().forLogin(names),
      const WindowsAppRouting().scope(WindowsAppRoutingMode.except, names),
    ]) {
      final saved = WindowsAppRouting.decode(route.encode());
      expect(saved.effectiveRules([]).expand((r) => r.processNames), ['Studio.EXE']);
    }
  });
  testWidgets('H04 a single process choice covers installations and uses running spelling', (tester) async {
    await tester.binding.setSurfaceSize(const Size(350, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    WindowsAppSelection? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<WindowsAppSelection>(
                  context: context,
                  builder: (_) => WindowsAppPicker(
                    favorites: const ['game.exe'],
                    initialPins: const ['game.exe'],
                    quick: true,
                    allowPins: false,
                    selectionTitle: 'Apps',
                    loadApps: () async => ['Game.EXE', 'game.exe', 'Game.EXE'],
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
    expect(find.textContaining('all installations'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(find.byIcon(Icons.push_pin_rounded), findsNothing);
    await tester.tap(find.text('Game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result!.apps, ['Game.EXE']);
    expect(result!.pins, ['game.exe']);
    expect(tester.takeException(), isNull);
  });
}
