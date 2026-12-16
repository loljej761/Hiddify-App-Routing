import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/home/widget/home_page.dart';
import 'package:hiddify/features/settings/overview/settings_page.dart';
import 'package:hiddify/features/stats/widget/side_bar_stats_overview.dart';
import 'package:hiddify/features/windows_tools/windows_pane.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

void main() {
  testWidgets('empty Windows home has one profile action', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DesktopHome(
          title: 'Hiddify',
          addLabel: 'Добавить профиль',
          showAdd: false,
          onAdd: () => taps++,
          profileLabel: 'Профиль',
          connection: const SizedBox(height: 100),
          profile: ListTile(title: const Text('Добавить профиль'), onTap: () => taps++),
          settings: const Text('Быстрые настройки'),
          routing: const Text('Панель VPN'),
        ),
      ),
    );
    expect(find.text('Добавить профиль'), findsOneWidget);
    await tester.tap(find.text('Добавить профиль'));
    expect(taps, 1);
  }, skip: !Platform.isWindows);

  for (final width in [300.0, 500.0, 1100.0]) {
    testWidgets('Windows cards and traffic remain readable at width $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 410));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(size: Size(width, 410), textScaler: const TextScaler.linear(1.3)),
                child: windowsPane(
                  ListView(
                    children: const [
                      WindowsGroup(
                        children: [
                          SettingsSection(
                            title: 'Маршрутизация',
                            icon: Icons.route,
                            subtitle: Text('Регион и порядок правил'),
                            namedLocation: '/routing',
                          ),
                          SettingsSection(title: 'DNS', icon: Icons.dns, namedLocation: '/dns'),
                        ],
                      ),
                      WindowsTrafficSummary(
                        incoming: 'Получено',
                        outgoing: 'Отправлено',
                        live: 'Скорость',
                        total: 'Всего',
                        download: '123.45 MB/s',
                        upload: '18.5 KB/s',
                        received: '123.45 GB',
                        sent: '3.2 GB',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.text('3.2 GB'));
      await tester.pumpAndSettle();
      expect(find.text('Получено'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    }, skip: !Platform.isWindows);
  }
}
