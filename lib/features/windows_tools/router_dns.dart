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

  static String? macGateway(String routes, String dns) {
    for (final line in routes.split('\n')) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length < 4 ||
          fields[0] != 'default' ||
          !privateGateway(fields[1]) ||
          !RegExp(r'^en\d+$').hasMatch(fields[3])) {
        continue;
      }
      for (final resolver in dns.split(RegExp(r'resolver #\d+'))) {
        if (!resolver.contains('(${fields[3]})')) continue;
        final servers = RegExp(r'nameserver\[\d+\]\s*:\s*([^\s]+)').allMatches(resolver);
        if (servers.any((m) => m[1] == fields[1])) return fields[1];
      }
      return null;
    }
    return null;
  }

  static Future<String?> discover() async {
    if (Platform.isMacOS) {
      try {
        final data = await Future.wait([
          Process.run('/usr/sbin/netstat', ['-rn', '-f', 'inet']),
          Process.run('/usr/sbin/scutil', ['--dns']),
        ]).timeout(const Duration(seconds: 8));
        if (data.any((r) => r.exitCode != 0)) return null;
        return macGateway(data.first.stdout as String, data.last.stdout as String);
      } on ProcessException {
        return null;
      } on TimeoutException {
        return null;
      }
    }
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

  static Future<SingboxConfigOption> resolve(
    SingboxConfigOption config, {
    Future<String?> Function() lookup = discover,
  }) async {
    final rules = config.routeRule['rules'];
    if (!Platform.isWindows && !Platform.isMacOS) return config;
    if (!config.enableTun && !(Platform.isMacOS && config.setSystemProxy)) return config;
    final selected = rules is List && rules.whereType<Map>().any((r) => r['name'] == ruleName && r['enabled'] == true);
    // Standard and exclusion modes have no direct catch-all or FakeIP rule.
    // Keep their outbound policy intact while using Podkop for direct lookups.
    if (!selected && !(Platform.isMacOS && config.macRouterDns)) return config;
    final gateway = await lookup();
    if (gateway == null) {
      throw StateError(
        'Podkop: не найден роутер с DNS на активном адаптере. Проверьте сеть или отключите режим Podkop в панели VPN.',
      );
    }
    return config.copyWith(directDnsAddress: 'udp://$gateway', enableFakeDns: false);
  }
}
