import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:path/path.dart' as p;

typedef ObservationReader = Future<List<dynamic>> Function();

class SiteReview {
  SiteReview(this.site, this.app, Map<String, String> selected) : before = Map.unmodifiable(selected);
  final String site;
  final String app;
  final Map<String, String> before;
  final shared = <String>{};
  final _removed = <String>{};
  void forget(String host) => _removed.add(host);

  void protect(Iterable<String> dependencies) {
    for (final host in dependencies) {
      for (final name in before.keys) {
        if (covered(host, [name]) || covered(name, [host])) shared.add(name);
      }
    }
  }

  SiteReview? saved(WindowsAppRouting original, WindowsAppRouting next) {
    if (_removed.contains(site) || !next.activeVpnSites.contains(site)) return null;
    final old = {...original.sites, ...original.directSites};
    final added = {
      for (final e in before.entries)
        if (!_removed.contains(e.key) && next.activeVpnSites.contains(e.key) && !covered(e.key, old) && e.key != site)
          e.key: e.value,
    };
    if (added.isEmpty) return null;
    return SiteReview(site, app, added)..protect([...shared, ...old, ...next.directSites, site]);
  }

  WindowsAppRouting? undo(WindowsAppRouting saved, WindowsAppRouting latest, Set<String> requested) {
    if (saved != latest || !saved.activeVpnSites.contains(site)) return null;
    final remove = requested.intersection(before.keys.toSet()).difference(shared)..remove(site);
    if (remove.isEmpty) return null;
    return saved.editDomains(
      vpn: saved.sites.where((name) => !remove.contains(name)).toList(),
      direct: saved.directSites,
      excludingSites: false,
    );
  }
}

class SiteEvidence {
  final background = <String>{};
  final routes = <String, String>{};
  bool hasHosts = false;
  void sample(List<dynamic> rows, String app, Set<String> known, {required bool baseline}) {
    for (final row in rows.whereType<Map>()) {
      final meta = row['metadata'];
      if (meta is! Map) continue;
      final path = meta['processPath'];
      final host = meta['host'];
      if (path is! String || host is! String || p.windows.basename(path).toLowerCase() != app.toLowerCase()) continue;
      final name = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
      if (!publicName(name)) continue;
      hasHosts = true;
      if (covered(name, known)) continue;
      if (baseline) {
        if (background.length >= 512) throw const FormatException();
        background.add(name);
      } else if (!background.contains(name) && (routes.length < 48 || routes.containsKey(name))) {
        final route = DesktopTraffic.routeLabel(row['chains']);
        if (routes[name] != 'Блокировка') routes[name] = route;
      }
    }
  }

  void clear() {
    background.clear();
    routes.clear();
    hasHosts = false;
  }
}

class SiteObservation extends StatefulWidget {
  const SiteObservation({
    super.key,
    required this.sites,
    required this.known,
    required this.port,
    required this.related,
    this.reader,
    this.review,
    this.onSelection,
    this.browserRule,
  });
  final List<String> sites;
  final Set<String> known;
  final int? port;
  final bool Function(String root, String host) related;
  final ObservationReader? reader;
  final SiteReview? review;
  final ValueChanged<SiteReview>? onSelection;
  final String Function(String app)? browserRule;
  @override
  State<SiteObservation> createState() => _SiteObservationState();
}

class _SiteObservationState extends State<SiteObservation> {
  static const browsers = {
    'chrome.exe': 'Chrome',
    'msedge.exe': 'Edge',
    'firefox.exe': 'Firefox',
    'brave.exe': 'Brave',
    'browser.exe': 'Яндекс Браузер',
    'opera.exe': 'Opera',
    'vivaldi.exe': 'Vivaldi',
  };
  late String site = widget.sites.first;
  late String app = widget.review?.app ?? browsers.keys.first;
  bool? loaded;
  final evidence = SiteEvidence();
  final chosen = <String>{};
  final previous = <String>{};
  HttpClient? client;
  Timer? tick;
  Timer? expiry;
  bool running = false;
  bool reading = false;
  bool ready = false;
  int generation = 0;
  int remaining = 20;
  String? message;
  bool readFailed = false;
  @override
  void didUpdateWidget(SiteObservation old) {
    super.didUpdateWidget(old);
    if (old.port != widget.port) reset();
  }

  void reset() {
    generation++;
    tick?.cancel();
    expiry?.cancel();
    client?.close(force: true);
    client = null;
    evidence.clear();
    chosen.clear();
    loaded = null;
    previous.clear();
    running = false;
    reading = false;
    ready = false;
    remaining = 20;
    message = null;
    readFailed = false;
  }

  @override
  void dispose() {
    reset();
    super.dispose();
  }

  void finish(int token, {String? error}) {
    if (!mounted || token != generation) return;
    generation++;
    tick?.cancel();
    client?.close(force: true);
    client = null;
    evidence.background.clear();
    readFailed = error != null;
    if (error != null) evidence.clear();
    setState(() {
      running = false;
      message =
          error ??
          (!evidence.hasHosts
              ? 'Нет имён сайтов для этого приложения. Используйте поиск по адресу.'
              : evidence.routes.isEmpty
              ? 'Новых доменов не замечено.'
              : 'Новые соединения · совпадение по времени не доказывает связь с сайтом.');
    });
    expiry = Timer(const Duration(minutes: 2), () {
      if (mounted) setState(reset);
    });
  }

  Future<void> read(int token, {bool baseline = false}) async {
    if (reading || token != generation) return;
    reading = true;
    try {
      final rows = await (widget.reader?.call() ?? DesktopTraffic.connections(widget.port!, session: client)).timeout(
        const Duration(seconds: 4),
      );
      if (!mounted || generation != token) return;
      final review = widget.review;
      evidence.sample(
        review == null
            ? rows
            : rows.where((row) {
                if (row is! Map || row['metadata'] is! Map) return false;
                final name = (row['metadata'] as Map)['host'];
                return name is String && review.before.containsKey(name.toLowerCase().replaceFirst(RegExp(r'\.$'), ''));
              }).toList(),
        app,
        widget.known,
        baseline: baseline,
      );
      reading = false;
      if (baseline) {
        setState(() => ready = true);
        tick = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted || generation != token) return;
          setState(() => remaining--);
          if (remaining == 0) {
            finish(token);
          } else if (remaining.isEven) {
            unawaited(read(token));
          }
        });
      }
    } catch (_) {
      finish(token, error: 'Не удалось получить список сайтов. Обновите страницу в браузере и повторите проверку.');
    }
  }

  void start() {
    final prior = evidence.routes.keys.toSet();
    reset();
    previous.addAll(prior);
    client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    setState(() => running = true);
    unawaited(read(generation, baseline: true));
  }

  @override
  Widget build(BuildContext context) {
    final review = widget.review;
    final missingResult = readFailed || widget.port == null ? 'нет данных' : 'нет нового соединения';
    int score(String host) => (widget.related(site, host) ? 2 : 0) + (previous.contains(host) ? 1 : 0);
    final hosts = evidence.routes.keys.toList()
      ..sort((a, b) {
        final order = score(b).compareTo(score(a));
        return order == 0 ? a.compareTo(b) : order;
      });
    return AlertDialog(
      scrollable: true,
      title: Text(review == null ? 'Сайт не открывается?' : 'Проверить изменения'),
      content: SizedBox(
        width: 390,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.port == null && review == null)
              const Text(
                'Для проверки подключите VPN. Если он уже подключён, обновите страницу в браузере и проверьте, открывается ли сайт.',
              )
            else if (running) ...[
              Text(
                ready ? 'Обновите $site в ${browsers[app]}. Осталось $remaining с' : 'Проверяем фоновые соединения…',
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(value: ready ? 1 - remaining / 20 : null),
            ] else if (review != null) ...[
              Text('$site · ${browsers[app]}'),
              if (widget.port == null)
                const Text('Не удалось проверить сайт автоматически. Откройте его в браузере.')
              else if (message == null)
                const Text(
                  'Проверка займёт 20 секунд и затронет все окна браузера, включая приватные. Закройте лишние окна.',
                )
              else if (readFailed)
                Text(message!),
              if (message != null || widget.port == null) ...[
                const Text('Страница открылась? Ядро не видит результат загрузки.'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final value in [true, false])
                      ChoiceChip(
                        label: Text(value ? 'Да' : 'Нет'),
                        selected: loaded == value,
                        onSelected: (_) => setState(() {
                          loaded = value;
                          if (value) chosen.clear();
                        }),
                      ),
                  ],
                ),
                for (final entry in review.before.entries)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.key),
                    subtitle: Text(
                      '${entry.value} → ${evidence.routes[entry.key] ?? missingResult}${review.shared.contains(entry.key) ? " · общий домен сохранится" : ""}',
                    ),
                    value: chosen.contains(entry.key),
                    onChanged: loaded != false || review.shared.contains(entry.key)
                        ? null
                        : (v) => setState(() {
                            if (v == true) {
                              chosen.add(entry.key);
                            } else {
                              chosen.remove(entry.key);
                            }
                          }),
                  ),
                if (loaded == false)
                  const Text(
                    'Отметьте только новые правила, которые хотите убрать. Проверьте, нужны ли они другим сайтам.',
                  ),
                if (loaded == true) const Text('Правила сохранены.'),
              ],
            ] else if (message == null) ...[
              DropdownButton<String>(
                isExpanded: true,
                value: site,
                items: [
                  for (final host in widget.sites)
                    DropdownMenuItem(
                      value: host,
                      child: Text(host, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => site = v!),
              ),
              DropdownButton<String>(
                isExpanded: true,
                value: app,
                items: [for (final e in browsers.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setState(() => app = v!),
              ),
              const Text(
                'За 20 секунд найдём сайты, к которым обращается браузер. Проверка охватывает все вкладки, включая приватные. Закройте лишние окна.',
              ),
            ] else ...[
              Text('$site · ${browsers[app]}', style: Theme.of(context).textTheme.titleSmall),
              Text(message!),
              if (hosts.isNotEmpty)
                Text(widget.browserRule?.call(app) ?? 'Для этих доменов нет отдельного правила в списке.'),
              if (hosts.length == 48) const Text('Показаны первые 48 доменов.'),

              for (final host in hosts)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(host),
                  subtitle: Text(
                    [
                      if (widget.related(site, host)) 'Есть в коде страницы' else 'Связь не подтверждена',
                      if (previous.contains(host)) 'Замечено повторно',
                      'Ядро · ${switch (evidence.routes[host]) {
                        'VPN' => 'Через VPN',
                        'Напрямую' => 'Напрямую',
                        'Блокировка' => 'Заблокировано',
                        _ => 'Не удалось определить',
                      }}',
                    ].join(' · '),
                  ),
                  value: chosen.contains(host),
                  onChanged: evidence.routes[host] == 'Блокировка'
                      ? null
                      : (on) => setState(() {
                          if (on == true) {
                            chosen.add(host);
                          } else {
                            chosen.remove(host);
                          }
                        }),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            reset();
            Navigator.pop(context);
          },
          child: Text(running ? 'Остановить' : 'Закрыть'),
        ),
        if (!running && widget.port != null)
          TextButton(onPressed: start, child: Text(message == null ? 'Начать проверку' : 'Повторить')),
        if (!running && review != null && loaded == false && chosen.isNotEmpty)
          FilledButton(
            onPressed: () => Navigator.pop(context, chosen.toSet()),
            child: Text('Убрать выбранные · ${chosen.length}'),
          ),
        if (review == null && !running && chosen.isNotEmpty)
          FilledButton(
            onPressed: () {
              widget.onSelection?.call(
                SiteReview(site, app, {for (final host in chosen) host: evidence.routes[host]!}),
              );
              Navigator.pop(context, chosen.toSet());
            },
            child: Text('Добавить выбранные · ${chosen.length}'),
          ),
      ],
    );
  }
}
