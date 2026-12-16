import 'package:flutter/material.dart';

enum DraftChoice { reload, review }

// Only replay explicit additions and removals, never replace the newer list.
List<String> replayChanges(List<String> before, List<String> edited, List<String> current) {
  final removed = before.toSet().difference(edited.toSet());
  final additions = edited.toSet().difference(before.toSet());
  return {...current.where((item) => !removed.contains(item)), ...additions}.toList();
}

Future<DraftChoice?> reviewConflict(BuildContext context, Iterable<String> draft) => showDialog<DraftChoice>(
  context: context,
  barrierDismissible: false,
  builder: (ctx) => AlertDialog(
    scrollable: true,
    title: const Text('Правила изменились'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Ничего не записано. Можно открыть новые правила или перенести изменения в черновик и проверить их перед сохранением.',
        ),
        const SizedBox(height: 12),
        SelectableText(draft.isEmpty ? 'Пустой список' : draft.join('\n')),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Закрыть')),
      TextButton(onPressed: () => Navigator.pop(ctx, DraftChoice.reload), child: const Text('Перечитать')),
      FilledButton(onPressed: () => Navigator.pop(ctx, DraftChoice.review), child: const Text('Проверить черновик')),
    ],
  ),
);
