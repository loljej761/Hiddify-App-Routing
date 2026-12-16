import 'dart:io';
import 'package:flutter/material.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/health.dart';
import 'package:hiddify/features/windows_tools/local_port.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/ports.dart';
import 'package:hiddify/features/windows_tools/router_dns.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart' show publicName;
import 'package:hiddify/features/windows_tools/updates.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

export 'site_input.dart' show siteInput;

class ShortcutTile extends ConsumerWidget {
  const ShortcutTile({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pair = ref.watch(keyPair);
    return ListTile(
      leading: const Icon(Icons.keyboard_outlined),
      title: const Text('Горячие клавиши в окне Hiddify'),
      subtitle: Text('Ctrl + Shift + ${pair[0]} · VPN\nCtrl + Shift + ${pair[1]} · Мини-окно'),
      onTap: () async {
        var value = pair;
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, change) => AlertDialog(
              title: const Text('Горячие клавиши'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < 2; i++)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(i == 0 ? 'VPN' : 'Мини-окно'),
                      subtitle: const Text('Ctrl + Shift +'),
                      trailing: DropdownButton<String>(
                        value: value[i],
                        items: [
                          for (final k in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''))
                            DropdownMenuItem(value: k, child: Text(k)),
                        ],
                        onChanged: (k) {
                          if (k == null) return;
                          change(() => value = value.replaceRange(i, i + 1, k));
                        },
                      ),
                    ),
                  if (value[0] == value[1]) const Text('Выберите разные клавиши.'),
                ],
              ),
              actions: [
                TextButton(onPressed: () => change(() => value = 'KM'), child: const Text('Сбросить')),
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
                FilledButton(
                  onPressed: value[0] == value[1] ? null : () => Navigator.pop(ctx, value),
                  child: const Text('Сохранить'),
                ),
              ],
            ),
          ),
        );
        if (choice != null && context.mounted) await ref.read(keyPair.notifier).update(choice);
      },
    );
  }
}

class MaintenanceSection extends ConsumerStatefulWidget {
  const MaintenanceSection({super.key, this.manual = const []});
  final List<Widget> manual;
  @override
  ConsumerState<MaintenanceSection> createState() => _Maintenance();
}

class _Maintenance extends ConsumerState<MaintenanceSection> {
  List<String> report = [];
  String summary = "";
  bool busy = false;
  Future<void> check({String? site}) async {
    final live = ref.read(serviceRunningProvider);
    final tun = ref.read(ConfigOptions.serviceMode) == ServiceMode.tun;
    final config = ref.read(WindowsAppRouting.preferences);
    final api = ref.read(releaseChecks.notifier).check;
    final router = ref.read(podkop) && tun && config.supportsPodkop;
    final profile = ref.read(activeProfileProvider).valueOrNull;
    setState(() {
      busy = true;
      summary = '';
      report = [];
    });
    final lines = <String>[];
    var issues = 0;
    try {
      if (profile == null) lines.add('Добавьте профиль подключения и выберите его на главном экране.');
      if (!live) lines.add('VPN выключен. Проверяется текущая сеть.');
      if (config.custom && !tun) lines.add('Правила программ и сайтов требуют режима VPN (TUN).');
      if (config.needsSelection) {
        lines.add('Откройте «Программы» и выберите приложения или верните обычные правила.');
      }
      final ports = ref.read(portAssignments);
      final servers = ref.read(portPool).sessions.keys.toList();
      lines.addAll(ports.conflicts(servers));
      issues = lines.length;
      try {
        lines.addAll(portReport(ports, servers, localListeners()));
      } catch (_) {
        issues++;
        lines.add('Не удалось проверить локальные порты TCP.');
      }
      if (router) {
        final missing = await RouterDns.discover() == null;
        if (missing) issues++;
        lines.add(
          missing
              ? 'Podkop не нашёл DNS роутера. Проверьте DNS адаптера или отключите совместимость.'
              : 'DNS роутера для Podkop найден.',
        );
      }
      if (!mounted) return;
      lines.addAll(
        await networkChecks(
          running: live,
          site: site,
          dns: (host) async => (await InternetAddress.lookup(host)).isNotEmpty,
          api: api,
          onFailures: (n) => issues += n,
          https: siteResponds,
        ),
      );
      lines.add('Память окна Hiddify · ${formatBytes(ProcessInfo.currentRss)}');
    } catch (_) {
      issues++;
      lines.add('Не удалось завершить проверку. Повторите попытку.');
    }
    if (mounted) {
      setState(() {
        busy = false;
        report = lines;
        summary = issues == 0 ? 'Базовые проверки пройдены' : 'Требуют внимания · $issues';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(WindowsAppRouting.preferences);
    final hosts = {...config.sites, ...config.directSites}.where(publicName).toList();
    return ExpansionTile(
      title: const Text('Диагностика'),
      leading: const Icon(Icons.monitor_heart_outlined),
      children: [
        ListTile(
          title: const Text('Проверить подключение'),
          subtitle: const Text('Ядро, системный DNS, API обновлений и память'),
          leading: const Icon(Icons.troubleshoot),
          onTap: busy ? null : check,
          trailing: hosts.isEmpty
              ? null
              : PopupMenuButton<String>(
                  enabled: !busy,
                  icon: const Icon(Icons.language),
                  tooltip: 'Включить сайт в проверку HTTPS',
                  onSelected: (host) => check(site: host),
                  itemBuilder: (_) => [for (final host in hosts) PopupMenuItem(value: host, child: Text(host))],
                ),
        ),
        if (busy) const LinearProgressIndicator(),
        if (report.isNotEmpty)
          ExpansionTile(
            title: Text(summary),
            subtitle: const Text('Подробности проверки'),
            children: [for (final text in report) ListTile(dense: true, title: Text(text))],
          ),
        ExpansionTile(
          title: const Text('Дополнительные проверки'),
          subtitle: const Text('Внешний IP, пинг, потери, скорость и тест браузера'),
          children: widget.manual,
        ),
      ],
    );
  }
}

class RouteSlots extends ConsumerWidget {
  const RouteSlots({super.key, this.openPrograms});
  final VoidCallback? openPrograms;
  static String describe(WindowsAppRouting route) {
    final mode = route.excluding
        ? 'Исключения'
        : !route.custom
        ? 'По профилю'
        : route.combined
        ? 'Программы и сайты'
        : route.bySite
        ? 'Только сайты'
        : 'Только программы';
    final apps = route.excluding
        ? route.directApps.length
        : route.isSelective
        ? route.selected.length
        : 0;
    final sites = route.excluding ? route.directSites.length : route.activeVpnSites.length;
    return '$mode · программ $apps · сайтов $sites';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slots = ref.watch(routePresets);
    final current = ref.watch(WindowsAppRouting.preferences);
    final tun = ref.watch(ConfigOptions.serviceMode) == ServiceMode.tun;
    Future<void> change(String name, String action) async {
      final saved = slots[name];
      if (action == 'apply' && saved != null) {
        if (!tun) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Включите режим VPN (TUN), чтобы применить набор правил.')));
          return;
        }
        if (ref.read(WindowsAppRouting.preferences) != current || ref.read(routePresets) != slots) return;
        late final WindowsAppRouting next;
        try {
          next = loadRoute(saved, current);
        } on FormatException {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Не удалось прочитать набор. Правила не изменены.')));
          return;
        }
        await ref.read(WindowsAppRouting.preferences.notifier).update(next);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                ref.read(WindowsAppRouting.preferences) == next
                    ? 'Применён набор правил «$name»'
                    : 'Не удалось сохранить маршрут.',
              ),
            ),
          );
        }
        return;
      }
      if (saved != null) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(action == 'delete' ? 'Удалить «$name»?' : 'Заменить «$name» текущими правилами?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(action == 'delete' ? 'Удалить' : 'Заменить'),
              ),
            ],
          ),
        );
        if (ok != true || !context.mounted) return;
      }
      if (ref.read(WindowsAppRouting.preferences) != current || ref.read(routePresets) != slots) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Правила изменились. Повторите действие.')));
        return;
      }
      final entries = {...slots};
      if (action == 'delete') {
        entries.remove(name);
      } else {
        entries[name] = encodeRoute(current);
      }
      await ref.read(routePresets.notifier).update(entries);
    }

    return ExpansionTile(
      title: const Text('Наборы правил'),
      leading: const Icon(Icons.folder_copy_outlined),
      subtitle: const Text('Программы, сайты и режим. Сервер не меняется.'),
      children: [
        if (openPrograms != null)
          ListTile(
            leading: const Icon(Icons.apps),
            title: const Text('Наборы программ'),
            subtitle: const Text('Меняют список программ и сохраняют активные сайты'),
            trailing: const Icon(Icons.chevron_right),
            onTap: openPrograms,
          ),
        for (final name in routeSlots)
          Builder(
            builder: (ctx) {
              final saved = slots[name];
              final route = saved == null ? null : WindowsAppRouting.tryDecode(saved);
              final active = saved != null && saved == encodeRoute(current) && tun;
              final label = route == null && saved != null
                  ? 'Набор недоступен'
                  : route == null
                  ? 'Сохранить текущие правила'
                  : describe(route);
              return ListTile(
                title: Text(name),
                subtitle: Text(label),
                leading: Icon(active ? Icons.check_circle : Icons.folder_outlined),
                onTap: saved == null && current.needsSelection
                    ? null
                    : () => change(name, saved == null ? 'save' : 'apply'),
                trailing: saved == null
                    ? const Icon(Icons.add)
                    : PopupMenuButton<String>(
                        onSelected: (s) => change(name, s),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'save',
                            enabled: !current.needsSelection,
                            child: const Text('Сохранить текущие правила'),
                          ),
                          const PopupMenuItem(value: 'delete', child: Text('Удалить')),
                        ],
                      ),
              );
            },
          ),
      ],
    );
  }
}
