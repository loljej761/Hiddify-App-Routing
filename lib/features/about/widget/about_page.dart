import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:hiddify/core/app_info/app_info_provider.dart';
import 'package:hiddify/core/directories/directories_provider.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/model/failures.dart';
import 'package:hiddify/core/notification/in_app_notification_controller.dart';
import 'package:hiddify/core/preferences/general_preferences.dart';
import 'package:hiddify/core/router/dialog/dialog_notifier.dart';
import 'package:hiddify/core/widget/adaptive_icon.dart';
import 'package:hiddify/core/widget/desktop_landscape.dart';
import 'package:hiddify/features/app_update/notifier/app_update_notifier.dart';
import 'package:hiddify/features/app_update/notifier/app_update_state.dart';
import 'package:hiddify/features/windows_tools/updates.dart' as routing;
import 'package:hiddify/features/windows_tools/windows_pane.dart';
import 'package:hiddify/gen/assets.gen.dart';
import 'package:hiddify/utils/utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class AboutPage extends HookConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(translationsProvider).requireValue;
    final appInfo = ref.watch(appInfoProvider).requireValue;
    final windows = PlatformUtils.isWindows;
    final appUpdate = windows ? null : ref.watch(appUpdateNotifierProvider);

    if (!windows) {
      ref.listen(appUpdateNotifierProvider, (_, next) async {
        if (!context.mounted) return;
        switch (next) {
          case AppUpdateStateAvailable(:final versionInfo) || AppUpdateStateIgnored(:final versionInfo):
            return await ref
                .read(dialogNotifierProvider.notifier)
                .showNewVersion(currentVersion: appInfo.presentVersion, newVersion: versionInfo, canIgnore: false);
          case AppUpdateStateError(:final error):
            return ref.read(inAppNotificationControllerProvider).showErrorToast(t.presentShortError(error));
          case AppUpdateStateNotAvailable():
            return ref.read(inAppNotificationControllerProvider).showSuccessToast(t.pages.about.notAvailableMsg);
        }
      });
    }
    final conditionalTiles = [
      if (windows)
        const routing.UpdateSection(compact: true)
      else ...[
        if (appInfo.release.allowCustomUpdateChecker)
          ListTile(
            title: Text(t.pages.about.checkForUpdate),
            trailing: switch (appUpdate) {
              AppUpdateStateChecking() => const SizedBox(width: 24, height: 24, child: CircularProgressIndicator()),
              _ => const Icon(FluentIcons.arrow_sync_24_regular),
            },
            onTap: () async {
              await ref.read(appUpdateNotifierProvider.notifier).check();
            },
          ),
        if (appInfo.release.allowCustomUpdateChecker)
          SwitchListTile.adaptive(
            title: Text(t.pages.about.betaUpdates),
            subtitle: Text(t.pages.about.betaUpdatesMsg),
            value: ref.watch(Preferences.betaUpdates),
            onChanged: ref.read(Preferences.betaUpdates.notifier).update,
          ),
      ],
      if (!windows && PlatformUtils.isDesktop)
        ListTile(
          title: Text(t.pages.about.openWorkingDir),
          trailing: const Icon(FluentIcons.open_folder_24_regular),
          onTap: () async {
            final path = ref.watch(appDirectoriesProvider).requireValue.workingDir.uri;
            await UriUtils.tryLaunch(path);
          },
        ),
    ];

    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(t.common.appTitle, style: Theme.of(context).textTheme.titleLarge),
        const Gap(4),
        Text("${t.common.version} ${appInfo.presentVersion}${windows ? ' · r${routing.revision}' : ''}"),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(t.pages.about.title),
        actions: [
          if (windows)
            IconButton(
              tooltip: t.common.addToClipboard,
              icon: const Icon(Icons.copy_rounded),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: appInfo.format()));
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(t.common.msg.export.clipboard.success)));
                }
              },
            )
          else
            PopupMenuButton(
              icon: Icon(AdaptiveIcon(context).more),
              itemBuilder: (context) {
                return [
                  PopupMenuItem(
                    child: Text(t.common.addToClipboard),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: appInfo.format()));
                    },
                  ),
                ];
              },
            ),
          const Gap(8),
        ],
      ),
      body: windowsPane(
        CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: windows
                  ? Card(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: .09),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                        child: Row(
                          children: [
                            Assets.images.logo.svg(width: 46, height: 46),
                            const Gap(14),
                            Expanded(child: heading),
                          ],
                        ),
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [Assets.images.logo.svg(width: 64, height: 64), const Gap(16), heading],
                      ),
                    ),
            ),
            SliverList(
              delegate: SliverChildListDelegate([
                if (!windows) ...conditionalTiles,
                if (!windows && conditionalTiles.isNotEmpty) const Divider(),
                if (windows) ...[
                  Card(child: Column(children: conditionalTiles)),
                  Card(
                    child: ListTile(
                      leading: MediaQuery.sizeOf(context).width < 460
                          ? null
                          : const DesktopGlyph(Icons.help_outline_rounded),
                      title: const Text('Помощь и сообщения об ошибках'),
                      subtitle: const Text(Constants.repository, maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.open_in_new),
                      onTap: () => UriUtils.tryLaunch(Uri.parse('${Constants.githubUrl}/issues')),
                    ),
                  ),
                  Card(
                    child: ExpansionTile(
                      leading: MediaQuery.sizeOf(context).width < 460
                          ? null
                          : const DesktopGlyph(Icons.more_horiz_rounded),
                      shape: const Border(),
                      collapsedShape: const Border(),
                      title: const Text('Ещё'),
                      children: [
                        ListTile(
                          title: Text(t.pages.about.openWorkingDir),
                          trailing: const Icon(Icons.folder_open),
                          onTap: () async {
                            final dirs = await ref.read(appDirectoriesProvider.future);
                            await UriUtils.tryLaunch(dirs.workingDir.uri);
                          },
                        ),
                        for (final link in [
                          (t.pages.about.sourceCode, Constants.githubUrl),
                          ('Исходный проект Hiddify', 'https://github.com/hiddify/hiddify-app'),
                          ('Канал проекта Hiddify', Constants.telegramChannelUrl),
                          (t.pages.about.termsAndConditions, Constants.termsAndConditionsUrl),
                          (t.pages.about.privacyPolicy, Constants.privacyPolicyUrl),
                          ('Лицензия', Constants.licenseUrl),
                        ])
                          ListTile(
                            title: Text(link.$1),
                            trailing: const Icon(Icons.open_in_new),
                            onTap: () => UriUtils.tryLaunch(Uri.parse(link.$2)),
                          ),
                        ListTile(
                          title: const Text('Лицензии компонентов'),
                          onTap: () => showLicensePage(
                            context: context,
                            applicationName: 'Hiddify App Routing',
                            applicationVersion: routing.currentTag,
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  ListTile(
                    title: Text(t.pages.about.reportProblem),
                    subtitle: Text(t.pages.about.reportProblemMsg),
                    trailing: const Icon(FluentIcons.chat_warning_24_regular),
                    onTap: () async {
                      await ref.read(dialogNotifierProvider.notifier).showReportProblem();
                    },
                  ),
                  ListTile(
                    title: Text(t.pages.about.sourceCode),
                    trailing: const Icon(FluentIcons.open_24_regular),
                    onTap: () async {
                      await UriUtils.tryLaunch(Uri.parse(Constants.githubUrl));
                    },
                  ),
                  ListTile(
                    title: Text(t.pages.about.telegramChannel),
                    trailing: const Icon(FluentIcons.open_24_regular),
                    onTap: () async {
                      await UriUtils.tryLaunchAppOrWeb(
                        Uri.parse(Constants.telegramChannelAppUrl),
                        Uri.parse(Constants.telegramChannelUrl),
                      );
                    },
                  ),
                  ListTile(
                    title: Text(t.pages.about.termsAndConditions),
                    trailing: const Icon(FluentIcons.open_24_regular),
                    onTap: () async {
                      await UriUtils.tryLaunch(Uri.parse(Constants.termsAndConditionsUrl));
                    },
                  ),
                  ListTile(
                    title: Text(t.pages.about.privacyPolicy),
                    trailing: const Icon(FluentIcons.open_24_regular),
                    onTap: () async {
                      await UriUtils.tryLaunch(Uri.parse(Constants.privacyPolicyUrl));
                    },
                  ),
                ],
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
