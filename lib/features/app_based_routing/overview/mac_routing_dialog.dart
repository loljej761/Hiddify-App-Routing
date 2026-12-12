import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hiddify/features/app_based_routing/model/mac_routing.dart';
import 'package:hiddify/features/app_based_routing/model/site_dependencies.dart';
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
  late ServiceMode service = ref.read(ConfigOptions.serviceMode);
  ServiceMode get target => service == ServiceMode.proxy && mode != MacMode.standard ? ServiceMode.tun : service;
  late final apps = initial.apps.toSet();
  late final sites = TextEditingController(text: initial.sites.join('\n'));
  late Future<List<String>> catalog = MacRouting.installed();
  late bool checkAll = ref.read(checkAllSites);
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
      if (target == ServiceMode.systemProxy && !ref.read(ConfigOptions.enableMixedPort)) {
        error = tr('Включите порт прокси в настройках «Входящие».', 'Enable the proxy port in Inbound settings.');
        return;
      }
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
      if (ref.read(ConfigOptions.serviceMode) != target) {
        await ref.read(ConfigOptions.serviceMode.notifier).update(target);
        if (!mounted) return;
        if (ref.read(ConfigOptions.serviceMode) != target) throw StateError('service');
      }
      if (mode == MacMode.selected && target == ServiceMode.systemProxy) {
        await ref.read(checkAllSites.notifier).update(checkAll);
        if (!mounted) return;
        if (ref.read(checkAllSites) != checkAll) throw StateError('checkAllSites');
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

  Widget recommendations() {
    final data = ref.watch(siteDependencies);
    List<String> draft;
    try {
      draft = WindowsAppRouting.domains(sites.text);
    } on FormatException {
      return const SizedBox.shrink();
    }
    final options = data.sources.keys.where((h) => !covered(h, draft) && draft.contains(data.sources[h])).toList()
      ..sort((a, b) => (data.failures.contains(a) ? 0 : 1).compareTo(data.failures.contains(b) ? 0 : 1));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: checkAll,
          onChanged: busy ? null : (v) => setState(() => checkAll = v),
          title: Text(tr('Проверять все сайты в списке VPN', 'Check all sites in the VPN list')),
          subtitle: Text(
            tr(
              'После сохранения и при подключении ищем связанные домены через прокси без cookies.',
              'Look for related domains through the proxy without cookies on save and connection.',
            ),
          ),
        ),
        if (checkAll && data.scanning) const LinearProgressIndicator(),
        if (checkAll && data.unavailable.isNotEmpty)
          Text("${tr('Не удалось проверить', 'Could not check')} · ${data.unavailable.join(', ')}"),
        if (checkAll && options.isNotEmpty) ...[
          Text(tr('Связанные домены', 'Related domains'), style: Theme.of(context).textTheme.titleMedium),
          Text(
            tr(
              'Могут включать аналитику и рекламу. Выберите нужные и сохраните.',
              'May include ads or analytics. Select the ones you need and save.',
            ),
          ),
          for (final host in options)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(host),
              subtitle: Text(
                [
                  data.sources[host]!,
                  if (data.failures.contains(host)) tr('Ошибка напрямую', 'Direct connection failed'),
                ].join(' · '),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.add),
                tooltip: tr('Добавить в список', 'Add to list'),
                onPressed: busy
                    ? null
                    : () => setState(() {
                        sites.text = [sites.text.trim(), host].join('\n');
                      }),
              ),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final systemProxy = target == ServiceMode.systemProxy;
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
                      if (ServiceMode.choices.contains(ServiceMode.systemProxy))
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(tr('Системный прокси без TUN', 'System proxy without TUN')),
                          subtitle: Text(
                            tr(
                              'Только для программ, использующих прокси macOS. Остальной трафик идёт вне VPN.',
                              'Only apps using the macOS proxy are covered. Other traffic bypasses the VPN.',
                            ),
                          ),
                          value: systemProxy,
                          onChanged: (v) => setState(() => service = v ? ServiceMode.systemProxy : ServiceMode.tun),
                        ),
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
                      if (active && service == ServiceMode.proxy)
                        Text(tr('При сохранении включится режим VPN (TUN).', 'Saving switches to VPN (TUN) mode.')),
                      if (active) ...[
                        const SizedBox(height: 16),
                        TextField(
                          controller: sites,
                          onChanged: (_) => setState(() {}),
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
                        if (mode == MacMode.selected && systemProxy) recommendations(),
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
                      ],
                      if (target != ServiceMode.proxy)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(tr('Совместимость с Podkop', 'Podkop compatibility')),
                          subtitle: Text(tr('DNS роутера для прямых соединений', 'Router DNS for direct traffic')),
                          value: podkop,
                          onChanged: (v) => setState(() => podkop = v),
                        ),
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
