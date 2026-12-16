import 'package:flutter/material.dart';
import 'package:hiddify/features/windows_tools/network.dart';

class TrafficTable extends StatefulWidget {
  const TrafficTable({super.key, required this.port, this.reader});
  final int port;
  final Future<List<dynamic>> Function(int)? reader;
  @override
  State<TrafficTable> createState() => _TrafficTableState();
}

class _TrafficTableState extends State<TrafficTable> {
  List<TrafficRow>? rows;
  String query = '';
  bool busy = false;
  bool failed = false;
  TimeOfDay? at;
  int limit = 30;
  Future<void> refresh() async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final data = await (widget.reader ?? DesktopTraffic.connections)(widget.port);
      if (!mounted) return;
      rows = DesktopTraffic.snapshot(data);
      at = TimeOfDay.now();
      limit = 30;
      if (rows!.isEmpty) query = '';
    } catch (_) {
      failed = true;
      rows = null;
      query = '';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = rows?.where((r) => '${r.name} ${r.route}'.toLowerCase().contains(query)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.bar_chart),
          title: const Text('Обновить снимок'),
          subtitle: Text(
            failed
                ? 'Локальный API Clash не ответил. Нажмите для повтора.'
                : 'Сумма по открытым соединениям на момент снимка',
          ),
          trailing: const Icon(Icons.refresh),
          onTap: busy ? null : refresh,
        ),
        if (busy) const LinearProgressIndicator(),
        if (visible != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (rows!.isNotEmpty)
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'Программа или маршрут',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (v) => setState(() {
                      query = v.trim().toLowerCase();
                      limit = 30;
                    }),
                  ),
                Text(
                  '${at!.format(context)} · Соединений ${visible.fold<int>(0, (n, r) => n + r.count)} · ${formatBytes(visible.fold<int>(0, (n, r) => n + r.bytes))}',
                ),
                if (visible.isEmpty)
                  Text(rows!.isEmpty ? 'Нет открытых соединений' : 'Нет совпадений')
                else
                  Table(
                    columnWidths: const {0: FlexColumnWidth(1.3), 1: FlexColumnWidth(), 2: FlexColumnWidth()},
                    children: [
                      for (final cells in [
                        ['Программа', 'Маршрут', 'Трафик'],
                        for (final r in visible.take(limit)) [r.name, r.route, formatBytes(r.bytes)],
                      ])
                        TableRow(
                          children: [
                            for (var i = 0; i < 3; i++)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                                child: Tooltip(
                                  message: cells[i],
                                  child: Text(
                                    cells[i],
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: i == 2 ? TextAlign.end : TextAlign.start,
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                if (visible.length > limit)
                  TextButton(onPressed: () => setState(() => limit += 30), child: const Text('Показать ещё')),
              ],
            ),
          ),
      ],
    );
  }
}
