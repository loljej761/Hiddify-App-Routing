import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_picker.dart';
import 'package:hiddify/features/windows_tools/program_dialog.dart';
import 'package:hiddify/features/windows_tools/site_icon.dart';

void main() {
  test('program changes keep sites and let the last app be disabled', () {
    const sites = WindowsAppRouting(mode: WindowsAppRoutingMode.sites, targets: ['example.org']);
    final both = programChoice(sites, ['Chat.exe']);
    expect(both.combined, isTrue);
    expect(both.sites, sites.sites);
    final again = programChoice(both, []);
    expect(again.mode, sites.mode);
    expect(again.sites, sites.sites);
    expect(again.pinned, sites.pinned);
    expect(again.selected, isEmpty);
  });
  test('saving pins never changes route or drops sites', () {
    const base = WindowsAppRouting(
      mode: WindowsAppRoutingMode.selected,
      selected: ['Chat.exe'],
      targets: ['example.org'],
    );
    final next = withProgramPins(programChoice(base, base.selected), ['Game.exe', 'Mail.exe']);
    expect(next.selected, base.selected);
    expect(next.targets, base.targets);
    expect(next.pinned, ['Game.exe', 'Mail.exe']);
    expect(withProgramPins(next, []).pinned, isEmpty);
  });
  testWidgets('pin and drag without selecting any VPN app', (tester) async {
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
                    quick: true,
                    favorites: const ['Mail.exe', 'Chat.exe'],
                    initialPins: const ['Mail.exe', 'Chat.exe'],
                    loadApps: () async => ['Game.exe', 'CHAT.EXE'],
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
    expect(tester.getTopLeft(find.text('Mail')).dy, lessThan(tester.getTopLeft(find.text('CHAT')).dy));
    await tester.tap(find.byTooltip('Pin Game.exe'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.drag_indicator_rounded), findsNWidgets(3));
    final drag = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_indicator_rounded).last));
    await tester.pump();
    await drag.moveBy(const Offset(0, -106));
    await tester.pumpAndSettle();
    await drag.up();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Unpin Mail.exe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result!.apps, isEmpty);
    expect(result!.pins, ['Game.exe', 'Chat.exe']);
    final active=const WindowsAppRouting(pinned:['Mail.exe','Chat.exe']).useApps(['Mail.exe']);
    final saved=withProgramPins(active,result!.pins);
    final restored=WindowsAppRouting.decode(saved.encode());
    expect(restored.pinned,['Game.exe','Chat.exe']);
    expect(restored.effectiveRules([]),active.effectiveRules([]));
    expect(restored.encode(includePins:false),active.encode(includePins:false));
  });
  test('icons match complete domain labels', () {
    expect(siteMark('youtube.com'), isNotNull);
    expect(siteMark('M.YouTube.com'), siteMark('youtube.com'));
    expect(siteMark('notyoutube.com'), isNull);
    expect(siteMark('youtube.com.example.org'), isNull);
  });
  testWidgets('popup combines saved and running apps without duplicates', (tester) async {
    tester.view.physicalSize = const Size(355, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
                    quick: true,
                    selectionTitle: 'Apps using VPN',
                    hint: 'Select apps or browse for a file.',
                    allowEmpty: true,
                    favorites: const ['Chat.exe'],
                    initialApps: const ['Chat.exe'],
                    loadApps: () async => ['Chat.exe', 'Game.exe'],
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
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    await tester.tap(find.text('Game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result!.apps, unorderedEquals(['Chat.exe', 'Game.exe']));
    expect(tester.takeException(), isNull);
  });
}
