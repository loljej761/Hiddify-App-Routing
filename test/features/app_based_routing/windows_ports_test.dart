import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/windows_tools/local_port.dart';
import 'package:hiddify/features/windows_tools/ports.dart';

class _Child extends Fake implements Process {
  final done = Completer<int>();
  int kills = 0;
  @override
  int get pid => 42;
  @override
  Future<int> get exitCode => done.future;
  @override
  final stdin = IOSink(StreamController<List<int>>()..stream.listen((_) {}));
  @override
  Stream<List<int>> get stdout => Stream.value('unrelated log'.codeUnits);
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    kills++;
    if (!done.isCompleted) done.complete(1);
    return true;
  }
}

const config = '{"outbounds":[{"type":"socks","tag":"demo"}]}';
const port = 20810;
void main() {
  test('I03 native owner + SOCKS greeting, unrelated PID or service rejected', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    var ok = false;
    server.listen((client) async {
      final bytes = await client.expand<int>((v) => v).take(3).toList();
      expect(bytes, [5, 1, 0]);
      client.add(ok ? [5, 0] : [1, 2]);
      await client.close();
    });
    expect(await canBindLocalPort(server.port), isFalse);
    expect(ownsListener(server.port, pid), isTrue);
    final details = portReport(LocalPortMap(mixed: server.port), [], localListeners());
    expect(details, contains('Mixed · TCP ${server.port} · занят'));
    expect(details.join(), isNot(contains('PID')));
    expect(await localProxyReady(server.port, pid + 1), isFalse);
    expect(await localProxyReady(server.port, pid), isFalse);
    ok = true;
    expect(await localProxyReady(server.port, pid), isTrue);
  }, skip: !Platform.isWindows);
  test('I08 reserved and occupied ports never spawn or change other services', () async {
    var calls = 0;
    final pool = PortPool(
      spawn: () async {
        calls++;
        return _Child();
      },
      available: (_) async => false,
    );
    addTearDown(pool.dispose);
    const ports = LocalPortMap(mixed: port, clash: browserBridgePort);
    expect(ports.conflicts([port]).join(' '), contains('Mixed / Отдельный сервер'));
    expect(ports.conflicts([]).single, contains('Clash API / Мост браузера'));
    await pool.start(config, 'a', port, ports: ports);
    expect(pool.error, contains('Mixed'));
    await pool.start(config, 'b', browserBridgePort);
    expect(pool.error, contains('Мост браузера'));
    await pool.start(config, 'c', port + 1);
    expect(pool.error, contains('занят'));
    expect(calls, 0);
  });
  test('I04 cancellation before spawn resolves kills the late child', () async {
    final child = _Child();
    final pending = Completer<Process>();
    final called = Completer<void>();
    final pool = PortPool(
      available: (_) async => true,
      spawn: () {
        called.complete();
        return pending.future;
      },
    );
    addTearDown(pool.dispose);
    final task = pool.start(config, 'x', port);
    await called.future;
    expect(pool.pending, port);
    expect(pool.sessions, isEmpty);
    pool.stop(port);
    pending.complete(child);
    await task;
    expect(child.kills, 1);
    expect(pool.starting, isFalse);
    expect(pool.error, isNull);
  });
  test('I03 I04 only ready sessions published and session close kills all servers', () async {
    final first = _Child();
    final second = _Child();
    final children = [first, second];
    final waiting = Completer<void>();
    final response = Completer<bool>();
    final pool = PortPool(
      available: (_) async => true,
      spawn: () async => children.removeAt(0),
      ready: (p, id) async {
        if (p == port) return true;
        waiting.complete();
        return response.future;
      },
    );
    addTearDown(pool.dispose);
    await pool.start(config, 'first', port);
    expect(pool.sessions.keys, [port]);
    final task = pool.start(config, 'second', port + 1);
    await waiting.future;
    expect(pool.sessions.keys, [port]);
    pool.clear();
    response.complete(true);
    await task;
    expect(pool.sessions, isEmpty);
    expect(first.kills, 1);
    expect(second.kills, 1);
  });
  test('I04 failed startup, timeout and unexpected exit are not running', () async {
    for (final mode in ['exit', 'timeout', 'late']) {
      final child = _Child();
      final pool = PortPool(
        timeout: const Duration(milliseconds: 100),
        available: (_) async => true,
        spawn: () async => child,
        ready: (p, id) async {
          if (mode == 'exit') child.done.complete(3);
          return mode == 'late';
        },
      );
      await pool.start(config, 'x', port);
      if (mode == 'late') {
        expect(pool.sessions.keys, [port]);
        child.done.complete(4);
        await Future<void>.delayed(Duration.zero);
      }
      if (mode == 'timeout') expect(child.kills, 1);
      expect(pool.sessions, isEmpty);
      expect(pool.error, contains('$port'));
      pool.dispose();
    }
  });
}
