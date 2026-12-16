import 'package:flutter/material.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/widget/desktop_landscape.dart';
import 'package:hiddify/features/chain/overview/chain_quick_settings.dart';
import 'package:hiddify/features/chain/overview/chain_quick_toggles.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/settings/widget/lan_sharing_tile.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hiddify/utils/platform_utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// The chain in the quick settings: true brings back the previous App → Extra security → Main
/// profile → Unblocker → Filtering layout ([ChainQuickSettings]) in place of the two switches.
const _classicChainLayout = false;

class QuickSettingsModal extends HookConsumerWidget {
  const QuickSettingsModal({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(translationsProvider).requireValue;

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          children: [
            if (PlatformUtils.isWindows)
              ListTile(
                leading: const DesktopGlyph(Icons.tune_rounded),
                title: Text(t.pages.home.quickSettings),
                trailing: IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonLabel,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.maybePop(context),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SegmentedButton(
                showSelectedIcon: false,
                segments: ServiceMode.choices
                    .map(
                      (e) => ButtonSegment(
                        value: e,
                        label: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(e.presentShort(t), textAlign: TextAlign.center),
                        ),
                        // tooltip: e.isExperimental ? t.settings.experimental : null,
                      ),
                    )
                    .toList(),
                selected: {ref.watch(ConfigOptions.serviceMode)},
                onSelectionChanged: (newSet) => ref.read(ConfigOptions.serviceMode.notifier).update(newSet.first),
              ),
            ),
            if (!PlatformUtils.isWindows) const Divider(height: 2, thickness: 2),
            const LanSharingPreferenceWidget(showLeading: false),
            if (PlatformUtils.isWindows)
              const Divider(height: 1, indent: 16, endIndent: 16)
            else
              const Divider(height: 2, thickness: 2),
            if (_classicChainLayout) const ChainQuickSettings() else const ChainQuickToggles(),
            // const Gap(12),
            // ListTile(
            //   leading: const Icon(Icons.cloud_rounded),
            //   title: Text(ref.watch(ConfigOptions.warpDetourMode).presentExplain(t)),
            //   onLongPress: () {
            //     context.pop();
            //     context.goNamed('warpOptions');
            //   },
            //   onTap: () async {
            //     final value = ref.watch(ConfigOptions.enableWarp);
            //     await ref.read(ConfigOptions.enableWarp.notifier).update(!value);
            //   },
            //   trailing: Switch.adaptive(
            //     value: ref.watch(ConfigOptions.enableWarp),
            //     onChanged: (value) async {
            //       await ref.read(ConfigOptions.enableWarp.notifier).update(value);
            //       // await ref.read(warpOptionNotifierProvider.notifier).genWarps();
            //     },
            //   ),
            // ),
            // ListTile(
            //   leading: const Icon(Icons.content_cut_rounded),
            //   title: Text(t.pages.settings.tlsTricks.title),
            //   onTap: () {
            //     context.pop();
            //     context.goNamed('tlsTricks');
            //   },
            //   trailing: Switch.adaptive(
            //     value: ref.watch(ConfigOptions.enableTlsFragment),
            //     onChanged: ref.read(ConfigOptions.enableTlsFragment.notifier).update,
            //   ),
            // ),
          ],
        ),
      ),
    );
  }
}
