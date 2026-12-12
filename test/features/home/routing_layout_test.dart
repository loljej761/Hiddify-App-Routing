import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/core/theme/app_theme.dart';
import 'package:hiddify/core/theme/app_theme_mode.dart';
import 'package:hiddify/core/widget/desktop_landscape.dart';
import 'package:hiddify/features/app_based_routing/model/mac_routing.dart';
import 'package:hiddify/features/home/widget/home_page.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Russian proxy shortcut aligns with quick settings at desktop widths', (tester) async {
    SharedPreferences.setMockInitialValues({
      'service-mode': 'system-proxy',
      'mac-routing-v1': MacRouting(mode: MacMode.selected, sites: List.generate(5, (i) => 'example$i.org')).encode(),
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(sharedPreferencesProvider.future);
    for (final width in [371.0, 305.0, 393.0]) {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme(AppThemeMode.dark, 'Ahem').darkTheme(null),
            locale: const Locale('ru'),
            supportedLocales: const [Locale('ru')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width * 2 + 14,
                  child: const IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: DesktopRoutingShortcut()),
                        SizedBox(width: 14),
                        Expanded(
                          child: Card(
                            child: ListTile(
                              leading: DesktopGlyph(Icons.tune_rounded),
                              title: Text('Быстрые настройки', maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('Параметры подключения', maxLines: 1, overflow: TextOverflow.ellipsis),
                              trailing: Icon(Icons.chevron_right_rounded),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final title = find.text('Панель VPN · Прокси');
      final subtitle = find.text('Сайты · 5');
      expect(tester.getTopLeft(title).dy, tester.getTopLeft(find.text('Быстрые настройки')).dy);
      expect(tester.getTopLeft(subtitle).dy, tester.getTopLeft(find.text('Параметры подключения')).dy);
      expect(
        tester.getCenter(find.byIcon(Icons.alt_route_rounded)).dy,
        tester.getCenter(find.byIcon(Icons.tune_rounded)).dy,
      );
    }
  }, skip: !Platform.isMacOS);
}
