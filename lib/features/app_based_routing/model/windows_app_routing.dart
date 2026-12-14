import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/windows_tools/router_dns.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

enum WindowsAppRoutingMode { standard, selected, sites, except }

class WindowsAppRouting {
  const WindowsAppRouting({
    this.mode = WindowsAppRoutingMode.standard,
    this.selected = const [],
    this.pinned = const [],
    this.targets = const [],
    this.savedSites = const [],
    this.directSites = const [],
  });

  final WindowsAppRoutingMode mode;
  final List<String> selected;
  final List<String> pinned;
  final List<String> targets;
  final List<String> savedSites;
  final List<String> directSites;
  int get exceptionCount => excluding ? targets.length + directSites.length : 0;
  WindowsAppRouting exceptSites(List<String> names) {
    final apps = excluding ? targets : const <String>[];
    return WindowsAppRouting(
      mode: apps.isEmpty && names.isEmpty ? WindowsAppRoutingMode.standard : WindowsAppRoutingMode.except,
      selected: selected,
      pinned: pinned,
      targets: apps,
      savedSites: sites,
      directSites: names,
    );
  }

  List<String> get sites => bySite ? targets : savedSites;
  bool get combined => isSelective && bySite;
  bool get custom => mode != WindowsAppRoutingMode.standard;
  bool get bySite => mode == WindowsAppRoutingMode.sites || (isSelective && targets.isNotEmpty);
  bool get excluding => mode == WindowsAppRoutingMode.except;

  WindowsAppRouting scope(WindowsAppRoutingMode next, List<String> entries) {
    if (next == WindowsAppRoutingMode.sites) {
      if (entries.isEmpty) throw ArgumentError('Empty domain list');
      final keepApps = isSelective && selected.isNotEmpty;
      return WindowsAppRouting(
        mode: keepApps ? WindowsAppRoutingMode.selected : WindowsAppRoutingMode.sites,
        selected: selected,
        pinned: pinned,
        targets: entries,
        directSites: directSites,
        savedSites: entries,
      );
    }
    return WindowsAppRouting(
      mode: next,
      selected: selected,
      pinned: pinned,
      targets: entries,
      directSites: directSites,
      savedSites: sites,
    );
  }

  WindowsAppRouting pauseSites() => combined
      ? WindowsAppRouting(mode: mode, selected: selected, pinned: pinned, directSites: directSites, savedSites: sites)
      : bySite
      ? withMode(WindowsAppRoutingMode.standard)
      : this;

  static List<String> domains(String text) {
    final result = <String>{};
    for (final item in text.split(RegExp(r'[\s,;]+')).where((s) => s.isNotEmpty)) {
      final name = item.toLowerCase().replaceFirst(RegExp(r'^\*\.'), '').replaceFirst(RegExp(r'\.$'), '');
      if (name.length > 253 ||
          !name.contains('.') ||
          int.tryParse(name.split('.').last) != null ||
          name.split('.').any((part) => !RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(part))) {
        throw FormatException(item);
      }
      result.add(name);
    }
    return result.toList();
  }

  bool get isSelective => mode == WindowsAppRoutingMode.selected;
  bool get needsSelection => isSelective && !bySite && selected.isEmpty;

  // The core matches executable names. Never save a full path from the file picker.
  static final _executable = RegExp(r'^[^<>:"/\\|?*\x00-\x1f]+\.exe$', caseSensitive: false);
  static bool isExecutable(String name) => name.length <= 255 && _executable.hasMatch(name);

  static List<String> uniqueApps(Iterable<String> apps) {
    final seen = <String>{};
    return [
      for (final name in apps)
        if (isExecutable(name) && seen.add(name.toLowerCase())) name,
    ];
  }

  static List<String> _readApps(Object? data) => data is List ? uniqueApps(data.whereType<String>()) : const [];

  List<String> favorites(List<String> login) => uniqueApps([...pinned, ...selected, ...login]);

  WindowsAppRouting addFavorites(Iterable<String> apps) => WindowsAppRouting(
    mode: mode,
    targets: targets,
    directSites: directSites,
    savedSites: sites,
    selected: selected,
    pinned: uniqueApps([...pinned, ...apps]),
  );

  WindowsAppRouting useApps(Iterable<String> apps) {
    final names = uniqueApps(apps);
    if (names.isEmpty) throw ArgumentError('Choose at least one executable');
    return WindowsAppRouting(
      mode: WindowsAppRoutingMode.selected,
      selected: names,
      targets: bySite ? targets : const [],
      directSites: directSites,
      savedSites: sites,
      pinned: uniqueApps([...pinned, ...names]),
    );
  }

  // Editing or deleting a saved set must never apply a route or start the VPN.
  static final savedSets = PreferencesNotifier.create<Map<String, List<String>>, String>(
    'windows-app-routing-sets',
    const {},
    mapTo: jsonEncode,
    mapFrom: decodeSets,
  );

  static Map<String, List<String>> decodeSets(String data) {
    final decoded = jsonDecode(data) as Map<String, dynamic>;
    final result = <String, List<String>>{};
    final seen = <String>{};
    for (final entry in decoded.entries) {
      final name = entry.key.trim();
      final apps = _readApps(entry.value);
      if (name.isNotEmpty && apps.isNotEmpty && seen.add(name.toLowerCase())) result[name] = apps;
    }
    return result;
  }

  static final startupApps = PreferencesNotifier.create<List<String>, String>(
    'windows-vpn-at-login-apps',
    const [],
    mapFrom: (json) => _readApps(jsonDecode(json)),
    mapTo: jsonEncode,
  );

  WindowsAppRouting forLogin(List<String> apps) => WindowsAppRouting(
    mode: WindowsAppRoutingMode.selected,
    selected: apps,
    pinned: pinned,
    targets: bySite ? targets : const [],
    directSites: directSites,
    savedSites: sites,
  );

  static final preferences = PreferencesNotifier.create<WindowsAppRouting, String>(
    'windows-app-routing',
    const WindowsAppRouting(),
    mapFrom: WindowsAppRouting.decode,
    mapTo: (value) => jsonEncode({
      'mode': value.mode.name,
      'selected': value.selected,
      'pinned': value.pinned,
      'targets': value.targets,
      'sites': value.sites,
      'directSites': value.directSites,
    }),
  );

  factory WindowsAppRouting.decode(String data) {
    final json = jsonDecode(data) as Map<String, dynamic>;
    return WindowsAppRouting(
      mode:
          WindowsAppRoutingMode.values.where((e) => e.name == json['mode']).firstOrNull ??
          WindowsAppRoutingMode.selected,
      directSites: domains((json['directSites'] as List?)?.whereType<String>().join(' ') ?? ''),
      savedSites: (json['sites'] as List?)?.whereType<String>().toList() ?? const [],
      targets: (json['targets'] as List?)?.whereType<String>().toList() ?? const [],
      selected: _readApps(json['selected']),
      pinned: _readApps(json['pinned']),
    );
  }

  bool isSelected(String name) => selected.any((entry) => entry.toLowerCase() == name.toLowerCase());

  bool isPinned(String name) => pinned.any((entry) => entry.toLowerCase() == name.toLowerCase());

  WindowsAppRouting withMode(WindowsAppRoutingMode value) =>
      WindowsAppRouting(mode: value, selected: selected, pinned: pinned, directSites: directSites, savedSites: sites);

  WindowsAppRouting select(String name, bool enabled) {
    final names = _update(selected, name, enabled);
    return WindowsAppRouting(
      mode: combined && names.isEmpty ? WindowsAppRoutingMode.sites : mode,
      targets: targets,
      directSites: directSites,
      savedSites: sites,
      selected: names,
      pinned: pinned,
    );
  }

  WindowsAppRouting pinIfNeeded(String name) => isPinned(name) ? this : pin(name);

  WindowsAppRouting pin(String name) => WindowsAppRouting(
    mode: mode,
    targets: targets,
    directSites: directSites,
    savedSites: sites,
    selected: selected,
    pinned: _update(pinned, name, !isPinned(name)),
  );

  static List<String> _update(List<String> list, String name, bool include) => [
    for (final entry in list)
      if (entry.toLowerCase() != name.toLowerCase()) entry,
    if (include) name,
  ];

  static const _proxyRuleName = 'Windows · VPN apps';
  static const _directTcpRuleName = 'Windows · direct TCP';

  static bool routeChanged(Map<String, dynamic> before, Map<String, dynamic> after) {
    Set<String>? selected(Map<String, dynamic> json) {
      final rules = (RouteRule()..mergeFromProto3Json(json)).rules;
      bool desktop(Rule rule) => rule.name.startsWith('Windows · ') || rule.name.startsWith('macOS · ');
      if (!rules.any(desktop)) return null;
      return {
        for (final rule in rules)
          // Unlike the UI search, sing-box compares executable basenames exactly.
          if (desktop(rule)) jsonEncode(rule.toProto3Json()),
      };
    }

    return !setEquals(selected(before), selected(after));
  }

  List<Rule> effectiveRules(List<Rule> usualRules, {bool podkop = false, bool macOS = false}) {
    if (mode == WindowsAppRoutingMode.standard) return usualRules;

    final rules = [
      for (final rule in usualRules)
        if (rule.enabled && (rule.name == 'builtin:bypassLan' || rule.outbound == Outbound.block)) rule.deepCopy(),
      if (macOS && selected.isNotEmpty)
        Rule(
          name: "macOS · apps",
          enabled: true,
          outbound: excluding ? Outbound.direct : Outbound.proxy,
          processPaths: selected,
        ),
      if (macOS && targets.isNotEmpty)
        Rule(
          name: "macOS · sites",
          enabled: true,
          outbound: excluding ? Outbound.direct : Outbound.proxy,
          domainSuffixes: targets,
        ),
      if (!macOS && excluding && directSites.isNotEmpty)
        Rule(name: 'Windows · direct sites', enabled: true, outbound: Outbound.direct, domainSuffixes: directSites),
      if (!macOS && excluding && targets.isNotEmpty)
        Rule(name: 'Windows · exceptions', enabled: true, outbound: Outbound.direct, processNames: targets)
      else if (!macOS && bySite)
        Rule(name: 'Windows · sites', enabled: true, outbound: Outbound.proxy, domainSuffixes: targets),
      if (!macOS && isSelective && selected.isNotEmpty)
        Rule(name: _proxyRuleName, enabled: true, outbound: Outbound.proxy, processNames: selected),
      if (podkop && !excluding)
        Rule(name: RouterDns.ruleName, enabled: true, outbound: Outbound.direct, ipCidrs: ['198.18.0.0/15']),
      // The core discards unconditional rules. Match DNS names separately and cover IP-only
      // traffic via the two supported transport networks.
      if (!excluding)
        Rule(
          name: 'Windows · direct DNS and domain traffic',
          enabled: true,
          outbound: Outbound.direct,
          domainRegexes: ['.'],
        ),
      if (!excluding) Rule(name: _directTcpRuleName, enabled: true, outbound: Outbound.direct, network: Network.tcp),
      if (!excluding)
        Rule(name: 'Windows · direct UDP', enabled: true, outbound: Outbound.direct, network: Network.udp),
    ];
    for (final (index, rule) in rules.indexed) {
      rule.listOrder = index;
    }
    return rules;
  }
}
