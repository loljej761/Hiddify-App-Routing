import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/program_dialog.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';

void main() {
  const base = WindowsAppRouting(
    mode: WindowsAppRoutingMode.selected,
    selected: ['game.exe'],
    targets: ['example.org'],
    savedSites: ['example.org'],
    savedDirectApps: ['mail.exe'],
    directSites: ['direct.org'],
    pinned: ['local.exe'],
  );
  for (final route in [
    base,
    base.pauseSites(),
    base.withMode(WindowsAppRoutingMode.standard),
    base.withMode(WindowsAppRoutingMode.sites),
    base.withMode(WindowsAppRoutingMode.except),
  ]) {
    test('M07 round trip ${route.mode} combined=${route.combined}', () {
      final raw = route.encode();
      expect(WindowsAppRouting.decode(raw).encode(), raw);
      final preset = encodeRoute(route);
      expect(jsonDecode(preset), isNot(contains('pinned')));
      final different = withProgramPins(base, ['other.exe', 'OTHER.exe']);
      expect(different.pinned, hasLength(1));
      for (final data in [preset, raw]) {
        final restored = loadRoute(data, different);
        expect(restored.pinned, different.pinned);
        expect(encodeRoute(restored), preset);
        expect(withProgramPins(restored, route.pinned).encode(), raw);
      }
    });
  }
  test('M08 separate notices and coalesce repeated failures', () {
    final notices = BackgroundNotices();
    final now = DateTime.utc(2026);
    for (final issue in BackgroundIssue.values) {
      expect(notices.allow(issue, now), isTrue);
      expect(notices.allow(issue, now.add(const Duration(seconds: 59))), isFalse);
      expect(notices.allow(issue, now.add(const Duration(minutes: 1))), isTrue);
    }
    expect(BackgroundIssue.server.message, contains('сервер'));
    expect(BackgroundIssue.wifi.message, contains('Wi-Fi'));
    expect(scanIssue(SocketException('secret', address: InternetAddress.loopbackIPv4)), contains('прокси'));
    expect(scanIssue(const FormatException('secret')), contains('адрес'));
    expect(scanIssue(Exception('secret')), isNot(contains('secret')));
  });
  test('M08 invalid key is classified without revealing data', () async {
    final folder = await Directory.systemTemp.createTemp('invalid-key');
    addTearDown(() => folder.delete(recursive: true));
    await File('${folder.path}/pair.key').writeAsString('synthetic-secret');
    final bridge = TabBridge(directory: folder, port: 0);
    await bridge.start();
    expect(bridge.status, contains('повреждён'));
    expect(bridge.status, isNot(contains('synthetic-secret')));
    expect(bridge.connected, isFalse);
  });
}
