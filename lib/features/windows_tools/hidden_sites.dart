import 'package:flutter/material.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/windows_tools/site_groups.dart';
import 'package:hiddify/features/windows_tools/site_strings.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

final hiddenSites = PreferencesNotifier.create<List<String>, List<String>>('windows-hidden-site-suggestions', const []);

typedef ChangeHiddenSite = Future<List<String>?> Function(String host, bool hide);

// The tray and the editor may both write while a preferences write is pending.
// Serialize individual changes and read the newest list inside the queue.
final changeHiddenSite = Provider<ChangeHiddenSite>((ref) {
  var tail = Future<void>.value();
  return (host, hide) {
    final task = tail.then<List<String>?>((_) async {
      try {
        final next = ref.read(hiddenSites).toSet();
        final root = serviceRoot(host);
        if (hide) {
          next.add(root);
        } else {
          next.remove(root);
        }
        final updated = next.toList()..sort();
        await ref.read(hiddenSites.notifier).update(updated);
        return identical(ref.read(hiddenSites), updated) ? updated : null;
      } catch (_) {
        return null;
      }
    });
    tail = task.then<void>((_) {});
    return task;
  };
});

bool hiddenSuggestion(String host, Iterable<String> hidden) {
  final root = serviceRoot(host);
  return hidden.any((entry) => withinSite(root, entry) || withinSite(host, entry));
}

class SuggestionActions extends StatelessWidget {
  const SuggestionActions({super.key, required this.host, required this.onHide, required this.icon});
  final String host;
  final ValueChanged<String>? onHide;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (onHide != null)
        IconButton(
          tooltip: siteStrings(context).hideSite(host: host),
          icon: const Icon(Icons.visibility_off_outlined, size: 18),
          onPressed: () => onHide!(host),
        ),
      Icon(icon, size: 20),
    ],
  );
}

class HiddenSitesDialog extends StatefulWidget {
  const HiddenSitesDialog({super.key, required this.sites, required this.restore});
  final List<String> sites;
  final Future<bool> Function(String) restore;
  @override
  State<HiddenSitesDialog> createState() => _HiddenSitesDialogState();
}

class _HiddenSitesDialogState extends State<HiddenSitesDialog> {
  late final remaining = widget.sites.toList();
  bool busy = false;
  bool failed = false;
  @override
  Widget build(BuildContext context) {
    final tr = siteStrings(context);
    return AlertDialog(
      title: Text(tr.hiddenSites),
      insetPadding: const EdgeInsets.all(14),
      content: SizedBox(
        width: 390,
        height: 300,
        child: ListView.builder(
          itemCount: remaining.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Text(failed ? tr.hiddenError : tr.hiddenHint, style: Theme.of(context).textTheme.bodySmall);
            }
            final site = remaining[index - 1];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(site),
              trailing: IconButton(
                tooltip: tr.restoreSite(host: site),
                icon: const Icon(Icons.visibility_outlined),
                onPressed: busy
                    ? null
                    : () async {
                        setState(() => busy = true);
                        final ok = await widget.restore(site);
                        if (!mounted) return;
                        setState(() {
                          busy = false;
                          failed = !ok;
                          if (ok) remaining.remove(site);
                        });
                        if (remaining.isEmpty) Navigator.pop(this.context);
                      },
              ),
            );
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr.closeList))],
    );
  }
}
