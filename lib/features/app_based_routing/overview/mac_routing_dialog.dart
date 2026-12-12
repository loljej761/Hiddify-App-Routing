import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hiddify/features/app_based_routing/model/mac_routing.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

Future<void> showMacRouting(BuildContext context) =>
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const MacRoutingDialog());

class MacRoutingDialog extends ConsumerStatefulWidget {
  const MacRoutingDialog({super.key});
  @override
  ConsumerState<MacRoutingDialog> createState() => _MacRoutingDialogState();
}

class _MacRoutingDialogState extends ConsumerState<MacRoutingDialog> {
  late final initial = ref.read(MacRouting.preferences);
  late MacMode mode = initial.mode;
  late bool podkop = initial.podkop;
  late final apps = initial.apps.toSet();
  late final sites = TextEditingController(text: initial.sites.join('\n'));
  late Future<List<String>> catalog = MacRouting.installed();
  String query = '';
  String? error;
  bool busy = false;
  bool get ru => Localizations.localeOf(context).languageCode == 'ru';
  String tr(String a, String b) => ru ? a : b;

  @override
  void dispose() {
    sites.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final domains = WindowsAppRouting.domains(sites.text);
      if (mode != MacMode.standard && domains.isEmpty && apps.isEmpty) {
        error = tr('Выберите приложение или добавьте сайт.', 'Choose an app or enter a domain.');
        return;
      }
      if (mode != MacMode.standard) {
        for (final path in apps) {
          try {
            await MacRouting.executables(path);
          } on FileSystemException {
            error =
                '${tr('Снимите отметку с недоступного приложения', 'Deselect the unavailable application')} · ${p.basename(path)}';
            return;
          }
        }
      }
      if (!mounted) return;
      final next = MacRouting(mode: mode, apps: apps.toList(), sites: domains, podkop: podkop);
      await ref.read(MacRouting.preferences.notifier).update(next);
      if (!mounted) return;
      if (ref.read(MacRouting.preferences) != next) throw StateError('save');
      if (mode != MacMode.standard && ref.read(ConfigOptions.serviceMode) != ServiceMode.tun) {
        await ref.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.tun);
        if (!mounted) return;
        if (ref.read(ConfigOptions.serviceMode) != ServiceMode.tun) throw StateError('tun');
      }
      Navigator.of(context).pop();
    } on FormatException catch (e) {
      if (mounted) error = '${tr('Проверьте домен', 'Check domain')} · ${e.message}';
    } catch (_) {
      if (mounted) error = tr('Не удалось применить настройки.', 'Could not apply routing settings.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget appList() => FutureBuilder<List<String>>(
    future: catalog,
    builder: (context, snapshot) {
      if (!snapshot.hasData && !snapshot.hasError) return const Center(child: CircularProgressIndicator());
      final all = snapshot.data ?? const <String>[];
      final items = {
        ...initial.apps,
        ...all,
      }.where((e) => p.basename(e).toLowerCase().contains(query.toLowerCase())).toList();
      if (items.isEmpty) return Center(child: Text(tr('Приложения не найдены', 'No apps found')));
      return Scrollbar(
        child: ListView.builder(
          primary: false,
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(p.basenameWithoutExtension(item), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                all.contains(item) ? item : tr('Не найдено', 'Unavailable'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              value: apps.contains(item),
              onChanged: (v) => setState(() {
                if (v == true) {
                  apps.add(item);
                } else {
                  apps.remove(item);
                }
                error = null;
              }),
            );
          },
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final tun = ref.watch(ConfigOptions.serviceMode) == ServiceMode.tun;
    final active = mode != MacMode.standard;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 525,
        height: 610,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Панель VPN', 'VPN controls'), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 14),
              Expanded(
                child: AbsorbPointer(
                  absorbing: busy,
                  child: ListView(
                    primary: false,
                    children: [
                      SegmentedButton<MacMode>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(value: MacMode.standard, label: Text(tr('Обычный', 'Standard'))),
                          ButtonSegment(value: MacMode.selected, label: Text(tr('Только эти', 'Only these'))),
                          ButtonSegment(value: MacMode.except, label: Text(tr('Кроме них', 'Except these'))),
                        ],
                        selected: {mode},
                        onSelectionChanged: (v) => setState(() {
                          mode = v.single;
                          error = null;
                        }),
                      ),
                      const SizedBox(height: 10),
                      Text(switch (mode) {
                        MacMode.standard => tr(
                          'Действуют обычные правила. Списки сохраняются.',
                          'Standard rules apply. Your lists are kept.',
                        ),
                        MacMode.selected => tr(
                          'Через VPN идут выбранные приложения и сайты. Остальное — напрямую.',
                          'Only selected apps and sites use VPN. Other traffic goes directly.',
                        ),
                        MacMode.except => tr(
                          'Выбранные приложения и сайты идут напрямую. Остальное — через VPN.',
                          'Selected apps and sites connect directly. Other traffic uses VPN.',
                        ),
                      }),
                      if (active && !tun)
                        Text(tr('При сохранении включится режим VPN (TUN).', 'Saving switches to VPN (TUN) mode.')),
                      if (active) ...[
                        const SizedBox(height: 16),
                        TextField(
                          controller: sites,
                          minLines: 2,
                          maxLines: 4,
                          decoration: InputDecoration(
                            labelText: tr('Сайты', 'Sites'),
                            hintText: 'example.org\nexample.net',
                            helperText: tr(
                              'Домены без https://, включая поддомены',
                              'Enter domains without https://. Subdomains included.',
                            ),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          onChanged: (value) => setState(() => query = value.trim()),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search),
                            hintText: tr('Поиск в «Программах»', 'Search Applications'),
                            suffixIcon: IconButton(
                              tooltip: tr('Обновить список', 'Refresh apps'),
                              onPressed: () => setState(() => catalog = MacRouting.installed()),
                              icon: const Icon(Icons.refresh),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(child: Text('${tr('Выбрано приложений', 'Selected apps')} · ${apps.length}')),
                            TextButton(
                              onPressed: apps.isEmpty ? null : () => setState(apps.clear),
                              child: Text(tr('Снять все', 'Deselect all')),
                            ),
                          ],
                        ),
                        SizedBox(height: 165, child: appList()),
                        if (mode == MacMode.selected)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(tr('Совместимость с Podkop', 'Podkop compatibility')),
                            subtitle: Text(tr('DNS роутера для прямых соединений', 'Router DNS for direct traffic')),
                            value: podkop,
                            onChanged: (v) => setState(() => podkop = v),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              if (error != null)
                Text(
                  error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: busy ? null : () => Navigator.pop(context),
                    child: Text(tr('Отмена', 'Cancel')),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(onPressed: busy ? null : save, child: Text(tr('Сохранить', 'Save'))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
