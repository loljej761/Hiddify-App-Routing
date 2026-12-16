import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/localization/fallback_localizations.dart';
import 'package:hiddify/core/theme/app_theme.dart';
import 'package:hiddify/core/theme/app_theme_mode.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/panel.dart';
import 'package:hiddify/features/windows_tools/route_choices.dart';
import 'package:hiddify/features/windows_tools/site_icon.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const capture = bool.fromEnvironment('CAPTURE_LAYOUT');
  if (capture) {
    setUpAll(() async {
      final system = Platform.environment['SystemRoot']!;
      final bytes = await File('$system/Fonts/segoeui.ttf').readAsBytes();
      await (FontLoader('Segoe UI')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });
  }
  test('N01 site marks and initials retain 4.5:1 contrast', () {
    for (final bg in [...siteMarks.values.map((mark) => mark.$2), ...Colors.primaries.map((c) => c.shade700)]) {
      final ratio = (siteForeground(bg).computeLuminance() + .05) / (bg.computeLuminance() + .05);
      expect(ratio > 1 ? ratio : 1 / ratio, greaterThanOrEqualTo(4.5), reason: bg.toString());
    }
  });
  for (final dark in [false, true]) {
    final app = AppTheme(dark ? AppThemeMode.dark : AppThemeMode.light, capture ? 'Segoe UI' : 'Ahem');
    final theme = dark ? app.darkTheme(null) : app.lightTheme(null);
    test('N01 text and focus contrast dark=$dark', () {
      final colors = theme.colorScheme;
      for (final surface in [colors.surface, colors.surfaceContainerHigh]) {
        for (final fg in [colors.onSurface, colors.onSurfaceVariant, colors.primary]) {
          final ratio = (fg.computeLuminance() + .05) / (surface.computeLuminance() + .05);
          expect(ratio > 1 ? ratio : 1 / ratio, greaterThanOrEqualTo(4.5));
        }
      }
    });

    for (final accent in windowsAccentColors) {
      test('N01 focus, chip, count and action contrast $accent dark=$dark', () {
        final app = AppTheme(dark ? AppThemeMode.dark : AppThemeMode.light, 'Segoe UI', accent);
        final data = dark ? app.darkTheme(null) : app.lightTheme(null);
        final colors = data.colorScheme;
        final focus = data.inputDecorationTheme.focusedBorder!.borderSide;
        expect(focus.width, greaterThanOrEqualTo(2));
        for (final pair in [
          (colors.primaryContainer, colors.onPrimaryContainer, 4.5),
          (colors.primary, colors.onPrimary, 4.5),
          (colors.surfaceContainerHigh, colors.onSurface, 4.5),
          (colors.surfaceContainerHigh, colors.onSurfaceVariant, 4.5),
          (colors.surfaceContainerHigh, colors.primary, 4.5),
          (colors.surfaceContainerLow, focus.color, 3.0),
          (colors.surfaceContainerHigh, focus.color, 3.0),
        ]) {
          final ratio = (pair.$1.computeLuminance() + .05) / (pair.$2.computeLuminance() + .05);
          expect(ratio > 1 ? ratio : 1 / ratio, greaterThanOrEqualTo(pair.$3), reason: pair.toString());
        }
      });
    }
    testWidgets('N04 active mode is marked and both rows reachable at 150% dark=$dark', (t) async {
      t.view.devicePixelRatio = 2;
      t.view.physicalSize = const Size(736, 720);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      var tapped = false;
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          locale: const Locale('ru'),
          supportedLocales: const [Locale('ru'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(368, 360), textScaler: TextScaler.linear(1.5)),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: RouteChoices(
                  config: WindowsAppRouting(
                    mode: WindowsAppRoutingMode.sites,
                    targets: List.generate(500, (i) => 'site$i.org'),
                  ),
                  tun: true,
                  programs: () {},
                  web: () => tapped = true,
                  exceptions: () {},
                  reset: () {},
                  switchMode: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final active = t.widgetList<ChoiceChip>(find.byType(ChoiceChip)).singleWhere((c) => c.selected);
      expect(active.showCheckmark, isTrue);
      for (final title in ['Программы', 'Сайты']) {
        final label = find.text(title);
        await t.ensureVisible(label);
        await t.pumpAndSettle();
        expect(label.hitTestable(), findsOneWidget);
        await t.tap(label);
      }
      expect(tapped, isTrue);
      expect(t.takeException(), isNull);
    });
    for (final size in [const Size(620, 504), const Size(500, 360), const Size(1280, 800), const Size(320, 210)]) {
      for (final scale in [1.0, 1.3, 1.5]) {
        for (final dpi in [1.0, 1.5, 2.0]) {
          for (final lang in ['ru', if (size.width != 320) 'en']) {
            testWidgets('N03 N04 $lang keyboard $size $scale $dark dpi=$dpi', (t) async {
              final mini = size.width == 320;
              final boundary = GlobalKey();
              final bridge = TabBridge();
              final scan = WindowsScan.forConnection([], activeTun: false, proxy: false, port: 0);
              addTearDown(scan.dispose);
              t.view.devicePixelRatio = dpi;
              t.view.physicalSize = size * dpi;
              addTearDown(t.view.resetPhysicalSize);
              addTearDown(t.view.resetDevicePixelRatio);
              WindowsAppRouting? saved;
              var restored = false;
              await t.pumpWidget(
                RepaintBoundary(
                  key: boundary,
                  child: MaterialApp(
                    locale: Locale(lang),
                    supportedLocales: const [Locale('ru'), Locale('en')],
                    localizationsDelegates: appLocalizationsDelegates,
                    theme: theme,
                    debugShowCheckedModeBanner: false,
                    builder: (context, child) => MediaQuery(
                      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                      child: child!,
                    ),
                    home: Scaffold(
                      body: mini
                          ? MiniControls(
                              connected: false,
                              running: true,
                              switching: false,
                              toggle: () {},
                              resize: () => restored = true,
                            )
                          : Builder(
                              builder: (context) => TextButton(
                                autofocus: true,
                                onPressed: () async {
                                  saved = await showDialog<WindowsAppRouting>(
                                    context: context,
                                    builder: (_) => SiteEditor(
                                      config: const WindowsAppRouting(),
                                      discover: true,
                                      discoveryReader: () async => [],
                                      bridge: bridge,
                                      scan: scan,
                                    ),
                                  );
                                },
                                child: const Text('Сайты'),
                              ),
                            ),
                    ),
                  ),
                ),
              );
              await t.pumpAndSettle();
              Future<void> key(LogicalKeyboardKey k) async {
                await t.sendKeyEvent(k);
                await t.pumpAndSettle();
              }

              if (!mini) await key(LogicalKeyboardKey.enter);
              if (capture) {
                final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
                await t.runAsync(() async {
                  final image = await render.toImage(pixelRatio: dpi);
                  final data = await image.toByteData(format: ui.ImageByteFormat.png);
                  image.dispose();
                  final file = File(
                    '../layoutAD/$lang/$dpi/${dark ? 'dark' : 'light'}-${size.width.toInt()}-${(scale * 100).round()}.png',
                  );
                  await file.create(recursive: true);
                  await file.writeAsBytes(data!.buffer.asUint8List());
                });
              }
              if (mini) {
                expect(find.byTooltip('Отключить VPN'), findsOneWidget);
                await key(LogicalKeyboardKey.tab);
                await key(LogicalKeyboardKey.tab);
                await key(LogicalKeyboardKey.enter);
                expect(restored, isTrue);
                return;
              }
              final field = find.byType(TextField);
              final focus = t.widget<TextField>(field).focusNode!;
              expect(focus.hasFocus, isTrue);
              await key(LogicalKeyboardKey.tab);
              expect(focus.hasFocus, isFalse);
              await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
              await key(LogicalKeyboardKey.tab);
              await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
              expect(focus.hasFocus, isTrue);
              t.testTextInput.enterText('example.org');
              await t.pumpAndSettle();
              bridge.notifyListeners();
              await t.pumpAndSettle();
              expect(focus.hasFocus, isTrue);
              if (dark) {
                await key(LogicalKeyboardKey.enter);
              } else {
                await t.testTextInput.receiveAction(TextInputAction.done);
              }
              await t.pumpAndSettle();
              expect(focus.hasFocus, isTrue);
              expect(t.widget<TextField>(field).controller!.text, isEmpty);
              expect(saved, isNull);
              expect(find.text(lang == 'ru' ? 'Сохранить' : 'Save').hitTestable(), findsOneWidget);
              await key(LogicalKeyboardKey.escape);
              expect(find.text(lang == 'ru' ? 'Закрыть без сохранения?' : 'Close without saving?'), findsOneWidget);
              await key(LogicalKeyboardKey.escape);
              expect(find.byType(SiteEditor), findsOneWidget);
              await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
              await key(LogicalKeyboardKey.keyS);
              await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
              expect(saved?.sites, ['example.org']);
              expect(t.takeException(), isNull);
            });
          }
        }
      }
    }
  }
}
