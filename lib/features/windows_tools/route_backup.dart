import 'dart:convert';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/control.dart' show loadRoute, routeSlots;

const legacySlot = 'routing-backup-v1';
const manualSlot = 'routing-backup-manual-v2';
const upgradeSlot = 'routing-backup-upgrade-v2';
const backupNames = {
  'windows-route-presets': 'маршруты',
  'windows-app-routing-sets': 'наборы программ',
  'windows-vpn-at-login-apps': 'вход в Windows',
  'windows-shortcuts': 'горячие клавиши',
  'windows-accent': 'цвет',
  'windows-podkop': 'Podkop',
  'windows-game': 'автовыбор сервера',
  'windows-backup': 'смена сервера при сбое',
  'windows-trackers': 'фильтры',
  'windows-launch-apps': 'автоподключение',
  'windows-auto-site-scan': 'автопроверка сайтов',
  'windows-release-check': 'проверка обновлений',
  'windows-app-routing': 'программы и сайты',
};
const autoKeys = {
  'windows-vpn-at-login-apps',
  'windows-game',
  'windows-backup',
  'windows-launch-apps',
  'windows-auto-site-scan',
  'windows-release-check',
};

Map<String, Object> routingBackup(Object? Function(String) get) {
  final saved = <String, Object>{};
  for (final key in backupNames.keys) {
    final value = get(key);
    if (value is String || value is int || value is bool) saved[key] = value!;
  }
  return saved;
}

class RestoreFailure implements Exception {
  const RestoreFailure(this.rolledBack);
  final bool rolledBack;
}

class RouteBackup {
  RouteBackup._(this.date, this.values);
  final DateTime date;
  final Map<String, Object?> values;
  static String capture(Object? Function(String) get) {
    final raw = jsonEncode({
      'schema': 2,
      'date': DateTime.now().toUtc().toIso8601String(),
      'values': {for (final key in backupNames.keys) key: get(key)},
    });
    RouteBackup.parse(raw);
    return raw;
  }

  factory RouteBackup.parse(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['date'] is! String || decoded['values'] is! Map) throw const FormatException();
    final legacy = !decoded.containsKey('schema');
    if (!legacy && decoded['schema'] != 2) throw const FormatException();
    final date = DateTime.parse(decoded['date'] as String);
    final data = decoded['values'] as Map;
    final values = <String, Object?>{};
    for (final e in data.entries) {
      final key = e.key;
      if (key is! String || !backupNames.containsKey(key)) throw const FormatException();
      if (e.value == null && legacy) throw const FormatException();
      if (e.value != null && !valid(key, e.value)) throw const FormatException();
      values[key] = e.value;
    }
    return RouteBackup._(date, Map.unmodifiable(values));
  }

  static bool apps(Object? names) =>
      names is List && names.every((n) => n is String && WindowsAppRouting.isExecutable(n));
  static bool valid(String key, Object? value) {
    switch (key) {
      case 'windows-accent':
        return value is int && value >= 0 && value <= 0xffffffff;
      case 'windows-shortcuts':
        return value is String && RegExp(r'^[A-Z]{2}$').hasMatch(value) && value[0] != value[1];
      case 'windows-launch-apps':
        return value is String && (value.isEmpty || apps(value.split('\n')));
      case 'windows-vpn-at-login-apps':
        return value is String && apps(jsonDecode(value));
      case 'windows-app-routing':
        return value is String && WindowsAppRouting.tryDecode(value) != null;
      case 'windows-route-presets':
      case 'windows-app-routing-sets':
        if (value is! String) return false;
        final map = jsonDecode(value);
        if (map is! Map) return false;
        final names = <String>{};
        for (final entry in map.entries) {
          final name = entry.key;
          if (name is! String || name.trim().isEmpty || !names.add(name.trim().toLowerCase())) return false;
          if (key == 'windows-route-presets') {
            if (!routeSlots.contains(name) || entry.value is! String) return false;
            loadRoute(entry.value as String, const WindowsAppRouting());
          } else if (!apps(entry.value) || (entry.value as List).isEmpty) {
            return false;
          }
        }
        return true;
      default:
        return value is bool;
    }
  }

  Future<Set<String>> apply(
    Object? Function(String) get,
    Future<bool> Function(String, Object?) write, {
    bool allowNetwork = false,
  }) async {
    final before = <String, Object?>{};
    try {
      for (final key in backupNames.keys) {
        if (!values.containsKey(key) || !allowNetwork && autoKeys.contains(key)) continue;
        final old = get(key);
        if (old == values[key]) continue;
        before[key] = old;
        if (!await write(key, values[key]) || get(key) != values[key]) throw const RestoreFailure(false);
      }
    } catch (_) {
      var ok = true;
      for (final key in before.keys.toList().reversed) {
        try {
          if (!await write(key, before[key]) || get(key) != before[key]) ok = false;
        } catch (_) {
          ok = false;
        }
      }
      throw RestoreFailure(ok);
    }
    return before.keys.toSet();
  }
}
