import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hiddify/features/app_based_routing/data/windows_processes.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/app_icon.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

typedef WindowsAppSelection = ({String name, List<String> apps, List<String> pins});

/// Stages all changes locally. A cancelled dialog never writes preferences.
class WindowsAppPicker extends StatefulWidget {
  const WindowsAppPicker({
    super.key,
    required this.favorites,
    this.quick = false,
    this.allowPins = true,
    this.initialPins = const [],
    this.allowEmpty = false,
    this.emptyHint,
    this.hint,
    this.setNames,
    this.initialName,
    this.selectionTitle,
    this.initialApps = const [],
    this.loadApps = runningWindowsApps,
  });

  final bool quick;
  final bool allowPins;
  final List<String> initialPins;
  final bool allowEmpty;
  final String? emptyHint;
  final String? hint;
  final List<String> favorites;
  final Iterable<String>? setNames;
  final String? initialName;
  final String? selectionTitle;
  final List<String> initialApps;
  final Future<List<String>> Function() loadApps;

  @override
  State<WindowsAppPicker> createState() => _WindowsAppPickerState();
}

class _WindowsAppPickerState extends State<WindowsAppPicker> {
  late final title = TextEditingController(text: widget.initialName);
  final search = TextEditingController();
  late final favorites = {for (final app in widget.favorites) app.toLowerCase(): app};
  late final selected = {for (final app in widget.initialApps) app.toLowerCase(): app};
  late final initialKeys = widget.initialApps.map((name) => name.toLowerCase()).toSet();
  late final pins = WindowsAppRouting.uniqueApps(widget.initialPins);
  final added = <String, String>{};
  List<String> running = [];
  bool scanning = false;
  bool scanFailed = false;
  bool picking = false;
  bool onlySelected = false;
  bool get editing => widget.setNames != null;
  String tr(String ru, String en) => Localizations.localeOf(context).languageCode == 'ru' ? ru : en;

  @override
  void initState() {
    super.initState();
    if (!editing) unawaited(_refresh());
  }

  @override
  void dispose() {
    title.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (scanning) return;
    setState(() => scanning = true);
    try {
      final names = await widget.loadApps();
      if (!mounted) return;
      running = WindowsAppRouting.uniqueApps(names);
      scanFailed = false;
    } catch (_) {
      scanFailed = true;
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  void _add(Iterable<String> names) {
    final apps = WindowsAppRouting.uniqueApps(
      names,
    ).where((name) => widget.quick || !favorites.containsKey(name.toLowerCase()));
    if (apps.isEmpty) {
      _message(tr('Выберите новый файл .exe.', 'Choose a new .exe file.'));
      return;
    }
    setState(() {
      for (final app in apps) {
        added[app.toLowerCase()] = app;
        selected[app.toLowerCase()] = app;
      }
      search.clear();
    });
  }

  void _addByName(String input) {
    final key = input.toLowerCase();
    final exact = running.firstWhere((app) => app.toLowerCase() == key, orElse: () => input);
    _add([exact]);
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _browse() async {
    setState(() => picking = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['exe'],
        allowMultiple: true,
        dialogTitle: tr('Выберите приложения', 'Choose apps'),
      );
      if (mounted && result != null) _add(result.files.map((file) => file.name));
    } catch (_) {
      if (mounted) _message(tr('Не удалось открыть выбор файлов.', 'Could not open the file picker.'));
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  @override
  Widget build(BuildContext context) => ProviderScope(child: _dialog(context));
  Widget _dialog(BuildContext context) {
    final name = title.text.trim();
    final duplicate =
        widget.setNames?.any((key) => key != widget.initialName && key.toLowerCase() == name.toLowerCase()) ?? false;
    final input = search.text.trim();
    final query = input.toLowerCase();
    final manual = !editing && WindowsAppRouting.isExecutable(input);
    final existing = favorites.containsKey(query);
    final canAdd =
        manual &&
        !scanning &&
        !existing &&
        !selected.containsKey(query) &&
        !added.containsKey(query) &&
        !running.any((app) => app.toLowerCase() == query);
    final candidates = editing
        ? WindowsAppRouting.uniqueApps([...widget.favorites, ...widget.initialApps])
        : WindowsAppRouting.uniqueApps([
            ...added.values,
            ...selected.values,
            ...running,
            if (widget.quick) ...[...widget.favorites, ...pins],
          ]).where((app) => widget.quick || !favorites.containsKey(app.toLowerCase())).toList();
    final pinsByKey = {for (final app in pins) app.toLowerCase(): app};
    final rank = {for (final (i, app) in pins.indexed) app.toLowerCase(): i};
    candidates.sort((a, b) {
      if (widget.quick) {
        final order = (rank[a.toLowerCase()] ?? pins.length).compareTo(rank[b.toLowerCase()] ?? pins.length);
        if (order != 0) return order;
        final activeA = initialKeys.contains(a.toLowerCase());
        if (activeA != initialKeys.contains(b.toLowerCase())) return activeA ? -1 : 1;
      }
      final first = added.containsKey(a.toLowerCase());
      final second = added.containsKey(b.toLowerCase());
      if (first != second) return first ? -1 : 1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    final visible = candidates.where((app) {
      final key = app.toLowerCase();
      return key.contains(query) && (!onlySelected || selected.containsKey(key));
    }).toList();
    final valid =
        (selected.isNotEmpty || widget.allowEmpty || (widget.quick && !listEquals(pins, widget.initialPins))) &&
        !picking &&
        (!editing || (name.isNotEmpty && !duplicate));
    final colors = Theme.of(context).colorScheme;
    Widget buildItem(BuildContext context, int index) {
      final app = visible[index];
      final key = app.toLowerCase();
      final tile = CheckboxListTile(
        key: ValueKey(key),
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 6),
        secondary: UncontrolledProviderScope(
          container: ProviderScope.containerOf(context, listen: false),
          child: AppIcon(app),
        ),
        title: Text(
          widget.quick ? app.substring(0, app.length - 4) : app,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        value: selected.containsKey(key),
        onChanged: (value) => setState(() {
          if (value == true) {
            selected[key] = app;
          } else {
            selected.remove(key);
          }
        }),
      );

      if (!widget.quick || !widget.allowPins) return tile;
      final pinned = rank.containsKey(key);
      return Row(
        key: ValueKey('row-$key'),
        children: [
          SizedBox(
            width: 28,
            child: pinned
                ? ReorderableDragStartListener(
                    index: index,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Tooltip(
                        message: tr('Перетащите для сортировки', 'Drag to reorder'),
                        child: Icon(Icons.drag_indicator_rounded, size: 19, color: colors.onSurfaceVariant),
                      ),
                    ),
                  )
                : null,
          ),
          Expanded(child: tile),
          IconButton(
            tooltip: pinned ? tr('Открепить $app', 'Unpin $app') : tr('Закрепить $app', 'Pin $app'),
            icon: Icon(
              pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              size: 18,
              color: pinned ? colors.primary : colors.onSurfaceVariant,
            ),
            onPressed: () => setState(() {
              if (pinned) {
                pins.removeAt(rank[key]!);
              } else {
                pins.add(app);
              }
            }),
          ),
        ],
      );
    }

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 500,
        height: 565,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.selectionTitle ??
                          (editing
                              ? (widget.initialName == null
                                    ? tr('Новый набор', 'New set')
                                    : tr('Изменить набор', 'Edit set'))
                              : tr('Закрепить программы', 'Pin apps')),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: tr('Закрыть', 'Close'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              if (widget.hint != null && selected.keys.any(WindowsAppRouting.isBrowser))
                Text(
                  tr(
                    'Весь выбранный браузер пойдёт через VPN, включая сайты вне списка.',
                    'The selected browser will use VPN for all sites, including unlisted sites.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (widget.hint != null)
                Text(
                  selected.isEmpty && widget.emptyHint != null ? widget.emptyHint! : widget.hint!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                )
              else if (widget.selectionTitle != null)
                const SizedBox.shrink()
              else if (editing) ...[
                const SizedBox(height: 8),
                TextField(
                  autofocus: true,
                  controller: title,
                  maxLength: 40,
                  decoration: InputDecoration(
                    isDense: true,
                    counterText: '',
                    labelText: tr('Название набора', 'Set name'),
                    errorText: duplicate ? tr('Такой набор уже есть', 'This name is in use') : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                if (widget.initialName == null)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final suggestion in [tr('Игры', 'Games'), tr('Работа', 'Work'), tr('Браузер', 'Browser')])
                        if (!widget.setNames!.contains(suggestion))
                          ActionChip(label: Text(suggestion), onPressed: () => setState(() => title.text = suggestion)),
                    ],
                  ),
              ],
              Text(
                tr(
                  'Одинаковые имена .exe объединяются, даже из разных папок.',
                  'The same .exe name covers all installations, even in different folders.',
                ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: search,
                autofocus: !editing,
                onChanged: (_) => setState(() {}),
                onSubmitted: manual && !scanning && !selected.containsKey(query) && (!existing || widget.quick)
                    ? (_) => _addByName(favorites[query] ?? input)
                    : null,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded),
                  helperText: manual && canAdd
                      ? tr('Сохранится введённый регистр', 'Letter case will be preserved')
                      : null,
                  hintText: editing ? tr('Поиск', 'Search') : tr('Поиск или имя.exe', 'Search or enter app.exe'),
                  suffixIcon: search.text.isEmpty
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (canAdd)
                              IconButton(
                                tooltip: tr('Добавить по имени', 'Add by name'),
                                icon: const Icon(Icons.add_rounded),
                                onPressed: () => _addByName(input),
                              ),
                            IconButton(
                              tooltip: tr('Очистить поиск', 'Clear search'),
                              icon: const Icon(Icons.clear_rounded),
                              onPressed: () => setState(search.clear),
                            ),
                          ],
                        ),
                ),
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 440 || MediaQuery.textScalerOf(context).scale(14) > 17;
                  return Row(
                    children: [
                      if (!editing)
                        TextButton.icon(
                          onPressed: picking ? null : _browse,
                          icon: const Icon(Icons.folder_open_rounded, size: 18),
                          label: Text(compact ? '.exe' : tr('Файлы .exe', 'Browse .exe')),
                        ),
                      const Spacer(),
                      FilterChip(
                        tooltip: tr('Показать выбранные', 'Show selected apps'),
                        avatar: compact ? const Icon(Icons.check_rounded, size: 16) : null,
                        label: Text(
                          compact
                              ? selected.length.toString()
                              : tr('Выбрано · ${selected.length}', 'Selected · ${selected.length}'),
                        ),
                        selected: onlySelected,
                        showCheckmark: false,
                        onSelected: (value) => setState(() {
                          onlySelected = value;
                          search.clear();
                        }),
                      ),
                      if (!editing)
                        IconButton(
                          tooltip: tr('Обновить список', 'Refresh list'),
                          onPressed: scanning ? null : _refresh,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                    ],
                  );
                },
              ),
              if (scanning) const LinearProgressIndicator(minHeight: 2) else const Divider(height: 2),
              if (scanFailed)
                Text(
                  tr(
                    'Не удалось получить список. Укажите файл или имя.',
                    'Unable to list processes. Browse or enter a name.',
                  ),
                  style: TextStyle(color: colors.error),
                ),
              Expanded(
                child: visible.isEmpty
                    ? Center(
                        child: Text(
                          scanning
                              ? tr('Поиск приложений…', 'Looking for apps…')
                              : manual && existing
                              ? tr('Уже закреплено', 'Already pinned')
                              : canAdd
                              ? tr('Нажмите + или Enter, чтобы добавить.', 'Press + or Enter to add.')
                              : tr('Нет подходящих приложений', 'No matching apps'),
                          textAlign: TextAlign.center,
                        ),
                      )
                    : widget.quick && widget.allowPins
                    ? ReorderableListView.builder(
                        itemCount: visible.length,
                        buildDefaultDragHandles: false,
                        onReorder: (from, to) {
                          final shown = visible
                              .where((app) => rank.containsKey(app.toLowerCase()))
                              .map((e) => e.toLowerCase())
                              .toList();
                          if (from >= shown.length) return;
                          if (to > from) to--;
                          final moving = shown.removeAt(from);
                          shown.insert(to.clamp(0, shown.length), moving);
                          var i = 0;
                          final slots = shown.toSet();
                          setState(() {
                            for (var j = 0; j < pins.length; j++) {
                              if (slots.contains(pins[j].toLowerCase())) pins[j] = pinsByKey[shown[i++]]!;
                            }
                          });
                        },
                        itemBuilder: buildItem,
                      )
                    : ListView.builder(itemCount: visible.length, itemBuilder: buildItem),
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Отмена', 'Cancel'))),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: valid
                        ? () =>
                              Navigator.pop(context, (name: name, apps: selected.values.toList(), pins: pins.toList()))
                        : null,
                    child: Text(
                      widget.quick
                          ? (selected.isEmpty && widget.allowEmpty && widget.initialApps.isNotEmpty
                                ? tr('Отключить', 'Disable')
                                : tr('Сохранить', 'Save'))
                          : editing
                          ? tr('Сохранить', 'Save')
                          : tr('Добавить', 'Add'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
