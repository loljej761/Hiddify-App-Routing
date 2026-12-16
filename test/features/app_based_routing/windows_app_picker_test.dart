import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_picker.dart';

void main() {
  testWidgets('multiple running apps and a typed exe can be staged together', (tester) async {
    WindowsAppSelection? result;
    var scans = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('Open'),
              onPressed: () async {
                result = await showDialog<WindowsAppSelection>(
                  context: context,
                  builder: (_) => WindowsAppPicker(
                    favorites: const ['pinned.exe'],
                    loadApps: () async {
                      scans++;
                      return ['Pinned.EXE', 'Mail.exe', 'mail.EXE', 'Video.exe', 'temp.bin'];
                    },
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    expect(find.byTooltip('Clear search'), findsNothing);
    expect(find.byTooltip('Add by name'), findsNothing);
    await tester.enterText(find.byType(TextField), 'PINNED.EXE');
    await tester.pumpAndSettle();
    expect(find.text('Already pinned'), findsOneWidget);
    expect(find.byTooltip('Add by name'), findsNothing);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'MAIL.EXE');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add by name'), findsNothing);
    expect(find.byTooltip('Clear search'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Video.exe'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), r'C:\path\example.exe');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add by name'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Почта.exe');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add by name'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Refresh list'));
    await tester.pumpAndSettle();
    expect(scans, 2);
    expect(find.text('Selected · 3'), findsOneWidget);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(result?.apps, ['Mail.exe', 'Video.exe', 'Почта.exe']);
  });

  testWidgets('manual selection stays available after an enumeration error in a narrow Russian window', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('ru')],
        home: Scaffold(
          body: WindowsAppPicker(favorites: const [], loadApps: () async => throw StateError('unavailable')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Не удалось получить список'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Пример.exe');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Добавить по имени'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilterChip, '1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
