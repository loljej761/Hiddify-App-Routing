import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/widget/desktop_landscape.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_picker.dart';
import 'package:hiddify/features/common/general_pref_tiles.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/proxy/active/active_proxy_notifier.dart';
import 'package:hiddify/features/proxy/active/ip_widget.dart';
import 'package:hiddify/features/proxy/overview/proxies_overview_notifier.dart';
import 'package:hiddify/features/route_rules/notifier/rules_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/stats/notifier/stats_notifier.dart';
import 'package:hiddify/features/windows_tools/control.dart';
import 'package:hiddify/features/windows_tools/maintenance.dart';
import 'package:hiddify/features/windows_tools/network.dart';
import 'package:hiddify/features/windows_tools/ports.dart';
import 'package:hiddify/features/windows_tools/updates.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> showWindowsPanel(BuildContext context) async {
  final chooseApps = await showDialog<bool>(
    context: context,
    builder: (_) => const Dialog.fullscreen(child: WindowsPanel()),
  );
  if (chooseApps == true && context.mounted) context.goNamed('favoriteApps');
}

class ControlLayer extends ConsumerWidget {
  const ControlLayer({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final small = ref.watch(mini);
    ref.watch(updateScheduler);
    final keys = ref.watch(keyPair);
    SingleActivator binding(int index) => SingleActivator(
      LogicalKeyboardKey(keys.toLowerCase().codeUnitAt(index)),
      control: true,
      shift: true,
      includeRepeats: false,
    );
    Future<void> toggle() async {
      if (small && !ref.read(serviceRunningProvider)) {
        await ref.read(windowsControl).compact();
        if (!context.mounted) return;
      }
      if (ref.read(connectionNotifierProvider).valueOrNull?.isSwitching == false) {
        unawaited(ref.read(connectionNotifierProvider.notifier).toggleConnection());
      }
    }

    void resize() => unawaited(ref.read(windowsControl).compact());
    return CallbackShortcuts(
      bindings: {binding(1): resize, binding(0): toggle},
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: small,
            child: OverflowBox(
              minWidth: small ? 600 : null,
              maxWidth: small ? 600 : null,
              minHeight: small ? 640 : null,
              maxHeight: small ? 640 : null,
              child: child,
            ),
          ),
          if (small)
            Material(
              child: Focus(
                autofocus: true,
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      ListTile(
                        title: Text(
                          ref.watch(connectionNotifierProvider).valueOrNull?.isConnected == true
                              ? 'Подключено'
                              : ref.watch(serviceRunningProvider)
                              ? 'Ожидание сети'
                              : 'VPN отключён',
                          maxLines: 1,
                        ),
                        leading: IconButton(onPressed: toggle, icon: const Icon(Icons.power_settings_new_rounded)),
                        trailing: IconButton(
                          onPressed: resize,
                          icon: const Icon(Icons.open_in_full_rounded, semanticLabel: 'Вернуть окно'),
                        ),
                      ),
                      const LiveChart(),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class LiveChart extends ConsumerStatefulWidget {
  const LiveChart({super.key});
  @override
  ConsumerState<LiveChart> createState() => _LiveChart();
}

class _LiveChart extends ConsumerState<LiveChart> {
  final samples = <(int, int)>[];
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final info = ref.watch(statsNotifierProvider).valueOrNull;
    ref.listen(statsNotifierProvider, (_, next) {
      final s = next.valueOrNull;
      if (s == null) return;
      samples.add((s.downlink.toInt(), s.uplink.toInt()));
      if (samples.length > 60) samples.removeAt(0);
    });
    final ping = ref.watch(activeProxyNotifierProvider).valueOrNull?.urlTestDelay ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        children: [
          Wrap(
            spacing: 16,
            children: [
              Text('↓ ${formatBytes(info?.downlink.toInt() ?? 0)}/с', style: TextStyle(color: colors.primary)),
              Text('↑ ${formatBytes(info?.uplink.toInt() ?? 0)}/с', style: TextStyle(color: colors.tertiary)),
              Text(ping > 0 && ping < 65000 ? '$ping мс' : '— мс'),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 62,
            child: CustomPaint(painter: _Lines(List.of(samples), colors)),
          ),
        ],
      ),
    );
  }
}

class _Lines extends CustomPainter {
  _Lines(this.points, this.colors);
  final List<(int, int)> points;
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colors.outlineVariant
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (var i = 1; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    var peak = 1;
    for (final point in points) {
      peak = math.max(peak, math.max(point.$1, point.$2));
    }
    for (final down in [true, false]) {
      final path = Path();
      for (final (i, point) in points.indexed) {
        final x = size.width * (60 - points.length + i) / 59;
        final y = size.height * (1 - (down ? point.$1 : point.$2) / peak);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        paint
          ..strokeWidth = 2
          ..color = down ? colors.primary : colors.tertiary,
      );
    }
  }

  @override
  bool shouldRepaint(_Lines old) => true;
}

class WindowsPanel extends ConsumerStatefulWidget {
  const WindowsPanel({super.key});
  @override
  ConsumerState<WindowsPanel> createState() => _WindowsPanel();
}

class _WindowsPanel extends ConsumerState<WindowsPanel> {
  String? ping;
  Map<String, int>? traffic;
  bool probing = false;
  void note(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> probes() async {
    setState(() {
      probing = true;
      ping = 'Измерение…';
    });
    try {
      final result = await Process.run(systemTool('ping.exe'), ['-4', '-n', '6', '-w', '1300', '1.1.1.1']);
      final replies = RegExp('TTL=', caseSensitive: false).allMatches(result.stdout as String).length;
      if (mounted) setState(() => ping = 'Ответов $replies из 6 · потери ${((6 - replies) * 100 / 6).round()}%');
    } catch (_) {
      if (mounted) setState(() => ping = 'Ошибка измерения');
    } finally {
      if (mounted) setState(() => probing = false);
    }
  }

  Future<void> apps(bool exceptions) async {
    final config = ref.read(WindowsAppRouting.preferences);
    final initial = exceptions ? (config.excluding ? config.targets : <String>[]) : ref.read(onApps);
    final options = WindowsAppRouting.uniqueApps([
      ...config.favorites(ref.read(WindowsAppRouting.startupApps)),
      ...initial,
    ]);
    if (options.isEmpty) {
      note('Сначала добавьте приложения в «Избранное».');
      return;
    }
    final result = await showDialog<WindowsAppSelection>(
      context: context,
      builder: (_) => WindowsAppPicker(
        favorites: options,
        setNames: const [],
        initialName: exceptions ? 'Без VPN' : 'Автоподключение',
        initialApps: initial,
        selectionTitle: exceptions ? 'Без VPN' : 'Подключаться при запуске',
      ),
    );
    if (result == null || !mounted) return;
    if (exceptions) {
      await route(WindowsAppRoutingMode.except, result.apps);
    } else {
      await ref.read(onApps.notifier).update(result.apps);
    }
  }

  Future<void> route(WindowsAppRoutingMode mode, List<String> items) async {
    final config = ref.read(WindowsAppRouting.preferences);
    final updated = mode == WindowsAppRoutingMode.standard ? config.withMode(mode) : config.scope(mode, items);
    await ref.read(WindowsAppRouting.preferences.notifier).update(updated);
    if (mounted && ref.read(WindowsAppRouting.preferences) != updated) note('Не удалось сохранить маршрут.');
  }

  Future<void> editList(bool sites) async {
    final config = ref.read(WindowsAppRouting.preferences);
    var text = (sites ? config.sites : ref.read(trusted)).join('\n');
    String? error;
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(sites ? 'VPN для сайтов' : 'Доверенные сети Wi-Fi'),
          scrollable: true,
          content: SizedBox(
            width: 420,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sites
                      ? 'Вставьте домены или ссылки, по одной в строке. Сохранится только домен. Правило включает поддомены во всех браузерах.'
                      : 'По одному точному имени сети в строке. Регистр важен.',
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: text,
                  maxLines: 6,
                  autofocus: true,
                  decoration: InputDecoration(hintText: sites ? 'example.org' : 'Home', errorText: error),
                  onChanged: (v) => text = v,
                ),
              ],
            ),
          ),
          actions: [
            if (sites && config.bySite)
              TextButton(
                onPressed: () => Navigator.pop(ctx, <String>[]),
                child: Text(config.combined ? 'Отключить сайты' : 'К обычным правилам'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            FilledButton(
              onPressed: () {
                try {
                  final values = sites
                      ? siteInput(text)
                      : text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().toList();
                  if (sites && values.isEmpty) throw const FormatException('Введите домен');
                  Navigator.pop(ctx, values);
                } on FormatException {
                  update(() => error = 'Проверьте домен или ссылку');
                }
              },
              child: const Text('Применить'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (sites) {
      if (result.isEmpty) {
        final next = ref.read(WindowsAppRouting.preferences).pauseSites();
        await ref.read(WindowsAppRouting.preferences.notifier).update(next);
        if (mounted && ref.read(WindowsAppRouting.preferences) != next) note('Не удалось сохранить маршрут.');
      } else {
        await route(WindowsAppRoutingMode.sites, result);
      }
    } else {
      await ref.read(trusted.notifier).update(result);
    }
  }

  Widget item(String title, String hint, IconData icon, VoidCallback? action) => ListTile(
    leading: DesktopGlyph(icon),
    title: Text(title),
    subtitle: hint.isEmpty ? null : Text(hint, maxLines: 2, overflow: TextOverflow.ellipsis),
    onTap: action,
    enabled: action != null,
    trailing: const Icon(Icons.chevron_right_rounded),
  );
  Widget section(String title, IconData icon, List<Widget> children) => ExpansionTile(
    key: PageStorageKey(title),
    leading: Icon(icon),
    title: Text(title),
    shape: const Border(),
    collapsedShape: const Border(),
    children: children,
  );

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(serviceRunningProvider);
    final tun = ref.watch(ConfigOptions.serviceMode) == ServiceMode.tun;
    final config = ref.watch(WindowsAppRouting.preferences);
    final backend = ref.watch(activeProxyNotifierProvider).valueOrNull;
    final group = ref.watch(proxiesOverviewNotifierProvider).valueOrNull;
    final address = ref.watch(ipInfoNotifierProvider);
    final info = address.valueOrNull;
    final appsList = ref.watch(onApps);
    final advertisement = ref.watch(rulesNotifierProvider).where((r) => r.name == 'builtin:blockAds').firstOrNull;
    final end = ref.watch(until);
    final now = end == null ? DateTime.now() : ref.watch(localTime).valueOrNull ?? DateTime.now();
    final warning = ref.watch(notice);
    final mode = switch (config.mode) {
      WindowsAppRoutingMode.standard => 'Обычные правила',
      WindowsAppRoutingMode.selected when config.combined =>
        'Программы · ${config.selected.length}  +  сайты · ${config.sites.length}',
      WindowsAppRoutingMode.selected => 'Только приложения · ${config.selected.length}',
      WindowsAppRoutingMode.sites => 'Только сайты · ${config.targets.length}',
      WindowsAppRoutingMode.except => 'Все, кроме · ${config.targets.length}',
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('Панель VPN'),
        leading: CloseButton(onPressed: () => Navigator.pop(context)),
        actions: [
          IconButton(
            tooltip: 'Мини-окно',
            icon: const Icon(Icons.picture_in_picture_alt_rounded),
            onPressed: ref.read(windowsControl).compact,
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  clipBehavior: Clip.antiAlias,
                  color: const Color(0xff14253f),
                  child: Column(
                    children: [
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        subtitleTextStyle: Theme.of(
                          context,
                        ).textTheme.bodyMedium?.copyWith(color: const Color(0xffcedbf0), fontSize: 13, height: 1.55),
                        leading: MediaQuery.sizeOf(context).width < 480
                            ? null
                            : Icon(
                                live ? Icons.verified_user_rounded : Icons.shield_outlined,
                                color: live ? const Color(0xff76f2d6) : Colors.white70,
                              ),
                        titleTextStyle: Theme.of(
                          context,
                        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: Colors.white),
                        title: Text(
                          live
                              ? (backend?.tagDisplay.isNotEmpty == true ? backend!.tagDisplay : 'Служба запущена')
                              : 'VPN выключен',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(tun ? mode : 'Режим прокси · правила программ и сайтов неактивны'),
                        trailing: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xffa4f5dc),
                            foregroundColor: const Color(0xff12233d),
                          ),
                          child: Text(live ? 'Отключить' : 'Включить'),
                          onPressed: () => ref.read(connectionNotifierProvider.notifier).toggleConnection(),
                        ),
                      ),
                    ],
                  ),
                ),
                if (warning.isNotEmpty)
                  ListTile(
                    title: Text(warning),
                    trailing: IconButton(
                      onPressed: () => ref.read(notice.notifier).state = '',
                      icon: const Icon(Icons.close),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 20, 8, 6),
                  child: Text(
                    'Маршрутизация',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                Card(
                  child: Column(
                    children: [
                      item(
                        'VPN для программ',
                        config.isSelective && config.selected.isNotEmpty
                            ? config.selected.join(', ')
                            : 'Выберите из избранного',
                        Icons.apps_rounded,
                        () => Navigator.pop(context, true),
                      ),
                      item(
                        'VPN для сайтов',
                        config.bySite
                            ? config.sites.join(', ')
                            : config.sites.isEmpty
                            ? 'Для всех браузеров'
                            : 'Выключено · сохранено ${config.sites.length}',
                        Icons.language,
                        tun ? () => editList(true) : null,
                      ),
                      item(
                        'Все программы, кроме…',
                        config.excluding ? config.targets.join(', ') : 'Указать исключения',
                        Icons.call_split_rounded,
                        tun ? () => apps(true) : null,
                      ),
                      if (config.custom)
                        item(
                          'Вернуть обычные правила',
                          'Программы и сайты сохранятся',
                          Icons.restore,
                          () => route(WindowsAppRoutingMode.standard, []),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Card(
                  child: ExpansionTile(
                    key: const PageStorageKey('advanced-vpn'),
                    title: const Text('Дополнительные настройки'),
                    leading: const Icon(Icons.tune_rounded),
                    subtitle: end == null ? null : Text('До отключения · ${end.difference(now).inMinutes} мин'),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    children: [
                      const MaintenanceSection(),
                      const UpdateSection(),
                      section('Серверы и игровой режим', Icons.dns_outlined, [
                        const LocalPorts(),
                        item(
                          'Сервер с минимальным пингом',
                          'Автовыбор ядра для текущей группы',
                          Icons.speed_rounded,
                          group != null && group.items.any((i) => i.tag == 'lowest')
                              ? () => ref.read(activeProxyNotifierProvider.notifier).switchToLowest(group.tag)
                              : null,
                        ),
                        SwitchListTile(
                          title: const Text('Резервный сервер'),
                          subtitle: const Text(
                            'При ошибке выбранного сервера перейти на автоматическую группу с низкой задержкой.',
                          ),
                          value: ref.watch(autoBackup),
                          onChanged: ref.read(autoBackup.notifier).update,
                        ),
                        SwitchListTile(
                          title: const Text('Игровой режим'),
                          subtitle: const Text(
                            'Приоритет низкой задержки и проверка каждую минуту. После выключения сервер можно сменить вручную.',
                          ),
                          value: ref.watch(game),
                          onChanged: ref.read(game.notifier).update,
                        ),
                      ]),
                      section('Скорость и трафик', Icons.speed_rounded, [
                        const LiveChart(),
                        ListTile(
                          leading: info == null
                              ? const Icon(Icons.public)
                              : IPCountryFlag(countryCode: info.countryCode, size: 30),
                          title: Text(
                            info == null ? 'Проверить внешний IP' : '${info.ip} · ${info.countryCode}',
                            maxLines: 2,
                          ),
                          subtitle: Text(info?.city ?? 'Адрес проверочного запроса Hiddify'),
                          trailing: IconButton(
                            tooltip: 'Проверить IP',
                            onPressed: address.isLoading ? null : ref.read(ipInfoNotifierProvider.notifier).refresh,
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                        ),

                        item(
                          'Потери пакетов',
                          ping ?? '6 запросов ICMP к 1.1.1.1 по системному маршруту',
                          Icons.network_check,
                          probing ? null : probes,
                        ),
                        for (final down in [true, false])
                          item(
                            down ? 'Тест загрузки' : 'Тест отдачи',
                            '${formatBytes((down ? backend?.downloadSpeed : backend?.uploadSpeed)?.toInt() ?? 0)}/с · тест ${ref.watch(ConfigOptions.uploadTestSize)} МБ',
                            down ? Icons.download : Icons.upload,
                            live && !(down ? backend?.downloadTesting ?? false : backend?.uploadTesting ?? false)
                                ? (down
                                      ? ref.read(activeProxyNotifierProvider.notifier).downloadTest
                                      : ref.read(activeProxyNotifierProvider.notifier).uploadTest)
                                : null,
                          ),
                        item(
                          'Трафик приложений',
                          'Суммарные байты открытых соединений. Нажмите для обновления.',
                          Icons.bar_chart,
                          live && ref.watch(ConfigOptions.enableClashApi)
                              ? () async {
                                  try {
                                    final data = await DesktopTraffic.read(ref.read(ConfigOptions.clashApiPort));
                                    if (mounted) setState(() => traffic = data);
                                  } catch (_) {
                                    note('Статистика недоступна. Проверьте локальный API Clash и переподключитесь.');
                                  }
                                }
                              : null,
                        ),
                        if (live && traffic != null) ...[
                          if (traffic!.isEmpty) const ListTile(title: Text('Нет открытых соединений')),
                          for (final row in (traffic!.entries.toList()..sort((a, b) => b.value.compareTo(a.value))))
                            ListTile(dense: true, title: Text(row.key), trailing: Text(formatBytes(row.value))),
                        ],
                      ]),
                      section('Таймер и автоподключение', Icons.schedule_rounded, [
                        item(
                          'Таймер отключения',
                          end == null
                              ? 'Выключен'
                              : 'Осталось ${end.difference(now).inMinutes} мин ${end.difference(now).inSeconds % 60} с',
                          Icons.timer_outlined,
                          live
                              ? () async {
                                  final minutes = await showDialog<int>(
                                    context: context,
                                    builder: (ctx) => SimpleDialog(
                                      title: const Text('Отключить VPN через'),
                                      children: [
                                        for (final m in [15, 30, 60, 120, 240, 0])
                                          SimpleDialogOption(
                                            onPressed: () => Navigator.pop(ctx, m),
                                            child: Text(m == 0 ? 'Отменить таймер' : '$m мин'),
                                          ),
                                      ],
                                    ),
                                  );
                                  if (mounted && minutes != null) {
                                    ref.read(until.notifier).state = minutes == 0
                                        ? null
                                        : DateTime.now().add(Duration(minutes: minutes));
                                  }
                                }
                              : null,
                        ),
                        item(
                          'При запуске программы',
                          appsList.isEmpty
                              ? 'Подключить текущий маршрут VPN, пока Hiddify открыт.'
                              : appsList.join(', '),
                          Icons.apps,
                          () => apps(false),
                        ),
                        if (appsList.isNotEmpty)
                          TextButton(
                            onPressed: () => ref.read(onApps.notifier).update([]),
                            child: const Text('Отключить запуск по приложениям'),
                          ),
                        SwitchListTile(
                          title: const Text('Незнакомый Wi-Fi'),
                          subtitle: const Text(
                            'Включать текущий маршрут VPN в новой сети вне списка доверенных. Hiddify должен работать.',
                          ),
                          value: ref.watch(onWifi),
                          onChanged: ref.read(onWifi.notifier).update,
                        ),
                        item(
                          'Доверенные сети',
                          'Сохранено · ${ref.watch(trusted).length}',
                          Icons.wifi,
                          () => editList(false),
                        ),
                      ]),
                      section('Защита', Icons.shield_outlined, [
                        SwitchListTile(
                          title: const Text('Совместимость с Podkop'),
                          subtitle: Text(
                            tun && (config.isSelective || config.bySite)
                                ? 'Для прямых соединений сначала спрашивать DNS роутера. Переподключитесь после смены сети.'
                                : 'Действует в режиме VPN для выбранных программ или сайтов.',
                          ),
                          value: ref.watch(podkop),
                          onChanged: ref.read(podkop.notifier).update,
                        ),
                        if (advertisement != null)
                          SwitchListTile(
                            title: const Text('Фильтр рекламы Hiddify'),
                            subtitle: const Text('Загружает встроенные списки блокировки.'),
                            value: advertisement.enabled,
                            onChanged: (v) =>
                                ref.read(rulesNotifierProvider.notifier).updateEnabled(v, advertisement.listOrder),
                          ),
                        SwitchListTile(
                          title: const Text('Блокировать трекеры'),
                          subtitle: const Text('Локальные правила для 11 доменов аналитики и их поддоменов.'),
                          value: ref.watch(privacy),
                          onChanged: ref.read(privacy.notifier).update,
                        ),
                        SwitchListTile(
                          title: const Text('Строгая маршрутизация'),
                          subtitle: const Text('Действует, пока запущен VPN.'),
                          value: ref.watch(ConfigOptions.strictRoute),
                          onChanged: ref.read(ConfigOptions.strictRoute.notifier).update,
                        ),
                        const FirewallControls(),
                        item(
                          'Проверить DNS и IP',
                          'Открыть сторонний тест ipleak.net в браузере. Проверяется маршрут браузера.',
                          Icons.open_in_new,
                          () => launchUrl(Uri.https('ipleak.net', '/'), mode: LaunchMode.externalApplication),
                        ),
                      ]),
                      section('Вид и горячие клавиши', Icons.palette_outlined, [
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Wrap(
                            spacing: 10,
                            children: [
                              for (final color in [0xff087f7a, 0xff2258c5, 0xff8549bb, 0xffc24665, 0xffad5b05])
                                IconButton.filled(
                                  style: IconButton.styleFrom(backgroundColor: Color(color)),
                                  onPressed: () => ref.read(accent.notifier).update(color),
                                  icon: Icon(
                                    ref.watch(accent) == color ? Icons.check : Icons.palette_outlined,
                                    color: Colors.white,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        item(
                          'Мини-окно поверх других окон',
                          'Ctrl + Shift + ${ref.watch(keyPair)[1]}',
                          Icons.picture_in_picture_alt,
                          ref.read(windowsControl).compact,
                        ),
                        const ShortcutTile(),
                        const ThemeModePrefTile(),
                      ]),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
