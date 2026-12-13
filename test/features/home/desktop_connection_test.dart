import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/home/widget/connection_button.dart';
import 'package:hiddify/features/home/widget/home_page.dart';

void main() {
  testWidgets('Windows default size fits connected controls beside the rail', (tester) async {
    tester.view.physicalSize = const Size(620, 504);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Padding(
          padding: const EdgeInsets.only(top: 32, left: 76),
          child: DesktopHome(
            title: 'Hiddify',
            addLabel: 'Добавить профиль',
            onAdd: () {},
            profileLabel: 'Профиль',
            connection: DesktopConnection(
              online: true,
              mode: 'VPN',
              status: 'Подключено',
              action: 'Отключить',
              onTap: () {},
            ),
            delay: const SizedBox(height: 36),
            footer: const SizedBox(height: 84),
            profile: const SizedBox(height: 68),
            routing: const SizedBox(height: 72, child: Text('Панель VPN')),
            settings: const SizedBox(height: 72, child: Text('Быстрые настройки')),
          ),
        ),
      ),
    );
    expect(tester.getTopLeft(find.text('Панель VPN')).dy, tester.getTopLeft(find.text('Быстрые настройки')).dy);
    expect(tester.getSize(find.byType(DesktopConnection)).height, lessThan(155));
    expect(tester.getTopLeft(find.text('Быстрые настройки')).dy + 72, lessThanOrEqualTo(504));
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isWindows);
  testWidgets('desktop actions stay reachable in a narrow window with enlarged text', (tester) async {
    tester.view.physicalSize = const Size(340, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var attempts = 0;
    var details = false;
    var added = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: DesktopHome(
            title: 'Hiddify',
            addLabel: 'Добавить профиль',
            onAdd: () => added = true,
            profileLabel: 'Профиль',
            profile: const Text('Личный профиль'),
            routing: const Text('Панель VPN'),
            settings: const Text('Быстрые настройки'),
            connection: DesktopConnection(
              online: false,
              mode: 'VPN',
              status: 'Ошибка подключения',
              warning: true,
              action: 'Повторить',
              onTap: () => attempts++,
              details: () => details = true,
              detailsLabel: 'Подробнее',
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('profile_add_button')));
    await tester.tap(find.text('Повторить'));
    await tester.tap(find.text('Подробнее'));
    expect(added, isTrue);
    expect(attempts, 1);
    expect(details, isTrue);
    expect(tester.takeException(), isNull);
  });
}
