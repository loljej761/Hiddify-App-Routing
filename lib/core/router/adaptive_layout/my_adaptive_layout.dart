import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/router/adaptive_layout/shell_route_action.dart';
import 'package:hiddify/core/router/go_router/helper/active_breakpoint_notifier.dart';
import 'package:hiddify/core/router/go_router/routing_config_notifier.dart';
import 'package:hiddify/features/stats/widget/side_bar_stats_overview.dart';
import 'package:hiddify/utils/platform_utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class MyAdaptiveLayout extends HookConsumerWidget {
  const MyAdaptiveLayout({
    super.key,
    required this.navigationShell,
    required this.isMobileBreakpoint,
    required this.showProfilesAction,
  });
  // managed by go router(Shell Route)
  final StatefulNavigationShell navigationShell;
  final bool isMobileBreakpoint;
  final bool showProfilesAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(translationsProvider).requireValue;
    final actions = _actions(t, showProfilesAction, isMobileBreakpoint);
    // focus switch management
    final primaryFocusHash = useState<int?>(null);
    final navScopeNode = useFocusScopeNode();
    useEffect(() {
      bool handler(KeyEvent event) {
        final arrows = isMobileBreakpoint ? KeyboardConst.verticalArrows : KeyboardConst.horizontalArrows;
        if (!arrows.contains(event.logicalKey)) return false;
        if (event is KeyDownEvent) {
          primaryFocusHash.value = FocusManager.instance.primaryFocus.hashCode;
        } else {
          // focus node does not change => true.
          if (primaryFocusHash.value == FocusManager.instance.primaryFocus.hashCode) {
            if (branchesScope.values.any((node) => node.hasFocus)) {
              navScopeNode.requestFocus();
            } else if (navScopeNode.hasFocus) {
              branchesScope[getNameOfBranch(isMobileBreakpoint, showProfilesAction, navigationShell.currentIndex)]
                  ?.requestFocus();
            }
          }
        }
        return true;
      }

      HardwareKeyboard.instance.addHandler(handler);
      return () {
        HardwareKeyboard.instance.removeHandler(handler);
      };
    }, [isMobileBreakpoint, showProfilesAction, navigationShell.currentIndex]);
    // Owns the system back press for the whole shell.
    //
    // It has to sit here, on the visible shell, and nowhere else. A PopScope
    // inside a branch stays mounted after the user leaves that branch, and go
    // router then lets it answer presses meant for another branch, which locks
    // the back button for good (flutter/flutter#193098).
    //
    // canPop is always false so the platform always routes the press to us.
    // Otherwise Android closes the app without calling into Flutter at all, and
    // no callback of ours ever runs. A press that a branch can handle is popped
    // by go router before it reaches here, so this only sees presses at the
    // root of a branch.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final homeIndex = getIndexOfBranch(isMobileBreakpoint, showProfilesAction, 'home');
        if (navigationShell.currentIndex != homeIndex) {
          // on another branch: go home instead of closing the app
          navigationShell.goBranch(homeIndex);
        } else {
          // already home: this is the way out of the app
          SystemNavigator.pop();
        }
      },
      // Keeps the claim above alive on the platform side.
      //
      // Every branch navigator broadcasts whether it can handle a back press,
      // and the last broadcast wins. Popping a page inside a branch leaves it
      // reporting "cannot handle", which reaches Android and makes it close the
      // app on the next press without ever calling Flutter. The PopScope above
      // always handles the press, so that report is wrong: replace it.
      child: NotificationListener<NavigationNotification>(
        onNotification: (notification) {
          if (notification.canHandlePop) return false;
          const NavigationNotification(canHandlePop: true).dispatch(context);
          return true;
        },
        child: Material(
          child: Scaffold(
            body: isMobileBreakpoint
                ? navigationShell
                : Row(
                    children: [
                      FocusScope(
                        node: navScopeNode,
                        child: PlatformUtils.isWindows || PlatformUtils.isMacOS
                            ? DesktopDock(
                                actions: actions,
                                index: navigationShell.currentIndex,
                                onSelect: (index) => _onTap(context, index),
                                trafficLabel: t.components.stats.traffic,
                              )
                            : NavigationRail(
                                extended: Breakpoint(context).isDesktop(),
                                destinations: _navRailDests(actions),
                                selectedIndex: navigationShell.currentIndex,
                                onDestinationSelected: (index) => _onTap(context, index),
                                trailing: Breakpoint(context).isDesktop()
                                    ? const Expanded(
                                        child: Align(
                                          alignment: Alignment.bottomCenter,
                                          child: SizedBox(width: 220, child: SideBarStatsOverview()),
                                        ),
                                      )
                                    : null,
                              ),
                      ),
                      // Keeps the rail visible to screen readers (#2097).
                      //
                      // Every page route draws a modal barrier, and its
                      // BlockSemantics drops all the semantics painted before
                      // it, up to the nearest container. Without this boundary
                      // that reached the rail, so NVDA saw no sidebar at all
                      // (flutter/flutter#135656).
                      Expanded(child: Semantics(container: true, child: navigationShell)),
                    ],
                  ),
            bottomNavigationBar: isMobileBreakpoint
                ? FocusScope(
                    node: navScopeNode,
                    child: NavigationBar(
                      selectedIndex: navigationShell.currentIndex < actions.length ? navigationShell.currentIndex : 0,
                      destinations: _navDests(actions),
                      onDestinationSelected: (index) => _onTap(context, index),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }

  // shell route action onTap
  void _onTap(BuildContext context, int index) {
    navigationShell.goBranch(index, initialLocation: index == navigationShell.currentIndex);
  }

  List<ShellRouteAction> _actions(Translations t, bool showProfilesAction, bool isMobileBreakpoint) => [
    ShellRouteAction(Icons.power_settings_new_rounded, t.pages.home.title),
    if (showProfilesAction && !isMobileBreakpoint) ShellRouteAction(Icons.view_list_rounded, t.pages.profiles.title),
    ShellRouteAction(Icons.settings_rounded, t.pages.settings.title),
    if (!isMobileBreakpoint) ShellRouteAction(Icons.description_rounded, t.pages.logs.title),
    if (!isMobileBreakpoint) ShellRouteAction(Icons.info_rounded, t.pages.about.title),
  ];

  List<NavigationDestination> _navDests(List<ShellRouteAction> actions) =>
      actions.map((e) => NavigationDestination(icon: Icon(e.icon), label: e.title)).toList();
  List<NavigationRailDestination> _navRailDests(List<ShellRouteAction> actions) =>
      actions.map((e) => NavigationRailDestination(icon: Icon(e.icon), label: Text(e.title))).toList();
}

class DesktopDock extends StatelessWidget {
  const DesktopDock({
    super.key,
    required this.actions,
    required this.index,
    required this.onSelect,
    required this.trafficLabel,
  });
  final List<ShellRouteAction> actions;
  final int index;
  final ValueChanged<int> onSelect;
  final String trafficLabel;

  static final _icons = {
    Icons.power_settings_new_rounded: Icons.home_outlined,
    Icons.view_list_rounded: Icons.layers_outlined,
    Icons.settings_rounded: Icons.settings_outlined,
    Icons.description_rounded: Icons.article_outlined,
    Icons.info_rounded: Icons.info_outline_rounded,
  };

  Future<void> _traffic(BuildContext context) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: PlatformUtils.isWindows
          ? Row(
              children: [
                Expanded(child: Text(trafficLabel, style: Theme.of(ctx).textTheme.titleLarge)),
                IconButton(
                  tooltip: MaterialLocalizations.of(ctx).closeButtonLabel,
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            )
          : Text(trafficLabel),
      scrollable: true,
      contentPadding: PlatformUtils.isWindows
          ? const EdgeInsets.fromLTRB(14, 8, 14, 14)
          : const EdgeInsets.symmetric(horizontal: 8),
      content: SizedBox(width: PlatformUtils.isWindows ? 380 : 280, child: const SideBarStatsOverview()),
      actions: PlatformUtils.isWindows
          ? null
          : [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(MaterialLocalizations.of(ctx).closeButtonLabel),
              ),
            ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    Widget button(IconData icon, String name, VoidCallback action, {bool selected = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Semantics(
        selected: selected,
        button: true,
        label: name,
        excludeSemantics: true,
        onTap: action,
        child: Tooltip(
          message: name,
          excludeFromSemantics: true,
          waitDuration: const Duration(milliseconds: 260),
          child: IconButton(
            onPressed: action,
            style: IconButton.styleFrom(
              fixedSize: const Size.square(44),
              backgroundColor: selected ? c.primary : Colors.transparent,
              foregroundColor: selected ? c.onPrimary : c.onSurfaceVariant,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            icon: Icon(icon, size: 22),
          ),
        ),
      ),
    );
    return SafeArea(
      child: SizedBox(
        width: 76,
        child: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 18, 0, 18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              color: c.surfaceContainerLow,
              border: Border.all(color: c.outlineVariant.withValues(alpha: .68)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, action) in actions.indexed) ...[
                    if (action.icon == Icons.description_rounded) const Divider(indent: 15, endIndent: 15, height: 14),
                    button(_icons[action.icon] ?? action.icon, action.title, () => onSelect(i), selected: index == i),
                  ],
                  button(Icons.bar_chart_rounded, trafficLabel, () => _traffic(context)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
