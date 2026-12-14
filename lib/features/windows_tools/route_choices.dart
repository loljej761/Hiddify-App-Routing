import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hiddify/core/widget/desktop_landscape.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/maintenance.dart';
import 'package:hiddify/features/windows_tools/site_icon.dart';
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';

class RouteChoices extends StatelessWidget {
  const RouteChoices({
    super.key,
    required this.config,
    required this.tun,
    required this.programs,
    required this.web,
    required this.exceptions,
    required this.reset,
  });
  final WindowsAppRouting config;
  final bool tun;
  final VoidCallback programs;
  final VoidCallback web;
  final VoidCallback exceptions;
  final VoidCallback reset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget row(IconData icon, String name, String hint, int active, VoidCallback? open) {
      final enabled = tun && active > 0;
      return ListTile(
        contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 12),
        leading: DesktopGlyph(icon, active: enabled),
        title: Text(name),
        subtitle: Text(hint),
        enabled: open != null,
        onTap: open,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (enabled)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: colors.primary.withValues(alpha: .11),
                ),
                child: Text(
                  '$active',
                  style: theme.textTheme.labelLarge?.copyWith(color: colors.primary, fontWeight: FontWeight.w700),
                ),
              ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      );
    }

    final summary = !tun
        ? 'Для выбора программ и сайтов нужен режим VPN (TUN).'
        : config.excluding
        ? 'Исключённые программы и сайты подключаются напрямую. Остальные используют VPN.'
        : config.needsSelection
        ? 'Выберите хотя бы одну программу или верните обычные правила.'
        : config.combined
        ? 'Только выбранные программы и сайты. Остальное — напрямую.'
        : config.bySite
        ? 'Только выбранные сайты во всех браузерах. Остальное — напрямую.'
        : config.isSelective
        ? 'Только выбранные программы. Остальное — напрямую.'
        : 'Сейчас действуют обычные правила профиля.';
    final sites = config.bySite ? config.sites.length : 0;
    final apps = config.isSelective ? config.selected.length : 0;
    final except = config.excluding ? config.targets.length : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 20, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Что идёт через VPN', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(summary, style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
            ],
          ),
        ),
        Card(
          child: Column(
            children: [
              row(Icons.apps_rounded, 'Программы', apps > 0 ? 'Изменить список' : 'Выбрать приложения', apps, programs),
              const Divider(indent: 72, endIndent: 16, height: 1),
              row(
                Icons.language_rounded,
                'Сайты',
                config.excluding && config.directSites.isNotEmpty
                    ? 'Без VPN · ${config.directSites.length}'
                    : sites > 0
                    ? 'Изменить список'
                    : config.sites.isNotEmpty
                    ? 'Сохранено · ${config.sites.length} · выключено'
                    : 'Добавить ссылку или домен',
                sites,
                tun ? web : null,
              ),
              const Divider(indent: 72, endIndent: 16, height: 1),
              row(Icons.call_split_rounded, 'Исключения', 'Программы без VPN', except, tun ? exceptions : null),
            ],
          ),
        ),
        if (config.custom)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: reset,
              icon: const Icon(Icons.restore_rounded, size: 18),
              label: const Text('Вернуть обычные правила'),
            ),
          ),
      ],
    );
  }
}

class SiteEditor extends StatefulWidget {
  const SiteEditor({super.key, required this.config, this.bridge, this.scan, this.automatic = false, this.toggle});
  final TabBridge? bridge;
  final WindowsScan? scan;
  final bool automatic;
  final ValueChanged<bool>? toggle;
  final WindowsAppRouting config;
  @override
  State<SiteEditor> createState() => _SiteEditorState();
}

class _SiteEditorState extends State<SiteEditor> {
  final input = TextEditingController();
  final scroll = ScrollController();
  late final bridge = widget.bridge ?? TabBridge.instance;
  late final vpnSites = widget.config.sites.toSet();
  late final directSites = widget.config.directSites.toSet();
  late bool direct = widget.config.excluding;
  Set<String> get sites => direct ? directSites : vpnSites;
  List<String> get initial => direct ? widget.config.directSites : widget.config.sites;
  String? error;
  @override
  void dispose() {
    scroll.dispose();
    input.dispose();
    super.dispose();
  }

  bool add() {
    if (input.text.trim().isEmpty) return true;
    try {
      final entries = siteInput(input.text);
      if (entries.isEmpty) throw const FormatException();
      setState(() {
        sites.addAll(entries);
        input.clear();
        error = null;
      });
      return true;
    } on FormatException {
      setState(() => error = 'Проверьте адрес. Например, example.org');
      return false;
    }
  }

  void save() {
    if (!add()) return;
    final old = widget.config;
    final config = WindowsAppRouting(
      mode: old.mode,
      selected: old.selected,
      pinned: old.pinned,
      targets: old.bySite ? vpnSites.toList() : old.targets,
      savedSites: vpnSites.toList(),
      directSites: directSites.toList(),
    );
    if (direct) {
      if (sites.isEmpty && initial.isEmpty) {
        setState(() => error = 'Введите домен для исключения');
        return;
      }
      Navigator.pop(context, config.exceptSites(sites.toList()));
      return;
    }
    if (sites.isNotEmpty) {
      Navigator.pop(context, config.scope(WindowsAppRoutingMode.sites, sites.toList()));
    } else if (old.sites.isNotEmpty) {
      final base = old.pauseSites();
      Navigator.pop(
        context,
        WindowsAppRouting(
          mode: base.mode,
          selected: base.selected,
          pinned: base.pinned,
          directSites: directSites.toList(),
          targets: base.targets,
        ),
      );
    } else {
      setState(() => error = 'Введите домен или вставьте ссылку');
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    final theme = Theme.of(context);
    final pending = input.text.trim().isNotEmpty;
    final preview = {...sites};
    if (pending) {
      try {
        preview.addAll(siteInput(input.text));
      } on FormatException {
        /* Wait for the complete address. */
      }
    }
    final visibleSites = sites.toList().reversed.toList(growable: false);
    final clearing = !pending && sites.isEmpty && initial.isNotEmpty;
    final surface = DialogTheme.of(context).backgroundColor ?? theme.colorScheme.surfaceContainerHigh;
    Widget edge(bool top) => Positioned(
      top: top ? 0 : null,
      bottom: top ? null : 0,
      left: 0,
      right: 12,
      height: 20,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: top ? Alignment.topCenter : Alignment.bottomCenter,
              end: top ? Alignment.bottomCenter : Alignment.topCenter,
              colors: [surface, surface.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
    return Dialog(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 520,
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxHeight < 460;
            final header = Padding(
              padding: EdgeInsets.fromLTRB(20, compact ? 10 : 18, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.scan == null)
                    Text('Сайты через VPN', style: theme.textTheme.titleLarge)
                  else
                    SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: false, label: Text('Через VPN')),
                        ButtonSegment(value: true, label: Text('Без VPN')),
                      ],
                      selected: {direct},
                      onSelectionChanged: (v) {
                        if (!add()) return;
                        setState(() {
                          direct = v.single;
                          error = null;
                        });
                      },
                    ),
                  if (!compact) ...[
                    const SizedBox(height: 6),
                    Text('Правило действует и для поддоменов во всех браузерах.', style: theme.textTheme.bodyMedium),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: input,
                    autofocus: true,
                    minLines: 1,
                    maxLines: 3,
                    onChanged: (_) => setState(() => error = null),
                    onSubmitted: (_) => add(),
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      hintText: 'example.org',
                      border: const OutlineInputBorder(),
                      errorText: error,
                      errorMaxLines: 2,
                      suffixIcon: IconButton(
                        tooltip: pending ? 'Добавить' : 'Вставить',
                        icon: Icon(pending ? Icons.add_rounded : Icons.content_paste_rounded),
                        onPressed: () async {
                          if (pending) {
                            add();
                            return;
                          }
                          final data = await Clipboard.getData(Clipboard.kTextPlain);
                          if (!mounted || input.text.isNotEmpty) return;
                          input.text = data?.text ?? '';
                          if (input.text.trim().isEmpty) {
                            setState(() => error = 'В буфере обмена нет текста');
                            return;
                          }
                          add();
                        },
                      ),
                    ),
                  ),
                ],
              ),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!compact) header,
                if (!compact) const Divider(height: 1),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                      child: Scrollbar(
                        controller: scroll,
                        thumbVisibility: true,
                        child: Stack(
                          children: [
                            CustomScrollView(
                              controller: scroll,
                              shrinkWrap: true,
                              slivers: [
                                const SliverToBoxAdapter(child: SizedBox(height: 14)),
                                if (compact) SliverToBoxAdapter(child: header),
                                SliverPadding(
                                  padding: const EdgeInsets.fromLTRB(16, 0, 20, 16),
                                  sliver: SliverMainAxisGroup(
                                    slivers: [
                                      if (direct)
                                        const SliverToBoxAdapter(
                                          child: Text(
                                            'Эти сайты и их поддомены пойдут напрямую. Остальной трафик — через VPN, кроме исключённых программ.',
                                          ),
                                        )
                                      else
                                        BrowserHints(
                                          scan: widget.scan,
                                          automatic: widget.automatic,
                                          toggle: widget.toggle,
                                          bridge: bridge,
                                          sites: preview,
                                          add: (host) => setState(() {
                                            sites.add(host);
                                            error = null;
                                          }),
                                        ),
                                      if (sites.isNotEmpty) ...[
                                        const SliverToBoxAdapter(child: Divider(height: 20)),
                                        SliverToBoxAdapter(
                                          child: Text(
                                            'В списке · ${sites.length}',
                                            style: theme.textTheme.labelLarge?.copyWith(
                                              color: theme.colorScheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                        SliverList.builder(
                                          itemCount: sites.length,
                                          itemBuilder: (context, index) {
                                            final site = visibleSites[index];
                                            return ListTile(
                                              dense: true,
                                              contentPadding: EdgeInsets.zero,
                                              leading: ListenableBuilder(
                                                listenable: bridge,
                                                builder: (context, _) => SiteIcon(
                                                  site,
                                                  bytes: bridge.pages
                                                      .where((page) => page.host == site)
                                                      .firstOrNull
                                                      ?.icon,
                                                ),
                                              ),
                                              title: Text(site, maxLines: 2, overflow: TextOverflow.ellipsis),
                                              trailing: IconButton(
                                                tooltip: 'Убрать $site',
                                                icon: const Icon(Icons.close_rounded, size: 18),
                                                onPressed: () => setState(() => sites.remove(site)),
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                      SliverToBoxAdapter(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            if (!direct && config.excluding && !clearing)
                                              const Text('При сохранении сайты заменят режим исключений.'),
                                            if (clearing) const Text('Список будет очищен после сохранения.'),
                                            if (!direct &&
                                                config.bySite &&
                                                !pending &&
                                                sites.length == config.sites.length &&
                                                sites.containsAll(config.sites))
                                              Align(
                                                alignment: Alignment.centerLeft,
                                                child: TextButton.icon(
                                                  icon: const Icon(Icons.pause_circle_outline_rounded, size: 18),
                                                  label: const Text('Отключить, сохранив список'),
                                                  onPressed: () => Navigator.pop(context, config.pauseSites()),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            edge(true),
                            edge(false),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      children: [
                        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: save,
                          child: Text(
                            clearing
                                ? 'Очистить список'
                                : (direct ? config.excluding : config.bySite)
                                ? 'Сохранить'
                                : 'Применить',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
