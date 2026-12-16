import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('L01 old private folders stay untouched and the exported variants never contain the binding', () async {
    final dir = await Directory.systemTemp.createTemp('browser-package-');
    addTearDown(() => dir.delete(recursive: true));
    final secret = TabBridge.randomKey();
    final key = File(p.join(dir.path, 'pair.key'));
    await key.writeAsString(secret);
    final legacy = File(p.join(dir.path, 'Chromium', 'tabs.js'));
    await legacy.create(recursive: true);
    await legacy.writeAsString(secret);
    final package = await prepareBrowserPackage(dir);
    expect((await prepareBrowserPackage(dir)).path, package.path);
    expect(await key.readAsString(), secret);
    expect(await legacy.readAsString(), secret);
    final files = await package.list(recursive: true).where((entity) => entity is File).cast<File>().toList();
    expect(files.length, 8);
    for (final file in files) {
      expect(extensionFiles, contains(p.basename(file.path)));
      final content = await file.readAsString();
      expect(content.contains(secret), isFalse);
      expect(content.contains('__LOCAL_KEY__'), isFalse);
    }
    Future<String> read(String variant, String name) => File(p.join(package.path, variant, name)).readAsString();
    for (final script in ['tabs.js', 'setup.js', 'setup.html']) {
      expect(await read('Firefox', script), await read('Chromium', script));
    }
    for (final variant in ['Firefox', 'Chromium']) {
      final manifest = jsonDecode(await read(variant, 'manifest.json')) as Map;
      expect(manifest['incognito'], 'not_allowed');
      expect(manifest['options_ui'], containsPair('page', 'setup.html'));
      expect(
        manifest['background'],
        variant == 'Firefox'
            ? {
                'scripts': ['tabs.js'],
              }
            : {'service_worker': 'tabs.js'},
      );
    }
    if (const bool.fromEnvironment('EXPORT_TEST_EXTENSION')) {
      final target = Directory('../extensionR');
      for (final file in files) {
        final copy = File(p.join(target.path, p.relative(file.path, from: package.path)));
        await copy.create(recursive: true, exclusive: true);
        await file.copy(copy.path);
      }
    }
    await File(p.join(package.path, 'custom.txt')).writeAsString('keep');
    final fresh = await prepareBrowserPackage(dir);
    expect(fresh.path, isNot(package.path));
    expect(await File(p.join(package.path, 'custom.txt')).readAsString(), 'keep');
  });
  testWidgets('L02 short setup marks Firefox temporary and does not expose a key', (tester) async {
    await tester.binding.setSurfaceSize(const Size(340, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final bridge = TabBridge();
    addTearDown(bridge.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(onPressed: () => setupBrowser(context, bridge), child: const Text('Open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Firefox · временно'));
    await tester.tap(find.text('Firefox · временно'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Firefox/manifest.json'), findsOneWidget);
    expect(find.textContaining('pair.key'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
