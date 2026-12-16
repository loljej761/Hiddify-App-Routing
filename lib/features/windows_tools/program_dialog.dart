import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/app_based_routing/overview/windows_app_picker.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/windows_tools/route_conflict.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

WindowsAppRouting withProgramPins(WindowsAppRouting config, List<String> pins) => config.withPins(pins);
WindowsAppRouting programChoice(WindowsAppRouting current, List<String> names) {
  if (names.isNotEmpty) return current.useApps(names);
  return current.clearApps();
}

Future<bool> showProgramDialog(
  BuildContext context,
  WidgetRef ref, {
  List<String>? draft,
  List<String>? draftPins,
}) async {
  final current = ref.read(WindowsAppRouting.preferences);
  final proxy = ref.read(ConfigOptions.serviceMode) != ServiceMode.tun;
  final ru = Localizations.localeOf(context).languageCode == 'ru';
  final result = await showDialog<WindowsAppSelection>(
    context: context,
    builder: (_) => WindowsAppPicker(
      quick: true,
      initialPins: draftPins ?? current.pinned,
      allowEmpty: current.isSelective,
      emptyHint: !current.isSelective
          ? null
          : current.combined
          ? (ru ? 'Через VPN останутся только выбранные сайты.' : 'Only selected sites will use VPN.')
          : (ru ? 'После очистки будут действовать правила профиля.' : 'Clearing apps restores profile rules.'),
      selectionTitle: ru ? 'Программы через VPN' : 'Apps using VPN',
      hint: proxy
          ? (ru
                ? 'Список сохранится для VPN (TUN). Прокси останется включённым в настройках.'
                : 'Saved for VPN (TUN). The proxy setting will stay unchanged.')
          : current.excluding
          ? (ru ? 'При сохранении выбор заменит исключения.' : 'Saving replaces exceptions.')
          : current.bySite
          ? (ru ? 'Выбранные сайты продолжат работать через VPN.' : 'Selected sites will also use VPN.')
          : (ru
                ? 'Отметьте программы или выберите файл .exe. Остальной трафик пойдёт напрямую.'
                : 'Select running apps or browse for an .exe file. Other traffic goes directly.'),
      favorites: current.favorites(ref.read(WindowsAppRouting.startupApps)),
      initialApps: draft ?? (current.isSelective ? current.selected : const []),
    ),
  );
  if (result == null || !context.mounted) return false;
  void warn() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ru ? 'Проверьте правила и повторите выбор.' : 'Check your rules and try again.')),
    );
  }

  if (ref.read(WindowsAppRouting.preferences) != current) {
    final choice = await reviewConflict(context, result.apps);
    if (!context.mounted || choice == null) return false;
    if (choice == DraftChoice.reload) return showProgramDialog(context, ref);
    final latest = ref.read(WindowsAppRouting.preferences);
    return showProgramDialog(
      context,
      ref,
      draft: replayChanges(
        current.isSelective ? current.selected : [],
        result.apps,
        latest.isSelective ? latest.selected : [],
      ),
      draftPins: replayChanges(current.pinned, result.pins, latest.pinned),
    );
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
  return !pinsOnly && result.apps.isNotEmpty;
}
