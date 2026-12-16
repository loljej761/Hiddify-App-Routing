import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/hiddifycore/core_interface/core_interface.dart';
import 'package:hiddify/hiddifycore/generated/v2/hcore/hcore_service.pbgrpc.dart';
import 'package:hiddify/hiddifycore/hiddify_core_service.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class _Client implements CoreClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Managed extends CoreInterface {
  _Managed(this.answer);
  final bool answer;
  int reloads = 0;
  @override
  CoreClient get bgClient => _Client();
  @override
  Future<bool?> reloadManaged(String path, String name, bool disableMemoryLimit) async {
    reloads++;
    return answer;
  }
}

class _Service extends HiddifyCoreService {
  _Service(super.ref, this.fake);
  final _Managed fake;
  @override
  CoreInterface get core => fake;
  int restarts = 0;
  @override
  Future<void> startListeningLogs(String key, CoreClient cc) async {}
  @override
  TaskEither<String, Unit> restart(String path, String name, bool disableMemoryLimit) {
    restarts++;
    return TaskEither.right(unit);
  }
}

void main() {
  test('release only matching direct sockets and never close all connections', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final deleted = <String>[];
    server.listen((request) async {
      final reply = request.response;
      if (request.method == 'GET') {
        reply.write(
          jsonEncode({
            'connections': [
              for (final id in ['one', 'one', 'two', '../all', '', 'vpn', 'game', 'other'])
                {
                  'id': id,
                  'chains': [if (id == 'vpn') 'proxy' else 'direct'],
                  'metadata': {
                    'host': id == 'other' ? 'other.org' : 'example.org',
                    'processPath': id == 'game' ? 'game.exe' : 'Chrome.exe',
                  },
                },
            ],
          }),
        );
      } else {
        deleted.add(request.uri.path);
        reply.statusCode = 204;
      }
      await reply.close();
    });
    final count = await DesktopTraffic.releaseDirectSockets(
      server.port,
      (app, host) => app == 'chrome.exe' && host == 'example.org',
    );
    expect(count, 2);
    expect(deleted, ['/connections/one', '/connections/two']);
  });
  for (final accepted in [false, true]) {
    test('Windows site rules never stop or restart a live VPN, accepted=$accepted', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final core = _Managed(accepted);
      final service = container.read(Provider((ref) => _Service(ref, core)));
      final response = await service.reload('synthetic', 'test', false, allowRestart: false).run();
      expect(response.isRight(), accepted);
      expect(core.reloads, 1);
      expect(service.restarts, 0);
    });
  }
}
