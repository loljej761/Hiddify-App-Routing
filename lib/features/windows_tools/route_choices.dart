import 'package:flutter/foundation.dart' show mapEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hiddify/core/widget/desktop_landscape.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/browser_sites.dart';
import 'package:hiddify/features/windows_tools/editor_close.dart';
import 'package:hiddify/features/windows_tools/hidden_sites.dart';
import 'package:hiddify/features/windows_tools/maintenance.dart';
import 'package:hiddify/features/windows_tools/service_search.dart';
import 'package:hiddify/features/windows_tools/site_groups.dart';
import 'package:hiddify/features/windows_tools/site_icon.dart';
import 'package:hiddify/features/windows_tools/site_input.dart'
    show SiteBatch, coveringDomain, displayDomain, mixedAlphabet, publicSuffix;
import 'package:hiddify/features/windows_tools/site_scan.dart';
import 'package:hiddify/features/windows_tools/site_strings.dart';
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
    required this.switchMode,
  });
  final WindowsAppRouting config;
  final bool tun;
  final VoidCallback programs;
  final VoidCallback web;
  final VoidCallback exceptions;
  final VoidCallback reset;
  final ValueChanged<bool> switchMode;

  @override
  Widget build(BuildContext context) {
    final tr = siteStrings(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Future<void> edit(VoidCallback open) async {
      if (!tun) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr.setup),
            content: Text(tr.proxyNote),
            scrollable: true,
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr.cancel)),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr.configure)),
            ],
          ),
        );
        if (proceed != true || !context.mounted) return;
      }
      open();
    }

    Widget row(IconData icon, String name, String hint, int active, VoidCallback? open) {
      final enabled = tun && active > 0;
      return ListTile(
        contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 12),
        leading: DesktopGlyph(icon, active: enabled),
        title: Text(name),
        subtitle: Text(tun ? hint : tr.saved(value: active)),
        enabled: open != null,
        onTap: open == null ? null : () => edit(open),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (enabled)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: colors.primaryContainer),
                child: Text(
                  '$active',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      );
    }

    final summary = !tun
        ? tr.proxy
        : config.excluding
        ? tr.exclusions
        : config.needsSelection
        ? tr.choose
        : config.combined
        ? tr.selective
        : config.bySite
        ? tr.sitesOnly
        : config.isSelective
        ? tr.appsOnly
        : tr.profile;
    final sites = config.bySite ? config.sites.length : 0;
    final apps = config.isSelective ? config.selected.length : 0;
    final except = config.excluding ? config.directApps.length : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          children: [
            for (final item in [
              (tr.byProfile, !config.custom, reset),
              (tr.selected, config.custom && !config.excluding, () => switchMode(false)),
              (tr.except, config.excluding, () => switchMode(true)),
            ])
              ChoiceChip(
                label: Text(item.$1),
                selected: item.$2,
                showCheckmark: true,
                selectedColor: colors.primaryContainer,
                checkmarkColor: colors.onPrimaryContainer,
                labelStyle: TextStyle(color: item.$2 ? colors.onPrimaryContainer : colors.onSurface),
                onSelected: (on) {
                  if (on) edit(item.$3);
                },
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
          child: Text(summary, style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
        ),
        Card(
          child: Column(
            children: [
              row(
                Icons.apps_rounded,
                tr.apps,
                config.excluding
                    ? tr.direct
                    : apps > 0
                    ? tr.vpn
                    : tr.chooseApps,
                config.excluding ? except : apps,
                config.excluding ? exceptions : programs,
              ),
              const Divider(indent: 72, endIndent: 16, height: 1),
              row(
                Icons.language_rounded,
                tr.sites,
                config.excluding
                    ? tr.direct
                    : sites > 0
                    ? tr.vpn
                    : config.sites.isNotEmpty
                    ? tr.inactive(value: config.sites.length)
                    : tr.addLink,
                config.excluding ? config.directSites.length : sites,
                web,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class SiteEditor extends StatefulWidget {
  const SiteEditor({
    super.key,
    required this.config,
    this.initialDirect,
    this.hidden = const [],
    this.saveHidden,
    this.observe,
    this.discover = false,
    this.discoveryPort,
    this.discoveryRunning = false,
    this.discoveryReader,
    this.onRemoveVpnSite,
    this.bridge,
    this.scan,
    this.automatic = false,
    this.toggle,
  });
  final List<String> hidden;
  final ChangeHiddenSite? saveHidden;
  final bool discover;
  final int? discoveryPort;
  final bool discoveryRunning;
  final Future<List<dynamic>> Function()? discoveryReader;
  final bool? initialDirect;
  final Future<Set<String>?> Function(List<String>)? observe;
  final ValueChanged<String>? onRemoveVpnSite;
  final TabBridge? bridge;
  final WindowsScan? scan;
  final bool automatic;
  final ValueChanged<bool>? toggle;
  final WindowsAppRouting config;
  @override
  State<SiteEditor> createState() => _SiteEditorState();
}

class _SiteEditorState extends State<SiteEditor> {
  TranslationsSiteEditorEn get tr => siteStrings(context);
  final input = TextEditingController();
  final inputFocus = FocusNode(debugLabel: "Site address");
  final scroll = ScrollController();
  late final bridge = widget.bridge ?? TabBridge.instance;
  late final linked = Map<String, List<String>>.of(widget.config.linkedSites);
  late final grouped = widget.config.groupedSites.toSet();
  late final vpnSites = widget.config.sites.toSet();
  late final directSites = widget.config.directSites.toSet();
  late bool automatic = widget.automatic;
  late bool direct = widget.initialDirect ?? widget.config.excluding;
  Set<String> get sites => direct ? directSites : vpnSites;
  List<String> get initial => direct ? widget.config.directSites : widget.config.sites;
  String Function(TranslationsSiteEditorEn)? error;
  bool savedExpanded = false;
  late List<String> hidden = widget.hidden;
  @override
  void didUpdateWidget(covariant SiteEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.hidden, oldWidget.hidden)) hidden = widget.hidden;
  }

  bool writingHidden = false;
  Future<bool> changeHidden(String host, bool hide) async {
    if (writingHidden || widget.saveHidden == null) return false;
    writingHidden = true;
    try {
      final updated = await widget.saveHidden!(host, hide);
      if (updated == null) return false;
      if (mounted) setState(() => hidden = updated);
      return true;
    } catch (_) {
      return false;
    } finally {
      writingHidden = false;
    }
  }

  Future<void> hideSite(String host) async {
    final query = input.text;
    final ok = await changeHidden(host, true);
    if (!mounted) return;
    if (!ok) {
      setState(() => error = (tr) => tr.hiddenError);
    } else if (query.isNotEmpty &&
        input.text == query &&
        searchServices(query, sites).every((hit) => hiddenSuggestion(hit.host, hidden))) {
      setState(() {
        input.clear();
        keptMatches = null;
        error = null;
      });
    }
  }

  Future<void> showHidden() => showDialog<void>(
    context: context,
    builder: (_) => HiddenSitesDialog(sites: hidden, restore: (site) => changeHidden(site, false)),
  );

  String? duplicate;
  List<ServiceMatch>? keptMatches;
  void pick(ServiceMatch hit, List<ServiceMatch> results) {
    if (hit.saved || sites.contains(hit.host)) {
      setState(() {
        savedExpanded = true;
        duplicate = hit.host;
        input.clear();
        keptMatches = null;
        error = null;
      });
      if (scroll.hasClients) scroll.jumpTo(0);
      return;
    }
    if (!direct && siteGroups.containsKey(hit.host)) {
      setState(() {
        grouped.add(hit.host);
        sites.add(hit.host);
        if (results.length == 1) {
          input.clear();
          keptMatches = null;
        } else {
          keptMatches = results;
        }
        error = null;
      });
      return;
    }
    if (results.length == 1 || hit.host.contains('xn--')) {
      input.text = hit.host;
      add();
      return;
    }
    setState(() {
      keptMatches = results;
      sites.add(hit.host);
      duplicate = null;
      error = null;
    });
  }

  @override
  void initState() {
    super.initState();
    inputFocus.onKeyEvent = (_, event) {
      if (event.logicalKey != LogicalKeyboardKey.enter && event.logicalKey != LogicalKeyboardKey.numpadEnter) {
        return KeyEventResult.ignored;
      }
      if (!input.value.composing.isCollapsed || HardwareKeyboard.instance.isShiftPressed) return KeyEventResult.ignored;
      if (event is KeyDownEvent && !confirming) add();
      return KeyEventResult.handled;
    };
    EditorClose.register(nativeClose);
  }

  Future<void> nativeClose() async {
    if (!mounted || confirming) return;
    if (ModalRoute.of(context)?.isCurrent == true) {
      await exitEditor();
    } else {
      await Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    EditorClose.unregister(nativeClose);
    scroll.dispose();
    inputFocus.dispose();
    input.dispose();
    super.dispose();
  }

  TextEditingValue pasted(TextEditingValue old, TextEditingValue value) {
    if (value.text.length - old.text.length < 2 || !value.text.contains(RegExp('[/?:#]'))) return value;
    try {
      final batch = SiteBatch(value.text, sites);
      final host = batch.total == 1 ? batch.all.singleOrNull : null;
      if (host != null) {
        return TextEditingValue(
          text: host,
          selection: TextSelection.collapsed(offset: host.length),
        );
      }
    } on FormatException {
      // Keep invalid input editable.
    }
    return value;
  }

  Future<bool> add() async {
    if (keptMatches != null) {
      setState(() {
        keptMatches = null;
        input.clear();
      });
      return true;
    }
    if (input.text.trim().isEmpty) return true;
    final batch = SiteBatch(input.text, sites);
    if (batch.all.isEmpty) {
      setState(() => error = searchServices(input.text, sites).isEmpty ? (tr) => tr.invalid : (tr) => tr.chooseService);
      return false;
    }
    final entries = batch.total > 1 ? batch.fresh : batch.all;
    final international = [
      for (final entry in entries)
        if (displayDomain(entry) != entry) '${displayDomain(entry)} · $entry',
    ];
    if (batch.total > 1 || international.isNotEmpty) {
      final mixed = entries.any((host) => mixedAlphabet(displayDomain(host)));
      final message = [batchSummary(batch, tr), if (mixed) tr.mixed, ...international].join('\n');
      if (!await confirm(
            mixed ? tr.similar : tr.review,
            message,
            entries.isEmpty ? tr.ok : tr.addCount(value: entries.length),
          ) ||
          !mounted ||
          entries.isEmpty) {
        return false;
      }
    }
    setState(() {
      duplicate = entries.length == 1 && sites.contains(entries.first) ? entries.first : null;
      if (duplicate != null) savedExpanded = true;
      sites.addAll(entries);
      input.clear();
      error = null;
    });
    return true;
  }

  final removed = <bool, ({String site, int index})>{};
  bool confirming = false;
  bool get dirty =>
      input.text.trim().isNotEmpty ||
      automatic != widget.automatic ||
      direct != (widget.initialDirect ?? widget.config.excluding) ||
      !mapEquals(linked, widget.config.linkedSites) ||
      !setEquals(grouped, widget.config.groupedSites.toSet()) ||
      !setEquals(vpnSites, widget.config.sites.toSet()) ||
      !setEquals(directSites, widget.config.directSites.toSet());

  Future<bool> confirm(String title, String message, String action) async {
    if (confirming) return false;
    confirming = true;
    try {
      return await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(title),
              content: Text(message),
              scrollable: true,
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr.edit)),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
              ],
            ),
          ) ??
          false;
    } finally {
      confirming = false;
    }
  }

  Future<void> exitEditor() async {
    if (dirty && !await confirm(tr.discardTitle, tr.discardNote, tr.discard)) {
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  void undoRemoval() {
    final last = removed.remove(direct);
    if (last == null || sites.contains(last.site)) return;
    final restored = sites.toList()..insert(last.index.clamp(0, sites.length), last.site);
    setState(() {
      sites
        ..clear()
        ..addAll(restored);
    });
  }

  Set<String> get opposite => direct ? vpnSites : directSites;
  String? coverage(String host) {
    final other = coveringDomain(host, opposite);
    if (other != null) {
      final active = direct ? widget.config.bySite : widget.config.excluding;
      final route = direct ? tr.through : tr.without;
      return tr.includes(
        domain: other,
        status: active ? route : tr.offRoute(route: route),
      );
    }
    final own = coveringDomain(host, sites);
    if (own == null) return null;
    final active = direct ? widget.config.excluding : widget.config.bySite;
    return tr.includes(
      domain: own,
      status: !initial.contains(own)
          ? tr.draft
          : !active
          ? tr.off
          : direct
          ? tr.without
          : tr.through,
    );
  }

  Future<void> save() async {
    if (!await add() || !mounted) return;
    if (sites.isEmpty && initial.isEmpty) return;
    final broad = sites
        .where(publicSuffix)
        .where((site) => !initial.contains(site) || !(direct ? widget.config.excluding : widget.config.bySite))
        .toList();
    if (broad.isNotEmpty) {
      if (!await confirm(tr.shared, tr.sharedNote(domains: broad.join(', ')), tr.saveAll) || !mounted) {
        return;
      }
    }
    final switching = direct ? widget.config.bySite : widget.config.excluding;
    final overlap = sites
        .where((host) => switching || !initial.contains(host))
        .where((host) => coveringDomain(host, opposite) != null || opposite.any((s) => s.endsWith('.$host')))
        .firstOrNull;
    if (overlap != null) {
      final destination = direct ? tr.without : tr.through;
      if (!await confirm(tr.overlap(value: overlap), tr.conflict(value: destination), tr.route(value: destination)) ||
          !mounted) {
        return;
      }
    }
    if (sites.isEmpty && initial.isNotEmpty) {
      if (!await confirm(tr.clearTitle, tr.clearNote(value: initial.length), tr.deleteAll) || !mounted) {
        return;
      }
    }
    Navigator.pop(
      context,
      widget.config.editDomains(
        vpn: vpnSites.toList(),
        direct: directSites.toList(),
        excludingSites: direct,
        grouped: grouped,
        linked: linked,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<WindowsAppRouting>(
      canPop: !dirty,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) exitEditor();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true, includeRepeats: false): () {
            if (!confirming && ModalRoute.of(context)?.isCurrent == true) save();
          },
        },
        child: editor(context),
      ),
    );
  }

  Widget editor(BuildContext context) {
    final config = widget.config;
    final theme = Theme.of(context);
    final pending = input.text.trim().isNotEmpty;
    final matches = (keptMatches ?? searchServices(input.text, sites))
        .where((hit) => hit.saved || !hiddenSuggestion(hit.host, hidden))
        .toList();
    final preview = {...sites};
    if (pending && keptMatches == null) {
      try {
        preview.addAll(siteInput(input.text));
      } on FormatException {
        /* Wait for the complete address. */
      }
    }
    final visibleSites = savedExpanded ? sites.toList().reversed.toList() : const <String>[];
    if (savedExpanded && duplicate != null && visibleSites.remove(duplicate)) visibleSites.insert(0, duplicate!);
    final clearing = !pending && sites.isEmpty && initial.isNotEmpty;
    final planned = config.editDomains(
      vpn: direct ? vpnSites.toList() : preview.toList(),
      direct: direct ? preview.toList() : directSites.toList(),
      excludingSites: direct,
    );
    final browser = !direct && config.isSelective
        ? config.selected.where(WindowsAppRouting.isBrowser).firstOrNull
        : null;
    final consequence = clearing && !planned.custom
        ? tr.restore
        : (clearing ? planned.excluding : direct)
        ? [tr.directNote, if (config.custom && !config.excluding) tr.selectionDisabled].join(' ')
        : [
            if (config.isSelective) tr.selective else tr.selectedSites,
            if (config.excluding) tr.exceptionsDisabled,
          ].join(' ');
    final surface = DialogTheme.of(context).backgroundColor ?? theme.colorScheme.surfaceContainerHigh;
    final last = removed[direct];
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
                  if (widget.scan == null && hidden.isEmpty)
                    Text(direct ? tr.bypassTitle : tr.vpnTitle, style: theme.textTheme.titleLarge)
                  else
                    Row(
                      children: [
                        Expanded(
                          child: Text(direct ? tr.bypassTitle : tr.vpnTitle, style: theme.textTheme.titleMedium),
                        ),
                        if (hidden.isNotEmpty)
                          IconButton(
                            tooltip: tr.hiddenSites,
                            onPressed: showHidden,
                            icon: const Icon(Icons.visibility_off_outlined),
                          ),
                        if (widget.scan != null)
                          IconButton(
                            tooltip: tr.mode,
                            icon: const Icon(Icons.swap_horiz),
                            onPressed: () async {
                              if (!await add() || !context.mounted) return;
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: Text(tr.global),
                                  content: Text(direct ? tr.globalSelected : tr.globalExcept),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr.cancel)),
                                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr.switchMode)),
                                  ],
                                ),
                              );
                              if (mounted && ok == true) {
                                setState(() {
                                  duplicate = null;
                                  savedExpanded = false;
                                  direct = !direct;
                                  error = null;
                                });
                              }
                            },
                          ),
                        if (widget.scan != null)
                          PopupMenuButton<String>(
                            tooltip: tr.more,
                            onSelected: (action) async {
                              if (action == 'all') {
                                widget.scan?.start();
                              } else if (action == 'observe') {
                                final additions = await widget.observe!(sites.where(publicName).toList());
                                if (mounted && additions != null) setState(() => sites.addAll(additions));
                              } else {
                                setupBrowser(context, bridge);
                              }
                            },
                            itemBuilder: (_) => [
                              if (!direct && widget.scan != null && widget.scan!.sites.where(publicName).length > 1)
                                PopupMenuItem(
                                  value: 'all',
                                  enabled: widget.scan!.reason == null && !widget.scan!.scanning,
                                  child: Text(tr.checkSaved),
                                ),
                              if (!direct && widget.observe != null && sites.any(publicName))
                                PopupMenuItem(value: 'observe', child: Text(tr.troubleshoot)),
                              PopupMenuItem(value: 'browser', child: Text(bridge.connected ? tr.another : tr.connect)),
                            ],
                          ),
                      ],
                    ),
                  const SizedBox(height: 6),
                  Text(
                    browser == null ? consequence : [consequence, tr.wholeBrowser(browser: browser)].join(' '),
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: input,
                    focusNode: inputFocus,
                    autofocus: true,
                    minLines: 1,
                    maxLines: 3,
                    inputFormatters: [TextInputFormatter.withFunction(pasted)],
                    onChanged: (_) {
                      if (scroll.hasClients) scroll.jumpTo(0);
                      setState(() {
                        error = null;
                        keptMatches = null;
                      });
                    },
                    onEditingComplete: () {},
                    onSubmitted: (_) async {
                      await add();
                      if (context.mounted && ModalRoute.of(context)?.isCurrent == true) inputFocus.requestFocus();
                    },
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      hintText: MediaQuery.textScalerOf(context).scale(16) > 20 ? tr.shortHint : tr.hint,
                      hintMaxLines: 1,
                      errorText: error?.call(tr),
                      errorMaxLines: 2,
                      suffixIcon: IconButton(
                        tooltip: keptMatches != null
                            ? tr.finish
                            : pending
                            ? tr.add
                            : tr.paste,
                        icon: Icon(
                          keptMatches != null
                              ? Icons.done
                              : pending
                              ? Icons.add_rounded
                              : Icons.content_paste_rounded,
                        ),
                        onPressed: () async {
                          if (pending) {
                            add();
                            return;
                          }
                          final data = await Clipboard.getData(Clipboard.kTextPlain);
                          if (!mounted || input.text.isNotEmpty) return;
                          input.text = data?.text ?? '';
                          if (input.text.trim().isEmpty) {
                            setState(() => error = (tr) => tr.emptyClipboard);
                            return;
                          }
                          input.value = pasted(TextEditingValue.empty, input.value);
                          if (scroll.hasClients) scroll.jumpTo(0);
                          setState(() => error = null);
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
                        child: CustomScrollView(
                          controller: scroll,
                          shrinkWrap: true,
                          slivers: [
                            const SliverToBoxAdapter(child: SizedBox(height: 14)),
                            if (compact) SliverToBoxAdapter(child: header),
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 20, 16),
                              sliver: SliverMainAxisGroup(
                                slivers: [
                                  if (widget.discover && !pending && keptMatches == null)
                                    SliverToBoxAdapter(
                                      child: BrowserSites(
                                        hidden: hidden,
                                        onHide: widget.saveHidden == null ? null : hideSite,
                                        key: ValueKey((widget.discoveryPort, direct)),
                                        port: widget.discoveryPort,
                                        groupServices: !direct,
                                        running: widget.discoveryRunning,
                                        reader: widget.discoveryReader,
                                        known: {
                                          ...groupRoutes(vpnSites, grouped, directSites, linked: linked),
                                          ...directSites,
                                        },
                                        pick: (host) async {
                                          final root = serviceRoot(host);
                                          if (!direct && siteGroups.containsKey(root)) {
                                            setState(() {
                                              vpnSites.add(root);
                                              grouped.add(root);
                                              error = null;
                                            });
                                            return;
                                          }
                                          input.text = host;
                                          await add();
                                        },
                                      ),
                                    ),
                                  if (keptMatches != null)
                                    SliverToBoxAdapter(
                                      child: Text(
                                        tr.matches(
                                          saved: matches.where((m) => sites.contains(m.host)).length,
                                          total: matches.length,
                                        ),
                                      ),
                                    ),
                                  if (pending && matches.isNotEmpty)
                                    SliverList.builder(
                                      itemCount: matches.length,
                                      itemBuilder: (context, index) {
                                        final hit = matches[index];
                                        return ListTile(
                                          dense: true,
                                          contentPadding: EdgeInsets.zero,
                                          leading: SiteIcon(hit.host),
                                          title: Text(hit.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                          subtitle: Text(
                                            coverage(hit.host) ??
                                                (hit.saved
                                                    ? tr.existing(value: hit.host)
                                                    : hit.title == hit.host
                                                    ? tr.entered
                                                    : tr.directory(value: hit.host)),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          trailing: SuggestionActions(
                                            host: hit.host,
                                            onHide: sites.contains(hit.host) || widget.saveHidden == null
                                                ? null
                                                : hideSite,
                                            icon: sites.contains(hit.host) ? Icons.check_rounded : Icons.add_rounded,
                                          ),
                                          onTap: () => pick(hit, matches),
                                        );
                                      },
                                    ),
                                  if (last != null && !sites.contains(last.site))
                                    SliverToBoxAdapter(
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(last.site, maxLines: 1, overflow: TextOverflow.ellipsis),
                                          ),
                                          TextButton.icon(
                                            onPressed: undoRemoval,
                                            icon: const Icon(Icons.undo, size: 16),
                                            label: Text(tr.undo),
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (sites.isNotEmpty) ...[
                                    SliverToBoxAdapter(
                                      child: Semantics(
                                        expanded: savedExpanded,
                                        child: TextButton(
                                          key: const ValueKey('saved-sites-toggle'),
                                          onPressed: () => setState(() => savedExpanded = !savedExpanded),
                                          child: Row(
                                            children: [
                                              Expanded(child: Text(tr.savedSites)),
                                              Text(sites.length.toString()),
                                              const SizedBox(width: 6),
                                              AnimatedRotation(
                                                turns: savedExpanded ? .5 : 0,
                                                duration: const Duration(milliseconds: 150),
                                                child: const Icon(Icons.expand_more),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (savedExpanded)
                                      SliverList.builder(
                                        itemCount: sites.length,
                                        itemBuilder: (context, index) {
                                          final site = visibleSites[index];
                                          final hasLinks = !direct && linked.containsKey(site);
                                          final group = !direct && grouped.contains(site) ? siteGroups[site] : null;
                                          return ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: TabSiteIcon(host: site, bridge: bridge),
                                            onTap: direct || !hasLinks && !siteGroups.containsKey(site)
                                                ? null
                                                : () async {
                                                    final enable = group == null && !hasLinks;
                                                    final extra = groupRoutes(
                                                      [site],
                                                      enable || group != null ? [site] : [],
                                                      directSites,
                                                      linked: linked,
                                                    ).skip(1);
                                                    if (await confirm(
                                                          enable ? tr.addRelatedTitle : tr.keepTitle,
                                                          extra.join('\n'),
                                                          enable ? tr.add : tr.keep,
                                                        ) &&
                                                        mounted) {
                                                      setState(() {
                                                        if (enable) {
                                                          grouped.add(site);
                                                        } else {
                                                          grouped.remove(site);
                                                          linked.remove(site);
                                                        }
                                                      });
                                                    }
                                                  },
                                            title: Text(
                                              group?.name ?? site,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            subtitle: duplicate == site
                                                ? Text(tr.listed)
                                                : group == null && !hasLinks
                                                ? (!direct && siteGroups.containsKey(site) ? Text(tr.addRelated) : null)
                                                : Tooltip(
                                                    message: groupRoutes(
                                                      [site],
                                                      grouped,
                                                      directSites,
                                                      linked: linked,
                                                    ).join('\n'),
                                                    child: Text(tr.relatedOn(value: site)),
                                                  ),
                                            trailing: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (widget.scan case final WindowsScan scan
                                                    when !direct &&
                                                        group == null &&
                                                        scan.reason == null &&
                                                        scan.sites.contains(site) &&
                                                        publicName(site))
                                                  SiteScanButton(scan: scan, site: site),
                                                IconButton(
                                                  tooltip: tr.remove(value: site),
                                                  icon: const Icon(Icons.close_rounded, size: 18),
                                                  onPressed: () => setState(() {
                                                    removed[direct] = (site: site, index: sites.toList().indexOf(site));
                                                    duplicate = null;
                                                    if (!direct) widget.onRemoveVpnSite?.call(site);
                                                    sites.remove(site);
                                                  }),
                                                ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                  ],
                                  if (!direct)
                                    BrowserHints(
                                      hidden: hidden,
                                      onHide: widget.saveHidden == null ? null : hideSite,
                                      scan: widget.scan,
                                      automatic: automatic,
                                      toggle: widget.toggle == null
                                          ? null
                                          : (v) {
                                              setState(() => automatic = v);
                                              widget.toggle!(v);
                                            },
                                      bridge: bridge,
                                      sites: preview,
                                      addGroup: (root, hosts) async {
                                        final extra = hosts
                                            .where(
                                              (host) =>
                                                  !directSites.any((s) => withinSite(host, s) || withinSite(s, host)),
                                            )
                                            .toSet();
                                        if (extra.isEmpty) {
                                          setState(() => error = (tr) => tr.excluded);
                                          return;
                                        }
                                        if (await confirm(
                                              tr.addRelatedTitle,
                                              [tr.dependencies(domain: root), extra.join("\n")].join("\n\n"),
                                              tr.addCount(value: extra.length),
                                            ) &&
                                            mounted) {
                                          setState(() {
                                            vpnSites.add(root);
                                            linked[root] = {...?linked[root], ...extra}.toList();
                                          });
                                        }
                                      },
                                      routed: groupRoutes(preview, grouped, directSites, linked: linked).toSet(),
                                      add: (host) => setState(() {
                                        sites.add(host);
                                        error = null;
                                      }),
                                    ),
                                  SliverToBoxAdapter(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        if (clearing) Text(tr.clearing),
                                        if (!direct &&
                                            automatic == widget.automatic &&
                                            directSites.length == config.directSites.length &&
                                            directSites.containsAll(config.directSites) &&
                                            config.bySite &&
                                            !pending &&
                                            sites.length == config.sites.length &&
                                            sites.containsAll(config.sites))
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: TextButton.icon(
                                              icon: const Icon(Icons.pause_circle_outline_rounded, size: 18),
                                              label: Text(tr.pause),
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
                      spacing: 8,
                      children: [
                        TextButton(onPressed: exitEditor, child: Text(tr.cancel)),
                        FilledButton(
                          onPressed: pending || sites.isNotEmpty || clearing ? save : null,
                          child: Text(clearing ? tr.clear : tr.save),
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

/// Other sites' progress must not rebuild every visible action.
class SiteScanButton extends HookWidget {
  const SiteScanButton({super.key, required this.scan, required this.site});
  final WindowsScan scan;
  final String site;

  @override
  Widget build(BuildContext context) {
    final tr = siteStrings(context);
    final (busy, current) = useListenableSelector(scan, () => (scan.scanning, scan.scanning && scan.current == site));
    return IconButton(
      tooltip: current ? tr.stop : tr.findRelated,
      icon: current
          ? const SizedBox.square(
              dimension: 18,
              child: Stack(
                alignment: Alignment.center,
                children: [CircularProgressIndicator(strokeWidth: 2), Icon(Icons.stop, size: 12)],
              ),
            )
          : const Icon(Icons.travel_explore, size: 18),
      onPressed: busy ? (current ? scan.cancel : null) : () => scan.start(only: site),
    );
  }
}
