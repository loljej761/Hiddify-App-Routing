import 'dart:io';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/model/profile_entity.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/profile/notifier/profile_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/router_dns.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

List<String> siteInput(String raw) {
  final names = <String>{};
  for (final token in raw.split(RegExp(r'[\s;]+'))) {
    if (token.isEmpty) continue;
    if (!token.contains('/') && !token.contains(':') && !token.contains('?') && !token.contains('#')) {
      names.addAll(WindowsAppRouting.domains(token));
      continue;
    }
    final uri = Uri.tryParse(token.contains('://') ? token : 'https://$token');
    if (uri == null || !['https', 'http'].contains(uri.scheme) || uri.userInfo.isNotEmpty || uri.host.isEmpty) {
      throw const FormatException();
    }
    names.addAll(WindowsAppRouting.domains(uri.host));
  }
  return names.toList();
}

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
  const MaintenanceSection({super.key});
  @override
  ConsumerState<MaintenanceSection> createState() => _Maintenance();
}

class _Maintenance extends ConsumerState<MaintenanceSection> {
  List<String> report = [];
  Map<String, int>? routes;
  bool busy = false;
  Future<void> check({bool snapshot = false}) async {
    final live = ref.read(serviceRunningProvider);
    final tun = ref.read(ConfigOptions.serviceMode) == ServiceMode.tun;
    final config = ref.read(WindowsAppRouting.preferences);
    final local = ref.read(ConfigOptions.enableClashApi);
    final port = ref.read(ConfigOptions.clashApiPort);
    final router = ref.read(podkop) && tun && (config.bySite || config.isSelective);
    final profile = ref.read(activeProfileProvider).valueOrNull;
    setState(() {
      busy = true;
      routes = null;
      report = [];
    });
    final lines = <String>[];
    Map<String, int>? found;
    if (!snapshot) {
      if (profile == null) lines.add('Добавьте профиль и выберите его на главном экране.');
      if (!live) lines.add('VPN выключен. Проверяется текущая сеть.');
      if (config.custom && !tun) lines.add('Правила программ и сайтов требуют режима VPN (TUN).');
      if (config.needsSelection) {
        lines.add('Откройте «Программы» и выберите приложения или верните обычные правила.');
      }
      if (router) {
        lines.add(
          await RouterDns.discover() == null
              ? 'Podkop не нашёл DNS роутера. Проверьте DNS адаптера или отключите совместимость.'
              : 'DNS роутера для Podkop найден.',
        );
      }
      try {
        final addresses = await InternetAddress.lookup('github.com').timeout(const Duration(seconds: 5));
        if (addresses.isEmpty) throw const SocketException('DNS');
        lines.add('Системный DNS отвечает.');
        try {
          final socket = await Socket.connect('github.com', 443, timeout: const Duration(seconds: 5));
          socket.destroy();
          lines.add('Соединение с GitHub на порту 443 установлено. У отдельных сайтов маршрут может отличаться.');
        } catch (_) {
          lines.add('DNS работает, но GitHub недоступен на порту 443. Проверьте правила и выбранный сервер.');
        }
      } catch (_) {
        lines.add('Не удалось получить адрес GitHub. Проверьте DNS и подключение к сети.');
      }
      lines.add('Память окна Hiddify · ${formatBytes(ProcessInfo.currentRss)}');
    }
    if (live) {
      if (local) {
        try {
          final rows = await DesktopTraffic.connections(port);
          if (snapshot) found = DesktopTraffic.routes(rows);
          lines.add('Открытых соединений · ${rows.length}');
        } catch (_) {
          lines.add('Нет ответа от локального API. Переподключите VPN и проверьте порт Clash.');
        }
      } else {
        lines.add('Для просмотра маршрутов включите локальный API Clash.');
      }
    } else if (snapshot) {
      lines.add('Подключите VPN и откройте нужное приложение.');
    }
    if (mounted) {
      setState(() {
        busy = false;
        report = lines;
        routes = found;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(activeProfileProvider).valueOrNull;
    final live = ref.watch(serviceRunningProvider);
    return ExpansionTile(
      title: const Text('Диагностика и профили'),
      leading: const Icon(Icons.monitor_heart_outlined),
      children: [
        ListTile(
          title: const Text('Проверить подключение'),
          subtitle: const Text('Режим VPN, DNS, подключение к github.com и память'),
          leading: const Icon(Icons.troubleshoot),
          onTap: busy ? null : check,
        ),
        ListTile(
          title: const Text('Маршруты программ сейчас'),
          subtitle: const Text('Снимок открытых соединений по данным ядра. Нажмите для обновления.'),
          leading: const Icon(Icons.route_outlined),
          onTap: busy ? null : () => check(snapshot: true),
        ),
        if (busy) const LinearProgressIndicator(),
        for (final text in report) ListTile(dense: true, title: Text(text)),
        if (live && routes != null)
          for (final row in (routes!.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(60))
            ListTile(dense: true, title: Text(row.key), trailing: Text(row.value.toString())),
        const RouteSlots(),
        if (profile is RemoteProfileEntity) ...[
          ListTile(
            title: const Text('Расписание обновления профиля'),
            subtitle: const Text('Изменить интервал в настройках активного профиля'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final router = GoRouter.of(context);
              Navigator.pop(context);
              router.goNamed('profileDetails', pathParameters: {'id': profile.id});
            },
          ),
          ListTile(
            title: const Text('Обновить профиль сейчас'),
            trailing: const Icon(Icons.refresh),
            onTap: ref.watch(updateProfileNotifierProvider(profile.id)).isLoading
                ? null
                : () async {
                    await ref.read(updateProfileNotifierProvider(profile.id).notifier).updateProfile(profile);
                    if (mounted) {
                      setState(
                        () => report = [
                          if (ref.read(updateProfileNotifierProvider(profile.id)).hasError)
                            'Ошибка обновления профиля. Проверьте соединение.'
                          else
                            'Обновление профиля завершено.',
                        ],
                      );
                    }
                  },
          ),
        ] else
          const ListTile(title: Text('Обновление по расписанию доступно для профилей по ссылке.')),
      ],
    );
  }
}

class RouteSlots extends ConsumerWidget {
  const RouteSlots({super.key});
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
          ).showSnackBar(const SnackBar(content: Text('Включите режим VPN (TUN), чтобы применить профиль.')));
          return;
        }
        final next = loadRoute(saved, current);
        await ref.read(WindowsAppRouting.preferences.notifier).update(next);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                ref.read(WindowsAppRouting.preferences) == next
                    ? 'Применён профиль «$name»'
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
      final entries = {...slots};
      if (action == 'delete') {
        entries.remove(name);
      } else {
        entries[name] = encodeRoute(current);
      }
      await ref.read(routePresets.notifier).update(entries);
    }

    return ExpansionTile(
      title: const Text('Профили маршрутизации'),
      subtitle: const Text('Сохраните текущие программы, сайты и режим вместе.'),
      children: [
        for (final name in routeSlots)
          Builder(
            builder: (ctx) {
              final saved = slots[name];
              final route = saved == null ? null : WindowsAppRouting.decode(saved);
              final active = saved != null && saved == encodeRoute(current) && tun;
              final label = route == null
                  ? 'Сохранить текущие правила'
                  : route.excluding
                  ? 'Исключения · ${route.targets.length}'
                  : !route.custom
                  ? 'Обычные правила'
                  : 'Программы · ${route.isSelective ? route.selected.length : 0}   Сайты · ${route.bySite ? route.targets.length : 0}';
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
