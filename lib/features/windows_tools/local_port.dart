import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

const browserBridgePort = 39761;

class LocalPortMap {
  const LocalPortMap({this.mixed, this.clash});
  final int? mixed;
  final int? clash;
  List<String> uses(int port) => [
    if (port == mixed) 'Mixed',
    if (port == clash) 'Clash API',
    if (port == browserBridgePort) 'Мост браузера',
  ];
  Iterable<String> conflicts(Iterable<int> servers) sync* {
    final active = servers.toSet();
    for (final port in {mixed, clash, browserBridgePort, ...active}.whereType<int>()) {
      final labels = [...uses(port), if (active.contains(port)) 'Отдельный сервер'];
      if (labels.length > 1) yield 'Порт $port · конфликт · ${labels.join(' / ')}';
    }
  }
}

Future<bool> canBindLocalPort(int port) async {
  ServerSocket? tcp;
  RawDatagramSocket? udp;
  try {
    tcp = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    udp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, port, reuseAddress: false);
    return true;
  } on SocketException {
    return false;
  } finally {
    udp?.close();
    await tcp?.close();
  }
}

// GetExtendedTcpTable, AF_INET, TCP_TABLE_OWNER_PID_LISTENER.
// MIB_TCPROW_OWNER_PID has six DWORD fields. Only the local port is network byte order here.
final _table = DynamicLibrary.open('${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\iphlpapi.dll')
    .lookupFunction<
      Uint32 Function(Pointer<Uint32>, Pointer<Uint32>, Int32, Uint32, Int32, Uint32),
      int Function(Pointer<Uint32>, Pointer<Uint32>, int, int, int, int)
    >('GetExtendedTcpTable');

typedef Listener = ({int port, int pid, bool loopback});
List<Listener> localListeners() => using((arena) {
  final listeners = <Listener>[];
  final size = arena<Uint32>();
  if (_table(nullptr, size, 0, 2, 3, 0) != 122) throw const OSError('TCP table unavailable');
  for (var attempt = 0; attempt < 3; attempt++) {
    final capacity = size.value;
    if (capacity < 4 || capacity > 8 * 1024 * 1024) throw const OSError('TCP table unavailable');
    final rows = arena<Uint32>((capacity + 3) ~/ 4);
    final result = _table(rows, size, 0, 2, 3, 0);
    if (result == 122) continue;
    if (result != 0 || rows[0] > (capacity - 4) ~/ 24) throw const OSError('TCP table unavailable');
    for (var i = 0; i < rows[0]; i++) {
      final base = 1 + i * 6;
      final address = rows[base + 1];
      if (address != 0 && address != 0x0100007f) continue;
      final raw = rows[base + 2];
      listeners.add((port: ((raw & 255) << 8) | ((raw >> 8) & 255), pid: rows[base + 5], loopback: address != 0));
    }
    return listeners;
  }
  throw const OSError('TCP table unavailable');
});
bool ownsListener(int port, int pid) => localListeners().any((l) => l.loopback && l.port == port && l.pid == pid);

List<String> portReport(LocalPortMap map, Iterable<int> servers, List<Listener> listeners) {
  final separate = servers.toSet();
  return [
    for (final port in {map.mixed, map.clash, browserBridgePort, ...separate}.whereType<int>())
      '${[...map.uses(port), if (separate.contains(port)) "Отдельный сервер"].join(" / ")} · TCP $port · ${listeners.any((entry) => entry.port == port) ? "занят" : "нет слушателя"}',
  ];
}

Future<bool> localProxyReady(int port, int pid) async {
  if (!ownsListener(port, pid)) return false;
  Socket? client;
  try {
    client = await Socket.connect(InternetAddress.loopbackIPv4, port, timeout: const Duration(milliseconds: 400));
    client.add([5, 1, 0]);
    final reply = await client
        .expand<int>((chunk) => chunk)
        .take(2)
        .toList()
        .timeout(const Duration(milliseconds: 500));
    return reply.length == 2 && reply[0] == 5 && reply[1] == 0 && ownsListener(port, pid);
  } on SocketException {
    return false;
  } on TimeoutException {
    return false;
  } finally {
    client?.destroy();
  }
}
