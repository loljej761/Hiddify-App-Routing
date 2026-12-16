import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win;

enum WifiStatus {
  connected('Имя сети получено'),
  offline('Нет подключения к Wi-Fi'),
  ambiguous('Подключено несколько сетей. Автоподключение приостановлено.'),
  denied('Windows запретила доступ к Wi-Fi. Проверьте разрешение на определение местоположения.'),
  unavailable('Не удалось определить сеть. Повторим проверку автоматически.');

  const WifiStatus(this.message);
  final String message;
}

// Only the status crosses into the UI. Never log adapter data or raw SSIDs.
class WifiReading {
  const WifiReading._(this.status, [this._name]);
  final WifiStatus status;
  final String? _name;
  static const unavailable = WifiReading._(WifiStatus.unavailable);
  factory WifiReading.failure(int code) =>
      code == win.ERROR_ACCESS_DENIED ? const WifiReading._(WifiStatus.denied) : unavailable;

  factory WifiReading.fromAdapters(Iterable<List<int>> connected) {
    final networks = <String>{};
    for (final bytes in connected) {
      if (bytes.isEmpty || bytes.length > 32) return unavailable;
      try {
        final name = utf8.decode(bytes);
        if (name.trim().isEmpty ||
            name.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
            utf8.encode(name).length != bytes.length) {
          return unavailable;
        }
        networks.add(name);
      } on FormatException {
        return unavailable;
      }
    }
    if (networks.isEmpty) return const WifiReading._(WifiStatus.offline);
    if (networks.length > 1) return const WifiReading._(WifiStatus.ambiguous);
    return WifiReading._(WifiStatus.connected, networks.single);
  }
}

class WifiEvents {
  String? _last;
  bool update(WifiReading reading, List<String> trusted) {
    if (reading.status == WifiStatus.offline) _last = null;
    final name = reading._name;
    if (name == null || name == _last) return false;
    _last = name;
    return !trusted.contains(name);
  }
}

List<String> trustedNetworks(String input) =>
    input.split(RegExp(r'\r?\n')).where((v) => v.trim().isNotEmpty).toSet().toList();

final _windowsWifi = WifiProbe(() => Isolate.run(_snapshot));
Future<WifiReading> readWindowsWifi() => _windowsWifi.read();

class WifiProbe {
  WifiProbe(this.query);
  final Future<WifiReading> Function() query;
  bool _busy = false;

  Future<WifiReading> read() async {
    // Do not share a late native response with a later poll or start overlapping calls.
    if (_busy) return WifiReading.unavailable;
    _busy = true;
    try {
      return await Future.sync(query)
          .whenComplete(() {
            _busy = false;
          })
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      return WifiReading.unavailable;
    }
  }
}

WifiReading _snapshot() => using((arena) {
  final handle = arena<IntPtr>();
  final opened = win.WlanOpenHandle(2, nullptr, arena<Uint32>(), handle);
  if (opened != 0) return WifiReading.failure(opened);
  try {
    final list = arena<Pointer<win.WLAN_INTERFACE_INFO_LIST>>();
    final result = win.WlanEnumInterfaces(handle.value, nullptr, list);
    if (result != 0) return WifiReading.failure(result);
    if (list.value == nullptr) return WifiReading.unavailable;
    try {
      final interfaces = list.value.ref;
      final names = <List<int>>[];
      for (var i = 0; i < interfaces.dwNumberOfItems; i++) {
        final adapter = interfaces.InterfaceInfo[i];
        if (adapter.isState == win.wlan_interface_state_disconnected) continue;
        if (adapter.isState != win.wlan_interface_state_connected) return WifiReading.unavailable;
        final guid = arena<win.GUID>()..ref = adapter.InterfaceGuid;
        final size = arena<Uint32>();
        final data = arena<Pointer<Void>>();
        final error = win.WlanQueryInterface(
          handle.value,
          guid,
          win.wlan_intf_opcode_current_connection,
          nullptr,
          size,
          data.cast(),
          nullptr,
        );
        if (error != 0) return WifiReading.failure(error);
        if (data.value == nullptr) return WifiReading.unavailable;
        try {
          if (size.value < sizeOf<win.WLAN_CONNECTION_ATTRIBUTES>()) return WifiReading.unavailable;
          final info = data.value.cast<win.WLAN_CONNECTION_ATTRIBUTES>().ref;
          if (info.isState != win.wlan_interface_state_connected) return WifiReading.unavailable;
          final id = info.wlanAssociationAttributes.dot11Ssid;
          if (id.uSSIDLength > 32) return WifiReading.unavailable;
          names.add([for (var j = 0; j < id.uSSIDLength; j++) id.ucSSID[j]]);
        } finally {
          win.WlanFreeMemory(data.value);
        }
      }
      return WifiReading.fromAdapters(names);
    } finally {
      win.WlanFreeMemory(list.value);
    }
  } finally {
    win.WlanCloseHandle(handle.value, nullptr);
  }
});
