import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/home/widget/connection_button.dart';
import 'package:hiddify/features/home/widget/home_page.dart';

void main() {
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
