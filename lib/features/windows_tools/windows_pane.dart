import 'package:flutter/material.dart';
import 'package:hiddify/utils/platform_utils.dart';

/// Match the routing panel's reading width without creating another scroll view.
Widget windowsPane(Widget child, {bool surface = false, double width = 720}) {
  if (!PlatformUtils.isWindows) return child;
  return Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        child: surface ? Card(clipBehavior: Clip.antiAlias, child: child) : child,
      ),
    ),
  );
}

class WindowsGroup extends StatelessWidget {
  const WindowsGroup({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, row) in children.indexed) ...[
            if (index != 0) const Divider(height: 1, indent: 64, endIndent: 14),
            row,
          ],
        ],
      ),
    );
  }
}

class WindowsSectionTitle extends StatelessWidget {
  const WindowsSectionTitle(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(6, 8, 6, 3),
        child: Text(
          title,
          style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
