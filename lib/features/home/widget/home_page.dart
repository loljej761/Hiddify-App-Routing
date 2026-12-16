import 'package:dartx/dartx.dart';
import 'package:flutter/material.dart';
import 'package:gap/gap.dart';
import 'package:hiddify/core/app_info/app_info_provider.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/router/bottom_sheets/bottom_sheets_notifier.dart';
import 'package:hiddify/core/widget/desktop_landscape.dart';
import 'package:hiddify/features/app_based_routing/model/mac_routing.dart';
import 'package:hiddify/features/app_based_routing/model/site_dependencies.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/app_based_routing/overview/mac_routing_dialog.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/home/widget/connection_button.dart';
import 'package:hiddify/features/home/widget/local_proxy_hint.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/profile/widget/profile_tile.dart';
import 'package:hiddify/features/proxy/active/active_proxy_card.dart';
import 'package:hiddify/features/proxy/active/active_proxy_delay_indicator.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/panel.dart';
import 'package:hiddify/features/windows_tools/tab_bridge.dart';
import 'package:hiddify/gen/assets.gen.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hiddify/utils/platform_utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:sliver_tools/sliver_tools.dart';

class HomePage extends HookConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (PlatformUtils.isWindows) TabBridge.instance.startOnce();
    final theme = Theme.of(context);
    final t = ref.watch(translationsProvider).requireValue;
    // final hasAnyProfile = ref.watch(hasAnyProfileProvider);
    final activeProfile = ref.watch(activeProfileProvider);

    if (PlatformUtils.isWindows || PlatformUtils.isMacOS) {
      final profile = activeProfile.valueOrNull;
      final ru = Localizations.localeOf(context).languageCode == 'ru';
      return DesktopHome(
        title: t.common.appTitle,
        showAdd: !PlatformUtils.isWindows || profile != null,
        compactActions: PlatformUtils.isWindows && ref.watch(serviceRunningProvider),
        addLabel: t.pages.profiles.add,
        onAdd: () => ref.read(bottomSheetsNotifierProvider.notifier).showAddProfile(),
        connection: const ConnectionButton(),
        profile: profile != null
            ? ProfileTile(profile: profile, isMain: true)
            : Card(
                child: ListTile(
                  key: PlatformUtils.isWindows ? const ValueKey('profile_add_button') : null,
                  leading: const DesktopGlyph(Icons.add_rounded),
                  subtitle: PlatformUtils.isWindows
                      ? Text(ru ? 'Из буфера обмена, файла или по ссылке' : 'From clipboard, file or link')
                      : null,
                  trailing: PlatformUtils.isWindows ? const Icon(Icons.chevron_right_rounded) : null,
                  title: Text(t.pages.profiles.add),
                  onTap: () => ref.read(bottomSheetsNotifierProvider.notifier).showAddProfile(),
                ),
              ),
        delay: const ActiveProxyDelayIndicator(),
        footer: ActiveProxyFooter(compact: PlatformUtils.isWindows),
        routing: const DesktopRoutingShortcut(),
        settings: Card(
          child: ListTile(
            contentPadding: PlatformUtils.isWindows ? const EdgeInsets.symmetric(horizontal: 12) : null,
            horizontalTitleGap: PlatformUtils.isWindows ? 10 : null,
            leading: const DesktopGlyph(Icons.tune_rounded),
            title: Text(t.pages.home.quickSettings, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              PlatformUtils.isWindows
                  ? (ru ? 'Режим и доступ' : 'Mode and sharing')
                  : (ru ? 'Параметры подключения' : 'Connection settings'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => ref.read(bottomSheetsNotifierProvider.notifier).showQuickSettings(),
          ),
        ),
        profileLabel: ru ? 'Профиль' : 'Profile',
        hint: const LocalProxyHint(),
      );
    }
    return Scaffold(
      appBar: AppBar(
        // leading: (RootScaffold.stateKey.currentState?.hasDrawer ?? false) && showDrawerButton(context)
        //     ? DrawerButton(
        //         onPressed: () {
        //           RootScaffold.stateKey.currentState?.openDrawer();
        //         },
        //       )
        //     : null,
        title: Row(
          children: [
            Assets.images.logo.svg(height: 24),
            const Gap(8),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: t.common.appTitle),
                  const TextSpan(text: " "),
                  const WidgetSpan(child: AppVersionLabel(), alignment: PlaceholderAlignment.middle),
                ],
              ),
            ),
          ],
        ),
        actions: [
          // IconButton(
          //     onPressed: () => const QuickSettingsRoute().push(context),
          //     icon: const Icon(FluentIcons.options_24_filled),
          //     material: (context, platform) => MaterialIconButtonData(
          //           tooltip: t.config.quickSettings,
          //         )),
          // IconButton(
          //     onPressed: () => const AddProfileRoute().push(context),
          //     icon: const Icon(FluentIcons.add_circle_24_filled),
          //     material: (context, platform) => MaterialIconButtonData(
          //           tooltip: t.profile.add.buttonText,
          //         )),
          Semantics(
            key: const ValueKey("profile_add_button"),
            label: t.pages.profiles.add,
            child: IconButton(
              icon: Icon(Icons.add_rounded, color: theme.colorScheme.primary),
              onPressed: () => ref.read(bottomSheetsNotifierProvider.notifier).showAddProfile(),
            ),
          ),
          const Gap(8),
        ],
      ),
      // The sky and the map are drawn once into their own layer: a ripple or a label changing on
      // the page no longer redraws the whole map image under it.
      body: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: DecoratedBox(
              decoration: BoxDecoration(
                // A sky behind the connect button, as at an eclipse: in dark mode a touch lighter round
                // the button, fading to the theme's own dark; in light mode brightest there, a touch
                // darker towards the edges. Both barely there, centred on where the button sits.
                gradient: theme.brightness == Brightness.dark
                    ? RadialGradient(
                        center: const Alignment(0, -.15),
                        radius: .85,
                        colors: [
                          Colors.white.withValues(alpha: .045),
                          Colors.white.withValues(alpha: .015),
                          Colors.white.withValues(alpha: 0),
                        ],
                        stops: const [0, .45, 1],
                      )
                    : RadialGradient(
                        center: const Alignment(0, -.15),
                        radius: 1.1,
                        colors: [
                          Colors.white.withValues(alpha: .55),
                          Colors.white.withValues(alpha: 0),
                          Colors.black.withValues(alpha: .045),
                        ],
                        stops: const [0, .5, 1],
                      ),
                image: DecorationImage(
                  image: const AssetImage('assets/images/world_map.png'), // Replace with your image path
                  fit: BoxFit.cover,
                  opacity: 0.09,
                  colorFilter: theme.brightness == Brightness.dark
                      ? ColorFilter.mode(Colors.white.withValues(alpha: .15), BlendMode.srcIn) //
                      : ColorFilter.mode(
                          Colors.grey.withValues(alpha: 1),
                          BlendMode.srcATop,
                        ), // Apply white tint in dark mode
                ),
              ),
            ),
          ),
          Stack(
            alignment: Alignment.center,
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 600, // Set the maximum width here
                  ),
                  // The page does not move under the finger: no bounce (iOS) or stretch (Android) when it
                  // fits the screen. It still scrolls, without them, when it does not (a small screen or a
                  // large font).
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
                    child: CustomScrollView(
                      physics: const ClampingScrollPhysics(),
                      slivers: [
                        // switch (activeProfile) {
                        // AsyncData(value: final profile?) =>
                        MultiSliver(
                          children: [
                            // const Gap(100),
                            switch (activeProfile) {
                              AsyncData(value: final profile?) => ProfileTile(
                                profile: profile,
                                isMain: true,
                                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              ),
                              _ => const Text(""),
                            },
                            const SliverFillRemaining(
                              hasScrollBody: false,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [ConnectionButton(), ActiveProxyDelayIndicator()],
                                    ),
                                  ),
                                  ActiveProxyFooter(),
                                  Gap(32),
                                ],
                              ),
                            ),
                          ],
                        ),
                        // AsyncData() => switch (hasAnyProfile) {
                        //     AsyncData(value: true) => const EmptyActiveProfileHomeBody(),
                        //     _ => const EmptyProfilesHomeBody(),
                        //   },
                        // AsyncError(:final error) => SliverErrorBodyPlaceholder(t.presentShortError(error)),
                        // _ => const SliverToBoxAdapter(),
                        // },
                      ],
                    ),
                  ),
                ),
              ),
              if (ref.watch(hasAnyProfileProvider).value ?? false)
                Positioned(
                  right: 0,
                  left: 0,
                  bottom: 0,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    // tabs of either height stand on the bottom edge
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // in proxy mode, a smaller tab beside this one on how to point apps at the proxy
                      const Flexible(child: LocalProxyHint()),
                      Material(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(16),
                          topRight: Radius.circular(16),
                        ),
                        child: InkWell(
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(16),
                            topRight: Radius.circular(16),
                          ),
                          onTap: () => ref.read(bottomSheetsNotifierProvider.notifier).showQuickSettings(),
                          child: Container(
                            height: 32,
                            padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(t.pages.home.quickSettings),
                                const Gap(4),
                                const Icon(Icons.arrow_drop_up_rounded, size: 16),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class DesktopRoutingShortcut extends ConsumerWidget {
  const DesktopRoutingShortcut();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.watch(ConfigOptions.serviceMode);
    final supportsRules = service == ServiceMode.tun || (PlatformUtils.isMacOS && service == ServiceMode.systemProxy);
    final mac = PlatformUtils.isMacOS ? ref.watch(MacRouting.preferences) : null;
    final routing = mac != null ? mac.route : ref.watch(WindowsAppRouting.preferences);

    final ru = Localizations.localeOf(context).languageCode == 'ru';
    final apps = mac != null
        ? [...mac.apps.map((app) => app.split("/").last), ...mac.sites]
        : routing.excluding
        ? routing.activeExceptions
        : routing.combined
        ? [...routing.selected, ...routing.sites]
        : routing.isSelective
        ? routing.selected
        : routing.targets;
    final label = !routing.custom || !supportsRules
        ? (ru ? 'Настроить VPN' : 'VPN controls')
        : routing.combined
        ? (ru
              ? 'Программы · ${routing.selected.length} + сайты · ${routing.sites.length}'
              : 'Apps · ${routing.selected.length} + sites · ${routing.sites.length}')
        : routing.bySite
        ? (ru ? 'Сайты · ${apps.length}' : 'VPN sites · ${apps.length}')
        : routing.excluding
        ? (ru ? 'Исключения VPN · ${apps.length}' : 'VPN exceptions · ${apps.length}')
        : apps.isEmpty
        ? (ru ? 'Выберите приложения для VPN' : 'Choose VPN apps')
        : (ru ? 'Программы · ${apps.length}' : 'Selected apps only · ${apps.length}');
    final systemProxy = PlatformUtils.isMacOS && service == ServiceMode.systemProxy;
    final count = systemProxy && mac?.mode == MacMode.selected ? ref.watch(siteDependencies).sources.length : 0;
    final title = ru ? 'Панель VPN' : 'VPN controls';
    final subtitle = PlatformUtils.isWindows && ru && !supportsRules
        ? 'Режим прокси'
        : !supportsRules || !routing.custom
        ? (ru ? 'Программы и сайты' : 'Apps and sites')
        : label;
    final details = !supportsRules || !routing.custom || apps.isEmpty ? label : apps.join(', ');
    return Card(
      child: Tooltip(
        message: systemProxy ? "${ru ? 'Системный прокси' : 'System proxy'}\n$details" : details,
        child: ListTile(
          contentPadding: PlatformUtils.isWindows ? const EdgeInsets.symmetric(horizontal: 12) : null,
          horizontalTitleGap: PlatformUtils.isWindows ? 10 : null,
          leading: DesktopGlyph(Icons.alt_route_rounded, active: supportsRules && routing.custom),
          title: Text(
            systemProxy ? "$title · ${ru ? 'Прокси' : 'Proxy'}" : title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(subtitle, maxLines: PlatformUtils.isWindows ? 2 : 1, overflow: TextOverflow.ellipsis),
          trailing: Badge.count(
            count: count,
            isLabelVisible: count > 0,
            child: const Icon(Icons.chevron_right_rounded),
          ),
          onTap: () => PlatformUtils.isMacOS ? showMacRouting(context) : showWindowsPanel(context),
        ),
      ),
    );
  }
}

class AppVersionLabel extends HookConsumerWidget {
  const AppVersionLabel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(translationsProvider).requireValue;
    final theme = Theme.of(context);

    final version = ref.watch(appInfoProvider).requireValue.presentVersion;
    if (version.isBlank) return const SizedBox();

    return Semantics(
      label: t.common.version,
      button: false,
      child: Container(
        decoration: BoxDecoration(color: theme.colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(4)),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Text(
          version,
          textDirection: TextDirection.ltr,
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSecondaryContainer),
        ),
      ),
    );
  }
}

class DesktopHome extends StatelessWidget {
  const DesktopHome({
    super.key,
    required this.title,
    required this.addLabel,
    required this.onAdd,
    required this.connection,
    required this.profile,
    required this.profileLabel,
    required this.settings,
    this.routing,
    this.delay,
    this.footer,
    this.hint,
    this.showAdd = true,
    this.compactActions = true,
  });
  final String title;
  final String addLabel;
  final String profileLabel;
  final VoidCallback onAdd;
  final Widget connection;
  final Widget profile;
  final Widget settings;
  final Widget? routing;
  final Widget? delay;
  final Widget? footer;
  final Widget? hint;
  final bool showAdd;
  final bool compactActions;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: PlatformUtils.isWindows ? 720 : 856),
            child: LayoutBuilder(
              builder: (context, box) {
                final small = PlatformUtils.isWindows;
                final actionWidth = !small
                    ? 680
                    : compactActions || box.maxHeight < 420
                    ? 516
                    : 594;
                final wide = box.maxWidth >= actionWidth && MediaQuery.textScalerOf(context).scale(14) <= 16;
                final pad = small || box.maxWidth < 500 ? 16.0 : 28.0;
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(pad, small ? 0 : 18, pad, small ? 8 : 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.7,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (hint != null)
                            Flexible(
                              child: Align(alignment: Alignment.centerRight, child: hint),
                            ),
                          if (showAdd && box.maxWidth < 500)
                            IconButton.filledTonal(
                              key: const ValueKey('profile_add_button'),
                              onPressed: onAdd,
                              tooltip: addLabel,
                              icon: const Icon(Icons.add),
                            )
                          else if (showAdd)
                            OutlinedButton.icon(
                              key: const ValueKey('profile_add_button'),
                              onPressed: onAdd,
                              icon: const Icon(Icons.add_rounded, size: 19),
                              label: Text(addLabel),
                            ),
                        ],
                      ),
                      Gap(small ? 10 : 18),
                      connection,
                      if (delay != null) Center(child: delay),
                      if (footer != null) footer!,
                      if (!small) ...[
                        const Gap(18),
                        Text(
                          profileLabel,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                      const Gap(8),
                      Semantics(label: small ? profileLabel : null, child: profile),
                      Gap(small ? 6 : 12),
                      if (wide && routing != null)
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: routing!),
                              Gap(small ? 8 : 14),
                              Expanded(child: settings),
                            ],
                          ),
                        )
                      else ...[
                        if (routing != null) routing!,
                        settings,
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
