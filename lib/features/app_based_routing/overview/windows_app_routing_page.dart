import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_picker.dart';
import 'package:hiddify/features/auto_start/notifier/auto_start_notifier.dart';
import 'package:hiddify/features/connection/model/connection_status.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/app_icon.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class WindowsAppRoutingPage extends ConsumerStatefulWidget {
  const WindowsAppRoutingPage({super.key, this.showSets = false});
  final bool showSets;
  @override
  ConsumerState<WindowsAppRoutingPage> createState() => _WindowsAppRoutingPageState();
}

enum _SetAction { edit, startup, remove }

class _WindowsAppRoutingPageState extends ConsumerState<WindowsAppRoutingPage> {
  final search = TextEditingController();
  bool saving = false;

  String tr(String ru, String en) => Localizations.localeOf(context).languageCode == 'ru' ? ru : en;
  WindowsAppRouting get current => ref.read(WindowsAppRouting.preferences);

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void saveFailed() => message(tr('Не удалось сохранить изменения.', 'Could not save your changes.'));

  Future<void> save(WindowsAppRouting value, {bool connect = false, bool stopWhenEmpty = false}) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await ref.read(WindowsAppRouting.preferences.notifier).update(value);
      if (!mounted) return;
      if (current != value) return saveFailed();
      final status = ref.read(connectionNotifierProvider);
      final running = status.valueOrNull?.isRunning == true;
      if (stopWhenEmpty && value.needsSelection && running && ref.read(ConfigOptions.serviceMode) == ServiceMode.tun) {
        await ref.read(connectionNotifierProvider.notifier).toggleConnection();
        return;
      }
      if (!connect) return;
      if (ref.read(ConfigOptions.serviceMode) != ServiceMode.tun) {
        await ref.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.tun);
        if (!mounted) return;
        if (ref.read(ConfigOptions.serviceMode) != ServiceMode.tun) return saveFailed();
      }
      // A running service picks up the single preference change via ConfigOptionNotifier.
      if (running) return;
      final latest = ref.read(connectionNotifierProvider);
      if (latest.valueOrNull is Disconnected || latest.hasError) {
        await ref.read(connectionNotifierProvider.notifier).toggleConnection();
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> setLogin(bool enabled) async {
    final service = ref.read(autoStartNotifierProvider.notifier);
    setState(() => saving = true);
    try {
      if (enabled) {
        await service.enable();
      } else {
        await service.disable();
      }
      final actual = await service.updateStatus();
      if (actual != enabled) throw StateError('Windows startup entry did not change');
    } catch (error) {
      if (mounted) message(tr('Не удалось изменить автозапуск Hiddify.', 'Could not change Hiddify startup.'));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<bool> updateLoginApps(List<String> apps) async {
    setState(() => saving = true);
    try {
      await ref.read(WindowsAppRouting.startupApps.notifier).update(apps);
      if (!mounted) return false;
      if (ref.read(WindowsAppRouting.startupApps) == apps) return true;
      saveFailed();
      return false;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> addApps() async {
    final result = await showDialog<WindowsAppSelection>(
      context: context,
      builder: (_) => WindowsAppPicker(favorites: current.pinned),
    );
    if (!mounted || result == null) return;
    search.clear();
    await save(current.addFavorites(result.apps));
  }

  Future<void> saveSets(Map<String, List<String>> sets) async {
    setState(() => saving = true);
    try {
      await ref.read(WindowsAppRouting.savedSets.notifier).update(sets);
      if (mounted && ref.read(WindowsAppRouting.savedSets) != sets) saveFailed();
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> editSet([String? name]) async {
    final sets = ref.read(WindowsAppRouting.savedSets);
    final apps = current.favorites(ref.read(WindowsAppRouting.startupApps));
    final result = await showDialog<WindowsAppSelection>(
      context: context,
      builder: (_) => WindowsAppPicker(
        favorites: apps,
        setNames: sets.keys,
        initialName: name,
        initialApps: sets[name] ?? current.selected,
      ),
    );
    if (!mounted || result == null) return;
    if (name != null) {
      final count = result.apps.length;
      final ok = await confirm(
        tr('Заменить набор «$name»?', 'Replace “$name”?'),
        tr(
          'Программы · $count. Сайты и текущий маршрут не изменятся.',
          'Apps · $count. Sites and the current route stay unchanged.',
        ),
        tr('Заменить', 'Replace'),
      );
      if (!mounted || !ok) return;
    }
    if (ref.read(WindowsAppRouting.savedSets) != sets) {
      saveFailed();
      return;
    }
    await saveSets(
      {...sets}
        ..remove(name)
        ..[result.name] = result.apps,
    );
  }

  Future<bool> confirm(String title, String detail, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Отмена', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  Future<void> setAction(String name, _SetAction action) async {
    final sets = ref.read(WindowsAppRouting.savedSets);
    switch (action) {
      case _SetAction.edit:
        await editSet(name);
      case _SetAction.startup:
        final apps = sets[name]!;
        final replace = await confirm(
          tr('Использовать «$name» при входе?', 'Use “$name” at sign-in?'),
          tr(
            'Список для входа в Windows будет заменён. Настройка автозапуска не изменится.',
            'This replaces the sign-in list and leaves the Windows startup switch unchanged.',
          ),
          tr('Заменить', 'Replace'),
        );
        if (mounted && replace) await updateLoginApps([...apps]);
      case _SetAction.remove:
        final remove = await confirm(
          tr('Удалить набор «$name»?', 'Delete “$name”?'),
          tr('Закрепления и текущее подключение сохранятся.', 'Pins and the current connection will stay as they are.'),
          tr('Удалить', 'Delete'),
        );
        if (mounted && remove) await saveSets({...sets}..remove(name));
    }
  }

  Future<void> restoreStandard() async {
    final apply = await confirm(
      tr('Вернуть обычные правила?', 'Restore standard rules?'),
      tr(
        'VPN снова будет использовать правила Hiddify. Они могут направлять через VPN и другие приложения. Закрепления и наборы сохранятся.',
        'Hiddify routing rules may send other apps through the VPN too. Pins and saved sets will be kept.',
      ),
      tr('Применить', 'Apply'),
    );
    if (mounted && apply) await save(current.withMode(WindowsAppRoutingMode.standard));
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(WindowsAppRouting.preferences);
    final sets = ref.watch(WindowsAppRouting.savedSets);
    final loginEnabled = ref.watch(autoStartNotifierProvider).valueOrNull;
    final loginApps = ref.watch(WindowsAppRouting.startupApps);
    final loginKeys = loginApps.map((name) => name.toLowerCase()).toSet();
    final connection = ref.watch(connectionNotifierProvider);
    final status = connection.valueOrNull;
    final hasProfile = ref.watch(activeProfileProvider).valueOrNull != null;
    final tun = ref.watch(ConfigOptions.serviceMode) == ServiceMode.tun;
    final selective = config.isSelective && tun;
    final active = status?.isRunning == true && selective;
    final busy = saving || connection.isLoading || (status?.isSwitching ?? false);
    final canConnect = !busy && hasProfile;
    final favorites = config.favorites(loginApps);
    final query = search.text.trim().toLowerCase();
    final visible = favorites.where((app) => app.toLowerCase().contains(query)).toList();
    final theme = Theme.of(context);

    final count = config.selected.length;
    final statusTitle = switch (status) {
      _ when !hasProfile => tr('Добавьте профиль подключения', 'Add a connection profile'),
      _ when connection.hasError => tr('Ошибка подключения', 'Connection failed'),
      Connected() when tun => tr('VPN подключён', 'VPN connected'),
      Connected() => tr('Прокси подключён', 'Proxy connected'),
      Disconnecting() => tr('Отключение…', 'Disconnecting…'),
      NoAvailableProxies() => tr('Нет доступных серверов', 'No servers available'),
      Connecting() || HotReloading() => tr('Подключение…', 'Connecting…'),
      Waiting() => tr('Ожидание ответа сервера…', 'Waiting for a server…'),
      Disconnected(connectionFailure: final _?) => tr('Ошибка подключения', 'Connection failed'),
      _ => tr('VPN отключён', 'VPN off'),
    };
    final scope = !tun
        ? tr(
            'Переключатель программы включит режим VPN. Закрепление не меняет маршрут.',
            'The app switch enables VPN mode. Pinning does not change routing.',
          )
        : config.bySite
        ? tr(
            'Сайтов через VPN · ${config.sites.length}. Можно добавить программы.',
            'VPN sites · ${config.sites.length}. You can add apps.',
          )
        : config.excluding
        ? tr('Без VPN · ', 'VPN exceptions · ') +
              config.targets.join(', ') +
              tr('. Выбор приложения заменит этот режим.', '. Selecting an app replaces this mode.')
        : !selective
        ? tr(
            'Включите VPN рядом с нужными программами. Остальные будут работать напрямую.',
            'Standard rules. Enable an app to limit the VPN to your selection.',
          )
        : count == 0
        ? tr(
            'Список пуст. Выберите приложения или верните обычные правила.',
            'Choose apps or restore standard rules to connect.',
          )
        : tr(
            'Только выбранные · $count. Остальные приложения идут напрямую.',
            'Selected apps only · $count. Other apps connect directly.',
          );
    final loginHint = loginApps.isEmpty
        ? tr('Выберите приложения для VPN при входе значком часов.', 'Use the clock to choose VPN apps at sign-in.')
        : loginEnabled == true
        ? tr('VPN при входе · ${loginApps.length}', 'VPN at sign-in · ${loginApps.length}')
        : tr(
            'Выбрано для входа · ${loginApps.length}. Автозапуск выключен.',
            'Selected for sign-in · ${loginApps.length}. Startup is off.',
          );

    return Scaffold(
      appBar: AppBar(title: Text(tr('Программы и наборы', 'Apps and sets'))),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              Card(
                color: theme.colorScheme.surfaceContainerHigh,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            status is Connected && tun ? Icons.shield_rounded : Icons.shield_outlined,
                            color: theme.colorScheme.onSurface,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              statusTitle,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        scope,
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                      if (config.custom) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            if (active)
                              FilledButton.icon(
                                icon: const Icon(Icons.power_settings_new_rounded),
                                onPressed: busy
                                    ? null
                                    : () => ref.read(connectionNotifierProvider.notifier).toggleConnection(),
                                label: Text(tr('Отключить VPN', 'Disconnect VPN')),
                              )
                            else if (config.isSelective && count > 0)
                              FilledButton.icon(
                                icon: const Icon(Icons.play_arrow_rounded),
                                onPressed: canConnect ? () => save(config, connect: true) : null,
                                label: Text(tr('Включить выбранные · $count', 'Connect selected · $count')),
                              ),
                            TextButton(
                              style: TextButton.styleFrom(foregroundColor: theme.colorScheme.primary),
                              onPressed: busy ? null : restoreStandard,
                              child: Text(tr('Обычные правила', 'Standard rules')),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: ExpansionTile(
                  key: const PageStorageKey('app-options'),
                  initiallyExpanded: widget.showSets,
                  shape: const Border(),
                  title: Text(tr('Наборы и автозапуск', 'App sets and startup')),
                  leading: const Icon(Icons.folder_outlined),
                  childrenPadding: const EdgeInsets.all(8),
                  children: [
                    Card(
                      child: SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                        title: Text(tr('Запускать Hiddify с Windows', 'Start Hiddify with Windows')),
                        subtitle: Text(
                          tr('Открывать приложение при входе в Windows', 'Open the app at Windows sign-in'),
                        ),
                        value: loginEnabled ?? false,
                        onChanged: busy || loginEnabled == null ? null : setLogin,
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.schedule_outlined),
                      title: Text(tr('VPN при входе в Windows', 'VPN at sign-in')),
                      subtitle: Text(loginHint),
                      trailing: loginApps.isEmpty
                          ? null
                          : IconButton(
                              tooltip: tr('Отключить VPN при входе', 'Disable sign-in list'),
                              icon: const Icon(Icons.clear),
                              onPressed: busy
                                  ? null
                                  : () async {
                                      final ok = await confirm(
                                        tr('Очистить список входа?', 'Clear sign-in list?'),
                                        tr(
                                          'Автозапуск Hiddify и реакция на запуск программ сохранятся.',
                                          'Hiddify startup and app triggers stay unchanged.',
                                        ),
                                        tr('Очистить', 'Clear'),
                                      );
                                      if (mounted && ok && ref.read(WindowsAppRouting.startupApps) == loginApps) {
                                        await updateLoginApps([]);
                                      }
                                    },
                            ),
                    ),
                    if (favorites.isNotEmpty || sets.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: Text(tr('Только программы', 'App sets'), style: theme.textTheme.titleMedium)),
                          TextButton.icon(
                            icon: const Icon(Icons.add_rounded, size: 18),
                            onPressed: busy || favorites.isEmpty ? null : () => editSet(),
                            label: Text(tr('Создать набор', 'New set')),
                          ),
                        ],
                      ),
                      for (final entry in sets.entries)
                        _setTile(entry.key, entry.value, active: active, busy: busy, canConnect: canConnect),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('Закреплено · ${config.pinned.length}', 'Pinned · ${config.pinned.length}'),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (favorites.isNotEmpty)
                    TextButton.icon(
                      icon: const Icon(Icons.add_rounded, size: 18),
                      onPressed: busy ? null : addApps,
                      label: Text(tr('Добавить', 'Add')),
                    ),
                ],
              ),
              if (favorites.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: FilledButton.icon(
                    onPressed: busy ? null : addApps,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(tr('Добавить приложения', 'Add apps')),
                  ),
                ),
              if (favorites.length > 4 || search.text.isNotEmpty) ...[
                const SizedBox(height: 4),
                TextField(
                  controller: search,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    hintText: tr('Поиск программ', 'Search apps'),
                    suffixIcon: search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: tr('Очистить поиск', 'Clear search'),
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () => setState(search.clear),
                          ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 4),
              ],
              if (query.isNotEmpty && visible.isEmpty)
                ListTile(title: Text(tr('Нет подходящих приложений', 'No matching apps'))),
              for (final name in visible)
                _appTile(
                  name,
                  config,
                  loginApps,
                  login: loginKeys.contains(name.toLowerCase()),
                  active: active,
                  busy: busy,
                  canConnect: canConnect,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _setTile(
    String name,
    List<String> apps, {
    required bool active,
    required bool busy,
    required bool canConnect,
  }) {
    final applied = active && current.selected.length == apps.length && apps.every(current.selected.contains);
    final detail = apps.join(', ');
    final domains = current.useApps(apps).activeVpnSites.length;
    final count = apps.length;
    final mode = domains == 0 ? tr('Только программы', 'Apps only') : tr('Программы и сайты', 'Apps and sites');
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (applied)
          Tooltip(
            message: tr('Набор выбран', 'Set selected'),
            child: Icon(Icons.check_circle_rounded, color: Theme.of(context).colorScheme.primary),
          )
        else
          Tooltip(
            message: tr('Включить набор и сохранить активные сайты', 'Apply set and keep active sites'),
            child: FilledButton.tonal(
              onPressed: canConnect ? () => save(current.useApps(apps), connect: true) : null,
              child: Text(tr('Включить', 'Connect')),
            ),
          ),
        PopupMenuButton<_SetAction>(
          enabled: !busy,
          tooltip: tr('Действия с набором', 'Set options'),
          onSelected: (action) => unawaited(setAction(name, action)),
          itemBuilder: (_) => [
            PopupMenuItem(value: _SetAction.edit, child: Text(tr('Изменить', 'Edit'))),
            PopupMenuItem(value: _SetAction.startup, child: Text(tr('Использовать при входе', 'Use at sign-in'))),
            PopupMenuItem(value: _SetAction.remove, child: Text(tr('Удалить', 'Delete'))),
          ],
        ),
      ],
    );
    final title = Text(name, maxLines: 1, overflow: TextOverflow.ellipsis);
    final counts = Text(tr('$mode · программ $count · сайтов $domains', '$mode · Apps $count · Sites $domains'));
    return Card(
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 440 || MediaQuery.textScalerOf(context).scale(14) > 18) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  counts,
                  Tooltip(
                    message: detail,
                    child: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  Align(alignment: Alignment.centerRight, child: actions),
                ],
              ),
            );
          }
          return ListTile(
            contentPadding: const EdgeInsetsDirectional.only(start: 14, end: 4),
            title: title,
            subtitle: Tooltip(message: detail, child: counts),
            trailing: actions,
          );
        },
      ),
    );
  }

  Widget _appTile(
    String name,
    WindowsAppRouting config,
    List<String> loginApps, {
    required bool login,
    required bool active,
    required bool busy,
    required bool canConnect,
  }) {
    final selected = config.isSelected(name);
    return Card(
      key: ValueKey(name.toLowerCase()),
      color: active && selected
          ? Color.alphaBlend(
              Theme.of(context).colorScheme.primary.withValues(alpha: .08),
              Theme.of(context).colorScheme.surfaceContainerLow,
            )
          : null,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 6),
        minLeadingWidth: 0,
        horizontalTitleGap: 6,
        title: Tooltip(
          message: name,
          child: Row(
            children: [
              AppIcon(name),
              const SizedBox(width: 8),
              Expanded(child: Text(name, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
        subtitle: selected && !active && config.isSelective ? Text(tr('Выбрано для VPN', 'Selected for VPN')) : null,
        leading: IconButton(
          tooltip: config.isPinned(name) ? tr('Открепить $name', 'Unpin $name') : tr('Закрепить $name', 'Pin $name'),
          icon: Icon(config.isPinned(name) ? Icons.push_pin_rounded : Icons.push_pin_outlined, size: 20),
          onPressed: busy ? null : () => save(current.pin(name)),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: login
                  ? tr('Исключить из VPN при входе', 'Disable VPN at sign-in')
                  : tr('Включать VPN при входе', 'Enable VPN at sign-in'),
              isSelected: login,
              icon: const Icon(Icons.schedule_outlined),
              selectedIcon: Icon(Icons.schedule_rounded, color: Theme.of(context).colorScheme.primary),
              onPressed: busy
                  ? null
                  : () => updateLoginApps([
                      for (final item in loginApps)
                        if (item.toLowerCase() != name.toLowerCase()) item,
                      if (!login) name,
                    ]),
            ),
            Switch(
              value: active && selected,
              onChanged: !canConnect
                  ? null
                  : (enabled) => save(
                      enabled ? config.useApps([if (active) ...config.selected, name]) : config.select(name, false),
                      connect: enabled,
                      stopWhenEmpty: !enabled,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
