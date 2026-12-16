import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/window/notifier/window_notifier.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  const mainDisplay = Rect.fromLTWH(0, 0, 1280, 720);
  const external = Rect.fromLTWH(-1600, -180, 1600, 900);
  for (final unplug in [false, true]) {
    for (final pinned in [false, true]) {
      test('M09 compact restores window unplug=$unplug pinned=$pinned', () async {
        const original = Rect.fromLTWH(-1540, -120, 620, 504);
        var bounds = original;
        var top = pinned;
        var maximized = pinned;
        var screens = [mainDisplay, external];
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          final args = call.arguments as Map<dynamic, dynamic>?;
          switch (call.method) {
            case 'isMaximized':
              return maximized;
            case 'isAlwaysOnTop':
              return top;
            case 'unmaximize':
              maximized = false;
            case 'maximize':
              maximized = true;
            case 'getBounds':
              return {'x': bounds.left, 'y': bounds.top, 'width': bounds.width, 'height': bounds.height};
            case 'setBounds':
              bounds = Rect.fromLTWH(
                args!['x'] as double,
                args['y'] as double,
                args['width'] as double,
                args['height'] as double,
              );
            case 'setAlwaysOnTop':
              top = args!['isAlwaysOnTop'] as bool;
            case 'setMinimumSize':
              break;
            default:
              throw StateError(call.method);
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final control = container.read(
          Provider((ref) => WindowsControl(ref, fitBounds: (rect) async => fitWindowsBounds(rect, screens))),
        );
        await Future.wait([control.compact(), control.compact()]);
        expect(container.read(mini), isTrue);
        expect(bounds, original.topLeft & const Size(380, 254));
        expect(top, isTrue);
        expect(maximized, isFalse);
        if (unplug) screens = [mainDisplay];
        await control.compact();
        expect(container.read(mini), isFalse);
        expect(bounds, unplug ? const Rect.fromLTWH(0, 0, 620, 504) : original);
        expect(top, pinned);
        expect(maximized, pinned);
        control.close();
      });
    }
  }
}
