import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

/// Keep the caption outside the navigator so dialogs and compact mode can
/// still be moved, minimized and closed through the usual window listener.
class WindowsFrame extends StatelessWidget {
  const WindowsFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Directionality(
          textDirection: TextDirection.ltr,
          child: GestureDetector(
            onSecondaryTap: windowManager.popUpWindowMenu,
            child: SizedBox(
              height: kWindowCaptionHeight,
              child: WindowCaption(backgroundColor: theme.scaffoldBackgroundColor, brightness: theme.brightness),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
