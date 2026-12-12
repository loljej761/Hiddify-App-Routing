import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/notification/in_app_notification_controller.dart';
import 'package:hiddify/core/router/dialog/dialog_notifier.dart';
import 'package:hiddify/features/app_based_routing/model/mac_routing.dart';
import 'package:hiddify/features/app_based_routing/model/site_dependencies.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/proxy/deep_search/deep_search_prompt.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/settings/notifier/config_option/config_option_notifier.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hiddify/utils/custom_loggers.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

final _scanSettings = Provider.autoDispose((ref) {
  final routing = ref.watch(MacRouting.preferences);
  final connected = ref.watch(connectionNotifierProvider.select((s) => s.asData?.value.isConnected == true));
  final enabled =
      connected &&
      ref.watch(checkAllSites) &&
      routing.mode == MacMode.selected &&
      ref.watch(ConfigOptions.serviceMode) == ServiceMode.systemProxy &&
      ref.watch(ConfigOptions.enableMixedPort);
  return (routing.sites, enabled ? ref.watch(ConfigOptions.mixedPort) : null);
});

class ConnectionWrapper extends StatefulHookConsumerWidget {
  const ConnectionWrapper(this.child, {super.key});

  final Widget child;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ConnectionWrapperState();
}

class _ConnectionWrapperState extends ConsumerState<ConnectionWrapper> with AppLogger {
  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      ref.listenManual(_scanSettings, (_, next) {
        Future.microtask(() {
          if (!mounted || ref.read(_scanSettings) != next) return;
          final (sites, port) = next;
          ref.read(siteDependencies).configure(sites, port);
        });
      }, fireImmediately: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    // proxy mode routes nothing by itself: when the user picks it, how apps are pointed at it
    ref.listen(ConfigOptions.serviceMode, (previous, next) async {
      if (previous != next && next == ServiceMode.proxy && !ref.read(ConfigOptions.hideLocalProxyOnPick)) {
        await ref.read(dialogNotifierProvider.notifier).showLocalProxy(onPick: true);
      }
    });

    // a proxy whose search for a way through gave up is offered a deep search
    ref.listen(deepSearchPromptProvider, (_, _) {});

    ref.listen(configOptionNotifierProvider, (previous, next) async {
      if (next case AsyncData(value: true)) {
        final t = ref.read(translationsProvider).requireValue;
        ref
            .read(inAppNotificationControllerProvider)
            .showInfoToast(
              t.connection.reconnectMsg,
              // actionText: t.connection.reconnect,
              // callback: () async {
              //   await ref
              //       .read(connectionNotifierProvider.notifier)
              //       .reconnect(await ref.read(activeProfileProvider.future));
              // },
            );
        await ref.read(connectionNotifierProvider.notifier).reconnect(await ref.read(activeProfileProvider.future));
      }
    });

    return widget.child;
  }
}
