import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/site_dependencies.dart';

void main() {
  test('Every distinct public VPN site goes to the local proxy', () async {
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(proxy.close);
    final requests = <String>[];
    proxy.listen((socket) async {
      final line = String.fromCharCodes(await socket.first).split(' ').take(2).join(' ');
      requests.add(line);
      socket.write('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n');
      await socket.close();
    });
    final data = SiteDependencies();
    addTearDown(data.dispose);
    final done = Completer<void>();
    data.addListener(() {
      if (!data.scanning && !done.isCompleted) done.complete();
    });
    data.configure(['example.org', 'router.lan', 'example.com', 'example.org', '127.0.0.1'], proxy.port);
    await done.future.timeout(const Duration(seconds: 10));
    expect(requests, ['CONNECT example.org:443', 'CONNECT example.com:443']);
    data.configure(['example.org'], null);
    expect(data.scanning, isFalse);
  });
}
