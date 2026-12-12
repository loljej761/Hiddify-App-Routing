import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/window/widget/windows_frame.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  testWidgets('Windows caption blends into the theme and forwards window commands', (tester) async {
    final calls = <String>[];
    var maximized = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (call) async {
      calls.add(call.method);
      return call.method == 'isMaximized' && maximized;
    });
    const color = Color(0xff101623);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: color),
        builder: (_, child) => WindowsFrame(child: child!),
        home: const Scaffold(body: Text('Hiddify')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hiddify'), findsOneWidget);
    expect(tester.widget<WindowCaption>(find.byType(WindowCaption)).backgroundColor, color);
    final buttons = find.byType(WindowCaptionButton);
    expect(buttons, findsNWidgets(3));
    for (var i = 0; i < 3; i++) {
      await tester.tap(buttons.at(i));
      await tester.pumpAndSettle();
    }
    expect(calls, containsAllInOrder(['minimize', 'maximize', 'close']));
    final drag = find.byType(DragToMoveArea);
    await tester.drag(drag, const Offset(85, 10));
    await tester.pumpAndSettle();
    expect(calls, contains('startDragging'));
    maximized = true;
    await tester.tap(drag);
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tap(drag);
    await tester.pumpAndSettle();
    expect(calls, contains('unmaximize'));
    await tester.tap(drag, buttons: 2);
    await tester.pumpAndSettle();
    expect(calls, contains('popUpWindowMenu'));
  });
}
