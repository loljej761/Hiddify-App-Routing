import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:hiddify/core/theme/app_theme_mode.dart';
import 'package:hiddify/core/theme/theme_extensions.dart';
import 'package:hiddify/utils/platform_utils.dart';

class AppTheme {
  AppTheme(this.mode, this.fontFamily, [this.accent = 0xff087f7a]);
  final int accent;
  final AppThemeMode mode;
  final String fontFamily;

  ThemeData lightTheme(ColorScheme? colors) => _materialTheme(Brightness.light, colors);

  ThemeData darkTheme(ColorScheme? colors) => _materialTheme(Brightness.dark, colors);

  ThemeData _materialTheme(Brightness brightness, ColorScheme? platformColors) {
    final desktop = PlatformUtils.isWindows || PlatformUtils.isMacOS;
    final dark = brightness == Brightness.dark;
    final scheme = desktop
        ? ColorScheme.fromSeed(seedColor: Color(accent), brightness: brightness).copyWith(
            surface: dark ? const Color(0xff101623) : const Color(0xfff3f5fa),
            surfaceContainer: dark ? const Color(0xff151e2f) : Colors.white,
            surfaceContainerLow: dark ? const Color(0xff1b2537) : Colors.white,
            surfaceContainerHigh: dark ? const Color(0xff212d41) : Colors.white,
            onSurface: dark ? const Color(0xffeff4ff) : const Color(0xff17233b),
            onSurfaceVariant: dark ? const Color(0xffb1bfd6) : const Color(0xff56647c),
            outlineVariant: dark ? const Color(0xff354158) : const Color(0xffdce2ed),
          )
        : platformColors ?? ColorScheme.fromSeed(seedColor: const Color(0xFF293CA0), brightness: brightness);
    final background = brightness == Brightness.dark && mode.trueBlack ? Colors.black : scheme.surface;
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      fontFamily: fontFamily,
      extensions: const <ThemeExtension<dynamic>>{ConnectionButtonTheme.light},
    );
    if (!desktop) return base;
    final panelShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    return base.copyWith(
      textTheme: base.textTheme.copyWith(
        titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -.15),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: scheme.onSurface,
        scrolledUnderElevation: 0,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
          letterSpacing: -.3,
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.primary.withValues(alpha: .13),
        selectedIconTheme: IconThemeData(color: scheme.primary),
        selectedLabelTextStyle: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w700),
        unselectedLabelTextStyle: TextStyle(color: scheme.onSurfaceVariant),
        groupAlignment: -1,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.primary.withValues(alpha: .13),
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: scheme.surfaceContainerLow,
        shape: PlatformUtils.isWindows
            ? panelShape
            : panelShape.copyWith(side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .65))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        shape: panelShape,
        elevation: PlatformUtils.isWindows ? 0 : null,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant.withValues(alpha: .72), space: 24),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        iconColor: scheme.onSurfaceVariant,
        minVerticalPadding: 11,
        titleTextStyle: base.textTheme.titleMedium?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
        subtitleTextStyle: base.textTheme.bodyMedium?.copyWith(
          fontSize: 13,
          height: 1.45,
          color: scheme.onSurfaceVariant,
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: scheme.primary, width: PlatformUtils.isWindows ? 2 : 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
      ),
    );
  }

  CupertinoThemeData cupertinoThemeData(bool sysDark, ColorScheme? lightColorScheme, ColorScheme? darkColorScheme) {
    final bool isDark = switch (mode) {
      AppThemeMode.system => sysDark,
      AppThemeMode.light => false,
      AppThemeMode.dark => true,
      AppThemeMode.black => true,
    };
    final def = CupertinoThemeData(brightness: isDark ? Brightness.dark : Brightness.light);
    // final def = CupertinoThemeData(brightness: Brightness.dark);

    // return def;
    final defaultMaterialTheme = isDark ? darkTheme(darkColorScheme) : lightTheme(lightColorScheme);
    return MaterialBasedCupertinoThemeData(
      materialTheme: defaultMaterialTheme.copyWith(
        cupertinoOverrideTheme: def.copyWith(
          textTheme: CupertinoTextThemeData(
            textStyle: def.textTheme.textStyle.copyWith(fontFamily: fontFamily),
            actionTextStyle: def.textTheme.actionTextStyle.copyWith(fontFamily: fontFamily),
            navActionTextStyle: def.textTheme.navActionTextStyle.copyWith(fontFamily: fontFamily),
            navTitleTextStyle: def.textTheme.navTitleTextStyle.copyWith(fontFamily: fontFamily),
            navLargeTitleTextStyle: def.textTheme.navLargeTitleTextStyle.copyWith(fontFamily: fontFamily),
            pickerTextStyle: def.textTheme.pickerTextStyle.copyWith(fontFamily: fontFamily),
            dateTimePickerTextStyle: def.textTheme.dateTimePickerTextStyle.copyWith(fontFamily: fontFamily),
            tabLabelTextStyle: def.textTheme.tabLabelTextStyle.copyWith(fontFamily: fontFamily),
          ).copyWith(),
          barBackgroundColor: def.barBackgroundColor,
          scaffoldBackgroundColor: def.scaffoldBackgroundColor,
        ),
      ),
    );
  }
}
