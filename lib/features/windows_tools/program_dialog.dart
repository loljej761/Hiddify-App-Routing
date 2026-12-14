import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_picker.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

WindowsAppRouting withProgramPins(WindowsAppRouting config, List<String> pins) => WindowsAppRouting(
  mode: config.mode,
  selected: config.selected,
  pinned: WindowsAppRouting.uniqueApps(pins),
  targets: config.targets,
  savedSites: config.savedSites,
  directSites: config.directSites,
);
WindowsAppRouting programChoice(WindowsAppRouting current, List<String> names) {
  if (names.isNotEmpty) return current.useApps(names);
  if (!current.isSelective) return current;
  return WindowsAppRouting(
    mode: current.combined ? WindowsAppRoutingMode.sites : WindowsAppRoutingMode.standard,
    pinned: WindowsAppRouting.uniqueApps([...current.pinned, ...current.selected]),
    targets: current.combined ? current.sites : const [],
    savedSites: current.sites,
    directSites: current.directSites,
  );
}

Future<bool> showProgramDialog(BuildContext context, WidgetRef ref) async {
  final current = ref.read(WindowsAppRouting.preferences);
  final proxy = ref.read(ConfigOptions.serviceMode) != ServiceMode.tun;
  final ru = Localizations.localeOf(context).languageCode == 'ru';
  final result = await showDialog<WindowsAppSelection>(
    context: context,
    builder: (_) => WindowsAppPicker(
      quick: true,
      initialPins: current.pinned,
      allowEmpty: current.isSelective,
      emptyHint: !current.isSelective
          ? null
          : current.combined
          ? (ru ? 'Через VPN останутся только выбранные сайты.' : 'Only selected sites will use VPN.')
          : (ru
                ? 'Без выбора программ весь трафик пойдёт через VPN.'
                : 'Without an app selection all traffic will use VPN.'),
      selectionTitle: ru ? 'Программы через VPN' : 'Apps using VPN',
      hint: proxy
          ? (ru ? 'При сохранении включится режим VPN (TUN).' : 'Saving switches to VPN (TUN) mode.')
          : current.excluding
          ? (ru ? 'При сохранении выбор заменит исключения.' : 'Saving replaces exceptions.')
          : current.bySite
          ? (ru ? 'Выбранные сайты продолжат работать через VPN.' : 'Selected sites will also use VPN.')
          : (ru
                ? 'Отметьте программы или выберите файл .exe. Остальной трафик пойдёт напрямую.'
                : 'Select running apps or browse for an .exe file. Other traffic goes directly.'),
      favorites: current.favorites(ref.read(WindowsAppRouting.startupApps)),
      initialApps: current.isSelective ? current.selected : const [],
    ),
  );
  if (result == null || !context.mounted) return false;
  void warn() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ru ? 'Проверьте правила и повторите выбор.' : 'Check your rules and try again.')),
    );
  }

  if (ref.read(WindowsAppRouting.preferences) != current) {
    warn();
    return false;
  }
  final pinsOnly =
      listEquals(result.apps, current.isSelective ? current.selected : const <String>[]) &&
      !listEquals(result.pins, current.pinned);
  final next = withProgramPins(pinsOnly ? current : programChoice(current, result.apps), result.pins);
  await ref.read(WindowsAppRouting.preferences.notifier).update(next);
  if (!context.mounted) return false;
  if (ref.read(WindowsAppRouting.preferences) != next) {
    warn();
    return false;
  }
  if (!pinsOnly && proxy && result.apps.isNotEmpty) {
    await ref.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.tun);
    if (!context.mounted) return false;
    if (ref.read(ConfigOptions.serviceMode) != ServiceMode.tun) {
      warn();
      return false;
    }
  }
  return result.apps.isNotEmpty;
}
