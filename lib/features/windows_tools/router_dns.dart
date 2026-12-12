import 'dart:async';
import 'dart:io';
import 'package:hiddify/singbox/model/singbox_config_option.dart';
import 'package:path/path.dart' as p;

/// Only consider the DNS gateway on the preferred physical interface.
/// Never persist a LAN address across changes of network.
class RouterDns {
  static const ruleName = 'Windows · Podkop';
  static const _query = r'''
$ids = @(Get-NetAdapter -Physical | Where-Object Status -eq 'Up' | Select-Object -ExpandProperty ifIndex)
$route = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' | Where-Object { $ids -contains $_.InterfaceIndex } | Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
if ($route) {
  $servers = (Get-DnsClientServerAddress -AddressFamily IPv4 -InterfaceIndex $route.InterfaceIndex).ServerAddresses
  if ($servers -contains $route.NextHop) { Write-Output $route.NextHop }
}
''';

  static bool privateGateway(String value) {
    final address = InternetAddress.tryParse(value);
    if (address == null || address.type != InternetAddressType.IPv4 || address.address != value) return false;
    final b = address.rawAddress;
    return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168);
  }

  static Future<String?> discover() async {
    if (!Platform.isWindows) return null;
    final shell = p.join(
      Platform.environment['SystemRoot'] ?? r'C:\Windows',
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    );
    try {
      final result = await Process.run(shell, [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        _query,
      ]).timeout(const Duration(seconds: 8));
      final value = (result.stdout as String).trim();
      if (result.exitCode == 0 && privateGateway(value)) return value;
    } on ProcessException {
      return null;
    } on TimeoutException {
      return null;
    }
    return null;
  }

  static Future<SingboxConfigOption> resolve(SingboxConfigOption config) async {
    final rules = config.routeRule['rules'];
    if (!Platform.isWindows ||
        !config.enableTun ||
        rules is! List ||
        !rules.whereType<Map>().any((r) => r['name'] == ruleName && r['enabled'] == true)) {
      return config;
    }
    final gateway = await discover();
    if (gateway == null) {
      throw StateError(
        'Podkop: не найден роутер с DNS на активном адаптере. Проверьте сеть или отключите режим Podkop в панели VPN.',
      );
    }
    return config.copyWith(directDnsAddress: 'udp://$gateway', enableFakeDns: false);
  }
}
