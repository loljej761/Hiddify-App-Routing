import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:hiddify/features/windows_tools/control.dart' show systemTool;

enum EchoTarget {
  cloudflare('1.1.1.1'),
  google('8.8.8.8'),
  loopback('127.0.0.1');

  const EchoTarget(this.address);
  final String address;
}

enum EchoState { ok, partial, silent, denied, noRoute, unreachable, failed }

class EchoReport {
  const EchoReport(this.target, this.state, this.attempts, this.times);
  final EchoTarget target;
  final EchoState state;
  final int attempts;
  final List<int> times;
  int? get loss =>
      state == EchoState.ok || state == EchoState.partial ? ((attempts - times.length) * 100 / attempts).round() : null;
  String get route => target == EchoTarget.loopback ? 'Локальная проверка' : 'Системный маршрут';
  String get summary {
    final text = switch (state) {
      EchoState.denied => 'Нет прав на отправку ICMP',
      EchoState.noRoute => 'Сеть или маршрут недоступны',
      EchoState.unreachable => 'Узел недоступен',
      EchoState.silent => 'Нет ответа. Возможна фильтрация ICMP',
      EchoState.failed => 'Не удалось измерить задержку',
      EchoState.ok || EchoState.partial =>
        '≈ ${(times.reduce((a, b) => a + b) / times.length).round()} мс · ответов ${times.length} из $attempts · потери $loss%',
    };
    return '$route · ${target.address} · $text';
  }

  factory EchoReport.decode(EchoTarget target, String data) {
    final rows = jsonDecode(data);
    if (rows is! List || rows.isEmpty || rows.length > 6) throw const FormatException();
    final times = <int>[];
    for (final row in rows) {
      if (row is! Map || row['code'] is! int) throw const FormatException();
      final problem = switch (row['code']) {
        0 || 11010 => null,
        5 || 10013 => EchoState.denied,
        1231 || 10050 || 10051 || 11002 || 11012 => EchoState.noRoute,
        1232 || 10065 || 11003 => EchoState.unreachable,
        _ => EchoState.failed,
      };
      if (problem != null) return EchoReport(target, problem, rows.length, times);
      if (row['code'] == 0) {
        final ms = row['ms'];
        if (ms is! int || ms < 0) throw const FormatException();
        times.add(ms);
      }
    }
    if (rows.length != 6) throw const FormatException();
    return EchoReport(
      target,
      times.isEmpty
          ? EchoState.silent
          : times.length == 6
          ? EchoState.ok
          : EchoState.partial,
      rows.length,
      times,
    );
  }
}

Future<EchoReport> measureEcho(EchoTarget target) async {
  const script = r'''
$ErrorActionPreference='Stop'
$ping=New-Object System.Net.NetworkInformation.Ping
try {
 $rows=@()
 for($i=0;$i -lt 6;$i++){
  try {
   $reply=$ping.Send([IPAddress]::Parse('DESTINATION'),1300)
   $code=[int]$reply.Status
   $ms=$reply.RoundtripTime
  } catch {
   $err=$_.Exception.GetBaseException()
   $code=if($err -is [UnauthorizedAccessException]){5}elseif($err -is [ComponentModel.Win32Exception]){$err.NativeErrorCode}else{-1}
   $ms=0
  }
  $rows+=@{code=$code;ms=$ms}
  if($code -notin @(0,11010)){break}
  if($i -lt 5){Start-Sleep -Milliseconds 250}
 }
 ConvertTo-Json -InputObject $rows -Compress
}finally{$ping.Dispose()}
''';
  try {
    final proc = await Process.start(systemTool(r'WindowsPowerShell\v1.0\powershell.exe'), [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      script.replaceFirst('DESTINATION', target.address),
    ]);
    final output = proc.stdout.transform(utf8.decoder).join();
    unawaited(proc.stderr.drain<void>());
    final code = await proc.exitCode.timeout(
      const Duration(seconds: 14),
      onTimeout: () {
        proc.kill();
        return -1;
      },
    );
    if (code == 0) return EchoReport.decode(target, await output);
  } catch (_) {
    return EchoReport(target, EchoState.failed, 0, const []);
  }
  return EchoReport(target, EchoState.failed, 0, const []);
}
