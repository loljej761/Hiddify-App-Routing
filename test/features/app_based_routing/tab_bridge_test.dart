import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';

void main() {
  test('L03 L04 L05 retry occupied port, rotate, reject stale proof and revoke', () async {
    final folder = await Directory.systemTemp.createTemp('tabs-test');
    final busy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = busy.port;
    final bridge = TabBridge(directory: folder, port: port);
    addTearDown(() async {
      await busy.close();
      await bridge.start(revoke: true);
      await folder.delete(recursive: true);
    });
    final file = File('${folder.path}/pair.key');
    final old = TabBridge.randomKey();
    await file.writeAsString(old);
    bridge.startOnce();
    while (bridge.busy) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(bridge.error, contains('$port'));
    expect(bridge.connected, isFalse);
    await busy.close();
    await bridge.start(reconnect: true);
    expect(bridge.status, 'Ожидание браузера');
    Future<StreamIterator<dynamic>> login(String key) async {
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:$port/tabs',
        headers: {'Origin': 'chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'},
      );
      final messages = StreamIterator(socket);
      const nonce = '00000000-0000-0000-0000-000000000000';
      socket.add(nonce);
      expect(await messages.moveNext(), isTrue);
      final challenge = (messages.current as String).split(' ').first;
      socket.add(base64Encode(Hmac(sha256, utf8.encode(key)).convert(utf8.encode('browser $nonce $challenge')).bytes));
      socket.add('[{"host":"example.org","deps":[]}]');
      socket.add('ping');
      return messages;
    }

    final first = await login(old);
    expect(await first.moveNext(), isTrue);
    expect(bridge.status, 'Браузер подключён');
    expect(bridge.pages, isNotEmpty);
    await bridge.start(rotate: true);
    expect(await first.moveNext(), isFalse);
    expect(bridge.pages, isEmpty);
    expect(bridge.connected, isFalse);
    final stale = await login(old);
    expect(await stale.moveNext(), isFalse);
    final second = await login(await file.readAsString());
    expect(await second.moveNext(), isTrue);
    await bridge.start(revoke: true);
    expect(await second.moveNext(), isFalse);
    expect(bridge.configured, isFalse);
    expect(await file.exists(), isFalse);
    expect(bridge.pages, isEmpty);
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('only dependencies of chosen tabs, prioritize failed resources and drop covered hosts', () {
    final pages = BrowserPage.parse(
      '[{"host":"other.test","deps":[["hidden.test",true]]},{"host":"www.example.org","deps":[["static.example.org",true],["cdn.test",false],["bad.test",true],["token.test/path",true]]},{"host":"profile.test/?private","deps":[]}]',
    );
    expect(suggestTabs(pages, {}).map((e) => e.host), ['other.test', 'www.example.org']);
    final selected = suggestTabs(pages, {'example.org'});
    expect(selected.map((e) => e.host), ['bad.test', 'cdn.test', 'other.test']);
    expect(selected.first.failed, isTrue);
    expect(selected.first.source, 'www.example.org');
    expect(suggestTabs(pages, {'example.org', 'bad.test'}).first.host, 'cdn.test');
  });
  test('local socket requires proof and discards data on disconnect', () async {
    final bridge = TabBridge();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final key = TabBridge.randomKey();
    server.listen((req) => unawaited(bridge.accept(req, key)));
    Future<WebSocket> connect(String origin) =>
        WebSocket.connect('ws://127.0.0.1:${server.port}/tabs', headers: {'Origin': origin});
    await expectLater(connect('https://example.org'), throwsA(isA<WebSocketException>()));
    for (final valid in [false, true]) {
      final client = await connect('chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
      final messages = StreamIterator(client);
      const nonce = '00000000-0000-0000-0000-000000000000';
      client.add(nonce);
      expect(await messages.moveNext(), isTrue);
      final parts = (messages.current as String).split(' ');
      String sign(String role) =>
          base64Encode(Hmac(sha256, utf8.encode(key)).convert(utf8.encode('$role $nonce ${parts.first}')).bytes);
      expect(parts.last, sign('app'));
      client.add(valid ? sign('browser') : 'invalid');
      if (valid) {
        client.add('[{"host":"example.org","deps":[]}]');
        client.add('ping');
        expect(await messages.moveNext(), isTrue);
        expect(messages.current, 'pong');
        expect(bridge.pages.single.host, 'example.org');
        await client.close();
      }
      expect(await messages.moveNext(), isFalse);
      expect(bridge.connected, isFalse);
    }
  }, timeout: const Timeout(Duration(seconds: 8)));
}
