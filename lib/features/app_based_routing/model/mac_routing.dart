import 'dart:convert';
import 'dart:io';

import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';
import 'package:hiddify/singbox/model/singbox_config_option.dart';
import 'package:path/path.dart' as p;

enum MacMode { standard, selected, except }

class MacRouting {
  const MacRouting({this.mode = MacMode.standard, this.apps = const [], this.sites = const [], this.podkop = false});
  final MacMode mode;
  final List<String> apps;
  final List<String> sites;
  final bool podkop;

  static final preferences = PreferencesNotifier.create<MacRouting, String>(
    'mac-routing-v1',
    const MacRouting(),
    mapFrom: MacRouting.decode,
    mapTo: (v) => v.encode(),
  );

  String encode() => jsonEncode({'mode': mode.name, 'apps': apps, 'sites': sites, 'podkop': podkop});
  factory MacRouting.decode(String input) {
    final json = jsonDecode(input) as Map<String, dynamic>;
    final apps = (json['apps'] as List).cast<String>().where(isBundle).toSet().toList();
    final sites = WindowsAppRouting.domains((json['sites'] as List).cast<String>().join('\n'));
    return MacRouting(
      mode: MacMode.values.byName(json['mode'] as String),
      apps: apps,
      sites: sites,
      podkop: json['podkop'] == true,
    );
  }

  // Replace the inherited jumbo-frame default only for macOS TUN.
  static int tunnelMtu(int value) => value == 9000 ? 1400 : value;

  static bool isBundle(String path) =>
      path.startsWith('/') && path.endsWith('.app') && !path.contains('\x00') && p.posix.normalize(path) == path;

  WindowsAppRouting get route {
    if (mode == MacMode.standard) return const WindowsAppRouting();
    if (apps.isEmpty && sites.isEmpty) throw StateError('Select at least one app or domain.');
    return WindowsAppRouting(
      mode: mode == MacMode.except
          ? WindowsAppRoutingMode.except
          : apps.isEmpty
          ? WindowsAppRoutingMode.sites
          : WindowsAppRoutingMode.selected,
      selected: apps,
      targets: sites,
      savedSites: sites,
    );
  }

  static Future<List<FileSystemEntity>> _entries(String path) async {
    try {
      return await Directory(path).list(followLinks: false).toList();
    } on FileSystemException {
      return const [];
    }
  }

  static Future<List<String>> installed() async {
    final home = Platform.environment['HOME'];
    final paths = <String>{};
    Future<void> scan(String root, int depth) async {
      for (final entry in await _entries(root)) {
        if (entry is! Directory || p.basename(entry.path).startsWith('.')) continue;
        if (isBundle(entry.path)) {
          if (!Platform.resolvedExecutable.startsWith('${entry.path}/')) paths.add(entry.path);
        } else if (depth > 0) {
          await scan(entry.path, depth - 1);
        }
      }
    }

    for (final root in ['/Applications', '/System/Applications', if (home != null) '$home/Applications']) {
      await scan(root, 1);
    }
    return paths.toList()..sort((a, b) => p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()));
  }

  // Rebuild executable paths on each connection. Chromium helpers live below
  // Frameworks/<name>.framework/Versions/<version>/Helpers and change on updates.
  static Future<List<String>> executables(String bundle) async {
    final result = <String>{};
    Future<void> binaries(String dir) async {
      for (final file in await _entries(dir)) {
        if (file is File && ((await file.stat()).mode & 0x49) != 0) {
          result.add(file.path);
        }
      }
    }

    Future<void> helpers(String dir, int depth) async {
      if (depth < 0) return;
      for (final child in await _entries(dir)) {
        if (child is! Directory) continue;
        final name = p.basename(child.path);
        if (name.endsWith('.app') || name.endsWith('.xpc')) {
          await binaries(p.join(child.path, 'Contents', 'MacOS'));
        } else if (name.endsWith('.framework') ||
            ['Versions', 'Helpers', 'Frameworks', 'XPCServices'].contains(name) ||
            p.basename(dir) == 'Versions') {
          await helpers(child.path, depth - 1);
        }
      }
    }

    final contents = p.join(bundle, 'Contents');
    await binaries(p.join(contents, 'MacOS'));
    if (result.isEmpty) throw FileSystemException('No executable in ${p.basename(bundle)}');
    await helpers(contents, 6);
    return result.toList()..sort();
  }

  static Future<SingboxConfigOption> resolve(SingboxConfigOption options) async {
    if (!options.enableTun && !options.setSystemProxy) return options;
    final rules = RouteRule()..mergeFromProto3Json(options.routeRule);
    var changed = false;
    for (final rule in rules.rules) {
      if (rule.name != 'macOS · apps' || !rule.enabled) continue;
      final paths = <String>{};
      for (final bundle in rule.processPaths) {
        if (!isBundle(bundle)) throw const FormatException('Invalid application path');
        paths.addAll(await executables(bundle));
      }
      if (paths.isEmpty) throw StateError('No matching applications');
      rule.processPaths
        ..clear()
        ..addAll(paths);
      changed = true;
    }
    return changed ? options.copyWith(routeRule: rules.toProto3Json()! as Map<String, dynamic>) : options;
  }
}
