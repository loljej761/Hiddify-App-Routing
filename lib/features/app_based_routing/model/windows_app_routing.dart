import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/windows_tools/router_dns.dart';
import 'package:hiddify/features/windows_tools/site_groups.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

enum WindowsAppRoutingMode { standard, selected, sites, except }

class WindowsAppRouting {
  const WindowsAppRouting({
    this.mode = WindowsAppRoutingMode.standard,
    this.selected = const [],
    this.pinned = const [],
    this.groupedSites = const [],
    this.linkedSites = const {},
    List<String> targets = const [],
    this.savedSites = const [],
    this.directSites = const [],
    List<String> savedDirectApps = const [],
  }) : directApps = mode == WindowsAppRoutingMode.except ? targets : savedDirectApps,
       activeVpnSites = mode == WindowsAppRoutingMode.sites || mode == WindowsAppRoutingMode.selected
           ? targets
           : const [];

  final WindowsAppRoutingMode mode;
  final List<String> selected;
  final List<String> pinned;
  final List<String> groupedSites;
  final Map<String, List<String>> linkedSites;
  List<String> get vpnDomains => groupRoutes(activeVpnSites, groupedSites, directSites, linked: linkedSites);
  final List<String> activeVpnSites;
  // Compatibility view for legacy records and the existing desktop adapter.
  List<String> get targets => excluding ? directApps : activeVpnSites;
  final List<String> savedSites;
  final List<String> directSites;
  final List<String> directApps;
  List<String> get activeExceptions => excluding ? [...directApps, ...directSites] : const [];
  int get exceptionCount => activeExceptions.length;
  // The only boundary that converts saved Windows lists into active rules.
  WindowsAppRouting _transition(
    WindowsAppRoutingMode requested, {
    List<String>? apps,
    List<String>? vpn,
    List<String>? bypass,
    List<String>? domainsDirect,
    bool? enableSites,
    Iterable<String>? grouped,
    Map<String, List<String>>? linked,
  }) {
    final chosen = apps ?? selected;
    final saved = vpn ?? sites;
    final excluded = bypass ?? directApps;
    final direct = domainsDirect ?? directSites;
    final includeSites = enableSites ?? bySite;
    final next = switch (requested) {
      WindowsAppRoutingMode.selected when chosen.isEmpty =>
        includeSites && saved.isNotEmpty ? WindowsAppRoutingMode.sites : WindowsAppRoutingMode.standard,
      WindowsAppRoutingMode.sites when saved.isEmpty => WindowsAppRoutingMode.standard,
      WindowsAppRoutingMode.except when excluded.isEmpty && direct.isEmpty => WindowsAppRoutingMode.standard,
      _ => requested,
    };
    return WindowsAppRouting(
      mode: next,
      selected: chosen,
      pinned: pinned,
      savedSites: saved,
      linkedSites: {
        for (final entry in (linked ?? linkedSites).entries)
          if (saved.contains(entry.key)) entry.key: entry.value,
      },
      groupedSites: (grouped ?? groupedSites).where(saved.contains).toSet().toList(),
      savedDirectApps: excluded,
      directSites: direct,
      targets: switch (next) {
        WindowsAppRoutingMode.except => excluded,
        WindowsAppRoutingMode.sites => saved,
        WindowsAppRoutingMode.selected when includeSites => saved,
        _ => const [],
      },
    );
  }

  WindowsAppRouting editDomains({
    required List<String> vpn,
    required List<String> direct,
    required bool excludingSites,
    Iterable<String>? grouped,
    Map<String, List<String>>? linked,
  }) {
    final next = excludingSites
        ? WindowsAppRoutingMode.except
        : vpn.isEmpty && !bySite
        ? mode
        : isSelective
        ? WindowsAppRoutingMode.selected
        : WindowsAppRoutingMode.sites;
    return _transition(
      next,
      vpn: vpn,
      domainsDirect: direct,
      enableSites: vpn.isNotEmpty,
      grouped: grouped,
      linked: linked,
    );
  }

  WindowsAppRouting exceptSites(List<String> names) => editDomains(vpn: sites, direct: names, excludingSites: true);

  List<String> get sites => bySite ? activeVpnSites : savedSites;
  bool get supportsPodkop => bySite || isSelective;
  bool get combined => isSelective && bySite;
  bool get custom => mode != WindowsAppRoutingMode.standard;
  bool get bySite => mode == WindowsAppRoutingMode.sites || (isSelective && activeVpnSites.isNotEmpty);
  bool get excluding => mode == WindowsAppRoutingMode.except;

  WindowsAppRouting scope(WindowsAppRoutingMode next, List<String> entries) => switch (next) {
    WindowsAppRoutingMode.except => _transition(next, bypass: uniqueApps(entries)),
    WindowsAppRoutingMode.sites => editDomains(vpn: entries, direct: directSites, excludingSites: false),
    WindowsAppRoutingMode.selected => useApps(entries),
    WindowsAppRoutingMode.standard => withMode(next),
  };
  WindowsAppRouting pauseSites() => bySite
      ? _transition(combined ? WindowsAppRoutingMode.selected : WindowsAppRoutingMode.standard, enableSites: false)
      : this;
  WindowsAppRouting clearApps() => isSelective ? _transition(WindowsAppRoutingMode.selected, apps: const []) : this;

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
  static bool isBrowser(String name) => const {
    'chrome.exe',
    'msedge.exe',
    'firefox.exe',
    'brave.exe',
    'opera.exe',
    'browser.exe',
    'vivaldi.exe',
    'librewolf.exe',
    'zen.exe',
  }.contains(name.toLowerCase());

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

  // Edit membership without resolving an incomplete selection into a different mode.
  WindowsAppRouting _membership({List<String>? apps, List<String>? pins}) => WindowsAppRouting(
    mode: combined && apps != null && apps.isEmpty ? WindowsAppRoutingMode.sites : mode,
    targets: targets,
    savedDirectApps: directApps,
    directSites: directSites,
    savedSites: sites,
    selected: apps ?? selected,
    pinned: pins ?? pinned,
    groupedSites: groupedSites,
    linkedSites: linkedSites,
  );

  WindowsAppRouting withPins(Iterable<String> names) => _membership(pins: uniqueApps(names));

  WindowsAppRouting addFavorites(Iterable<String> apps) => withPins([...pinned, ...apps]);

  String encodePreset() => encode(includePins: false);

  WindowsAppRouting applyPreset(String data) {
    final saved = WindowsAppRouting.decode(data);
    if (saved.needsSelection || (saved.bySite && saved.targets.isEmpty)) throw const FormatException();
    return saved._membership(pins: pinned);
  }

  WindowsAppRouting useApps(Iterable<String> apps) {
    final names = uniqueApps(apps);
    if (names.isEmpty) throw ArgumentError('Choose at least one executable');
    return _transition(WindowsAppRoutingMode.selected, apps: names);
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

  WindowsAppRouting forLogin(List<String> apps) => _transition(WindowsAppRoutingMode.selected, apps: uniqueApps(apps));

  static final preferences = PreferencesNotifier.create<WindowsAppRouting, String>(
    'windows-app-routing',
    const WindowsAppRouting(),
    mapFrom: WindowsAppRouting.decode,
    beforeWrite: (prefs, key, next) async {
      final original = prefs.get(key);
      if (original == null) return true;
      if (original is! String) return false;
      final previous = tryDecode(original);
      if (previous == null) return false;
      if ((jsonDecode(original) as Map).containsKey('schema')) return true;
      final migrated = previous.encode();
      if (tryDecode(migrated)?.encode() != migrated) return false;
      final backup = '$key-before-schema-1';
      if (!await prefs.setString(backup, original)) return false;
      return prefs.get(key) == original && prefs.get(backup) == original;
    },
    mapTo: (value) => value.encode(),
  );

  String encode({bool includePins = true}) => jsonEncode({
    'schema': 1,
    'mode': mode.name,
    'selected': selected,
    if (includePins) 'pinned': pinned,
    'targets': targets,
    'sites': sites,
    if (groupedSites.isNotEmpty) 'groupedSites': groupedSites,
    if (linkedSites.isNotEmpty) 'linkedSites': linkedSites,
    'directSites': directSites,
    'directApps': directApps,
  });
  static WindowsAppRouting? tryDecode(String value) {
    try {
      return WindowsAppRouting.decode(value);
    } on FormatException {
      return null;
    }
  }

  factory WindowsAppRouting.decode(String data) {
    try {
      final json = jsonDecode(data);
      if (json is! Map || (json.containsKey('schema') && json['schema'] != 1)) throw const FormatException();
      final mode =
          WindowsAppRoutingMode.values.where((e) => e.name == json['mode']).firstOrNull ??
          (json['mode'] == 'all' ? WindowsAppRoutingMode.selected : throw const FormatException());
      List<String> read(String k) {
        final raw = json.containsKey(k) ? json[k] : const [];
        if (raw is! List || raw.any((v) => v is! String)) throw const FormatException();
        final strings = raw.cast<String>();
        if (const {'directApps', 'selected', 'pinned'}.contains(k) && strings.any((v) => !isExecutable(v))) {
          throw const FormatException();
        }
        return strings;
      }

      List<String> names(String k) => domains(read(k).join(' '));
      final entries = mode == WindowsAppRoutingMode.except ? uniqueApps(read('targets')) : names('targets');
      if (mode == WindowsAppRoutingMode.except && read('targets').any((v) => !isExecutable(v))) {
        throw const FormatException();
      }
      final links = <String, List<String>>{};
      final rawLinks = json['linkedSites'] ?? const {};
      if (rawLinks is! Map) throw const FormatException();
      final roots = names('sites').toSet();
      for (final entry in rawLinks.entries) {
        final list = entry.value;
        if (!roots.contains(entry.key) || list is! List || list.any((v) => v is! String)) throw const FormatException();
        final valid = domains(list.join(' '));
        if (!listEquals(valid, list)) throw const FormatException();
        links[entry.key as String] = valid;
      }
      return WindowsAppRouting(
        mode: mode,
        targets: entries,
        savedDirectApps: _readApps(read('directApps')),
        directSites: names('directSites'),
        savedSites: names('sites'),
        linkedSites: links,
        groupedSites: names('groupedSites').where(siteGroups.containsKey).toList(),
        selected: _readApps(read('selected')),
        pinned: _readApps(read('pinned')),
      );
    } on FormatException {
      throw const FormatException('Некорректный формат правил');
    }
  }

  bool isSelected(String name) => selected.any((entry) => entry.toLowerCase() == name.toLowerCase());

  bool isPinned(String name) => pinned.any((entry) => entry.toLowerCase() == name.toLowerCase());

  WindowsAppRouting resumeSelection() => _transition(WindowsAppRoutingMode.selected, enableSites: true);

  WindowsAppRouting withMode(WindowsAppRoutingMode value) =>
      _transition(value, enableSites: value == WindowsAppRoutingMode.sites);

  WindowsAppRouting select(String name, bool enabled) => _membership(apps: _update(selected, name, enabled));

  WindowsAppRouting pin(String name) => _membership(pins: _update(pinned, name, !isPinned(name)));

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
      if (!macOS && excluding && directApps.isNotEmpty)
        Rule(name: 'Windows · exceptions', enabled: true, outbound: Outbound.direct, processNames: directApps)
      else if (!macOS && bySite)
        Rule(name: 'Windows · sites', enabled: true, outbound: Outbound.proxy, domainSuffixes: vpnDomains),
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
