import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:gap/gap.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/core/widget/animated_text.dart';
import 'package:hiddify/features/stats/notifier/stats_notifier.dart';
import 'package:hiddify/features/stats/widget/stats_card.dart';
import 'package:hiddify/utils/number_formatters.dart';
import 'package:hiddify/utils/platform_utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

final showAllSidebarStatsProvider = PreferencesNotifier.createAutoDispose("show_all_sidebar_stats", false);

class SideBarStatsOverview extends HookConsumerWidget {
  const SideBarStatsOverview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(translationsProvider).requireValue;

    // the four numbers shown, and nothing else of the core's status: it comes every second with
    // its memory and goroutine counts, which change every time, and each rebuild here is a frame
    final (uplink, downlink, uplinkTotal, downlinkTotal) = ref.watch(
      statsNotifierProvider.select((stats) {
        final s = stats.asData?.value;
        return s == null
            ? (0, 0, 0, 0)
            : (s.uplink.toInt(), s.downlink.toInt(), s.uplinkTotal.toInt(), s.downlinkTotal.toInt());
      }),
    );
    if (PlatformUtils.isWindows) {
      final labels = t.components.stats;
      return WindowsTrafficSummary(
        incoming: labels.downlink,
        outgoing: labels.uplink,
        live: labels.trafficLive,
        total: labels.trafficTotal,
        download: downlink.speed(),
        upload: uplink.speed(),
        received: downlinkTotal.size(),
        sent: uplinkTotal.size(),
      );
    }
    final showAll = ref.watch(showAllSidebarStatsProvider);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(2.0),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                textStyle: Theme.of(context).textTheme.labelSmall,
              ),
              onPressed: () {
                ref.read(showAllSidebarStatsProvider.notifier).update(!showAll);
              },
              icon: AnimatedRotation(
                turns: showAll ? 1 : 0.5,
                duration: kAnimationDuration,
                child: const Icon(FluentIcons.chevron_down_16_regular, size: 16),
              ),
              label: AnimatedText(showAll ? t.common.showLess : t.common.showMore),
            ),
          ),
          // const ConnectionStatsCard(),
          const Gap(8),
          AnimatedCrossFade(
            crossFadeState: showAll ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: kAnimationDuration,
            firstChild: StatsCard(
              title: t.components.stats.traffic,
              stats: [
                (
                  label: const Icon(FluentIcons.arrow_download_16_regular),
                  data: Text(downlink.speed()),
                  semanticLabel: t.components.stats.speed,
                ),
                (
                  label: const Icon(FluentIcons.arrow_bidirectional_up_down_16_regular),
                  data: Text(downlinkTotal.size()),
                  semanticLabel: t.components.stats.totalTransferred,
                ),
              ],
            ),
            secondChild: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatsCard(
                  title: t.components.stats.trafficLive,
                  stats: [
                    (
                      label: const Text("↑", style: TextStyle(color: Colors.green)),
                      data: Text(uplink.speed()),
                      semanticLabel: t.components.stats.uplink,
                    ),
                    (
                      label: Text("↓", style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      data: Text(downlink.speed()),
                      semanticLabel: t.components.stats.downlink,
                    ),
                  ],
                ),
                const Gap(8),
                StatsCard(
                  title: t.components.stats.trafficTotal,
                  stats: [
                    (
                      label: const Text("↑", style: TextStyle(color: Colors.green)),
                      data: Text(uplinkTotal.size()),
                      semanticLabel: t.components.stats.uplink,
                    ),
                    (
                      label: Text("↓", style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      data: Text(downlinkTotal.size()),
                      semanticLabel: t.components.stats.downlink,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class WindowsTrafficSummary extends StatelessWidget {
  const WindowsTrafficSummary({
    super.key,
    required this.incoming,
    required this.outgoing,
    required this.live,
    required this.total,
    required this.download,
    required this.upload,
    required this.received,
    required this.sent,
  });
  final String incoming;
  final String outgoing;
  final String live;
  final String total;
  final String download;
  final String upload;
  final String received;
  final String sent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget value(IconData icon, String name, String number, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: color),
              const Gap(4),
              Flexible(child: Text(name, style: theme.textTheme.bodySmall)),
            ],
          ),
          const Gap(4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(number, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    Widget section(String title, String down, String up) => Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            const Gap(12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                value(Icons.south_west_rounded, incoming, down, theme.colorScheme.primary),
                const Gap(12),
                value(Icons.north_east_rounded, outgoing, up, theme.colorScheme.tertiary),
              ],
            ),
          ],
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [section(live, download, upload), section(total, received, sent)],
    );
  }
}
