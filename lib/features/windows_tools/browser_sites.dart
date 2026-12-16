import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/hidden_sites.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/site_groups.dart';
import 'package:hiddify/features/windows_tools/site_input.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/site_strings.dart';
import 'package:path/path.dart' as p;

Map<String, Set<String>> browserSites(List<dynamic> rows, Set<String> known) {
  final hits = <String, Set<String>>{};
  for (final row in rows.whereType<Map>()) {
    final meta = row['metadata'];
    if (meta is! Map) continue;
    final path = meta['processPath'];
    final host = meta['host'];
    if (path is! String || host is! String) continue;
    final exe = p.windows.basename(path).toLowerCase();
    if (!WindowsAppRouting.isBrowser(exe)) continue;
    final name = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (!publicName(name) ||
        publicSuffix(name) ||
        covered(name, known) ||
        covered(name, const [
          'google-analytics.com',
          'googletagmanager.com',
          'mc.yandex.ru',
          'doubleclick.net',
          'analytics.google.com',
        ])) {
      continue;
    }
    hits.putIfAbsent(name, () => <String>{}).add(exe);
  }
  final names = hits.keys.toList()
    ..sort((a, b) {
      final depth = '.'.allMatches(a).length.compareTo('.'.allMatches(b).length);
      return depth != 0 ? depth : a.compareTo(b);
    });
  return {for (final name in names) name: hits[name]!};
}

String browserSearchHelp(bool running, TranslationsSiteEditorEn tr) => running ? tr.unavailable : tr.offline;

class BrowserSites extends StatefulWidget {
  final List<String> hidden;
  final ValueChanged<String>? onHide;
  const BrowserSites({
    this.hidden = const [],
    this.onHide,
    super.key,
    required this.port,
    required this.known,
    required this.pick,
    this.running = false,
    this.groupServices = false,
    this.reader,
  });
  final int? port;
  final bool running;
  final bool groupServices;
  final Set<String> known;
  final ValueChanged<String> pick;
  final Future<List<dynamic>> Function()? reader;
  @override
  State<BrowserSites> createState() => _BrowserSitesState();
}

class _BrowserSitesState extends State<BrowserSites> {
  Map<String, Set<String>>? hits;
  bool busy = false;
  String Function(TranslationsSiteEditorEn)? error;
  int limit = 5;
  HttpClient? client;
  @override
  void dispose() {
    client?.close(force: true);
    super.dispose();
  }

  Future<void> read() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      hits = null;
      limit = 5;
    });
    try {
      final rows =
          await (widget.reader?.call() ?? DesktopTraffic.connections(widget.port!, session: client = HttpClient()))
              .timeout(const Duration(seconds: 4));
      if (mounted) {
        final found = browserSites(rows, widget.known);
        if (widget.groupServices) {
          hits = {};
          for (final entry in found.entries) {
            final root = serviceRoot(entry.key);
            if (!covered(root, widget.known)) hits!.putIfAbsent(root, () => <String>{}).addAll(entry.value);
          }
        } else {
          hits = found;
        }
      }
    } on TimeoutException {
      error = (tr) => tr.timedOut;
    } on FormatException {
      error = (tr) => tr.malformed;
    } catch (_) {
      error = (tr) => tr.failed;
    } finally {
      client?.close(force: true);
      client = null;
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = siteStrings(context);
    if (widget.port == null && widget.reader == null) {
      return Text(browserSearchHelp(widget.running, tr), style: Theme.of(context).textTheme.bodySmall);
    }
    final names =
        hits?.keys.where((name) => !covered(name, widget.known) && !hiddenSuggestion(name, widget.hidden)).toList() ??
        [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          error?.call(tr) ??
              (hits == null
                  ? tr.privacy
                  : names.isEmpty
                  ? tr.empty
                  : tr.chooseSites),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              onPressed: busy ? null : read,
              icon: const Icon(Icons.travel_explore, size: 18),
              label: Text(
                busy
                    ? tr.searching
                    : hits == null
                    ? tr.discover
                    : tr.refresh,
              ),
            ),
            if (hits != null || error != null)
              IconButton(
                tooltip: tr.hide,
                onPressed: () => setState(() {
                  hits = null;
                  error = null;
                }),
                icon: const Icon(Icons.close, size: 18),
              ),
          ],
        ),
        for (final name in names.take(limit))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(widget.groupServices ? siteGroups[name]?.name ?? name : name),
            subtitle: Text(hits![name]!.join(', ')),
            trailing: SuggestionActions(host: name, onHide: widget.onHide, icon: Icons.add),
            onTap: () => widget.pick(name),
          ),
        if (names.length > limit)
          TextButton(
            onPressed: () => setState(() => limit += 10),
            child: Text(tr.moreDomains(value: names.length - limit)),
          ),
      ],
    );
  }
}
