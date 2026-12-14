import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';

void main() {
  test('scanner uses loopback CONNECT, skips private names and handles proxy refusal', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final lines = <String>[];
    server.listen((socket) async {
      final first = await socket.first;
      lines.add(String.fromCharCodes(first).split('\r\n').first);
      socket.write('HTTP/1.1 403 Forbidden\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
      await socket.flush();
      socket.destroy();
    });
    final scan = WindowsScan(['example.org', 'router.local', 'example.org'], null, server.port);
    addTearDown(scan.dispose);
    final finish = Completer<void>();
    scan.addListener(() {
      if (!scan.scanning) finish.complete();
    });
    scan.start();
    await finish.future.timeout(const Duration(seconds: 10));
    expect(lines, [startsWith('CONNECT example.org:443 ')]);
    expect(scan.failed, 1);
    expect(scan.done, 1);
  });
}
