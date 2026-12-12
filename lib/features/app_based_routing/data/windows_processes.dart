import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

// WTS_PROCESS_INFOW from WtsApi32.h. WTS owns the strings until WTSFreeMemory.
final class _ProcessInfo extends Struct {
  @Uint32()
  external int session;
  @Uint32()
  external int id;
  external Pointer<Utf16> name;
  external Pointer<Void> sid;
}

/// Only return names in this desktop session, even when Hiddify runs elevated.
Future<List<String>> runningWindowsApps() => Isolate.run(_snapshot);

List<String> _snapshot() {
  final system = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final wts = DynamicLibrary.open('$system\\System32\\wtsapi32.dll');
  try {
    final enumerate = wts
        .lookupFunction<
          Int32 Function(IntPtr, Uint32, Uint32, Pointer<Pointer<_ProcessInfo>>, Pointer<Uint32>),
          int Function(int, int, int, Pointer<Pointer<_ProcessInfo>>, Pointer<Uint32>)
        >('WTSEnumerateProcessesW');
    final release = wts.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('WTSFreeMemory');
    return using((arena) {
      final rows = arena<Pointer<_ProcessInfo>>();
      final count = arena<Uint32>();
      if (enumerate(0, 0, 1, rows, count) == 0) throw const OSError('WTSEnumerateProcessesW failed');
      try {
        final processes = rows.value;
        final length = count.value;
        final current = pid;
        int? session;
        for (var i = 0; i < length; i++) {
          if (processes[i].id == current) {
            session = processes[i].session;
            break;
          }
        }
        if (session == null) throw const OSError('Current Windows session not found');
        return [
          for (var i = 0; i < length; i++)
            if (processes[i].session == session && processes[i].name != nullptr) processes[i].name.toDartString(),
        ];
      } finally {
        release(rows.value.cast());
      }
    });
  } finally {
    wts.close();
  }
}
