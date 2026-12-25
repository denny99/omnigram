// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/popup_style.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

abstract class FluffyThemes {
  static const double columnWidth = 380.0;

  static const double maxTimelineWidth = columnWidth * 2;

  static const double navRailWidth = 80.0;

  /// Messenger: Anteil des Verlaufs, den eine Blase auf breiten Fenstern
  /// höchstens einnimmt.
  static const double wideBubbleWidthFactor = 0.65;

  /// Messenger: Höchstbreite einer Blase im Verlauf der Breite
  /// [timelineWidth]. Auf dem Handy und in schmalen Fenstern (bis
  /// [maxTimelineWidth]) wie bei FluffyChat 1,5 Spalten, im breiteren Verlauf
  /// bis zu [wideBubbleWidthFactor] davon.
  static double bubbleMaxWidth(double timelineWidth) {
    const narrow = columnWidth * 1.5;
    if (!timelineWidth.isFinite || timelineWidth <= maxTimelineWidth) {
      return narrow;
    }
    final wide = timelineWidth * wideBubbleWidthFactor;
    return wide > narrow ? wide : narrow;
  }

  static bool isColumnModeByWidth(double width) =>
      width > columnWidth * 2 + navRailWidth;

  static bool isColumnMode(BuildContext context) =>
      isColumnModeByWidth(MediaQuery.sizeOf(context).width);

  /// Messenger: Breite der kompakten Chatliste (nur Bild, Name und
  /// Ungelesen), die zwischen Tablet-Modus und breitem Fenster gilt.
  static const double compactChatListWidth = 240.0;

  /// Messenger: bis zu dieser Fensterbreite ist die Chatliste im
  /// Spaltenmodus kompakt, damit dem Chat mehr Platz bleibt (z. B. ein
  /// Fenster über die halbe Breite eines 1080p-Bildschirms).
  static const double compactChatListMaxWindowWidth = 1150.0;

  static bool isCompactChatListByWidth(double width) =>
      isColumnModeByWidth(width) && width < compactChatListMaxWindowWidth;

  static bool isCompactChatList(BuildContext context) =>
      isCompactChatListByWidth(MediaQuery.sizeOf(context).width);

  static bool isThreeColumnMode(BuildContext context) =>
      MediaQuery.sizeOf(context).width > FluffyThemes.columnWidth * 3.5;

  static LinearGradient backgroundGradient(BuildContext context, int alpha) {
    final colorScheme = Theme.of(context).colorScheme;
    return LinearGradient(
      begin: Alignment.topCenter,
      colors: [
        colorScheme.primaryContainer.withAlpha(alpha),
        colorScheme.secondaryContainer.withAlpha(alpha),
        colorScheme.tertiaryContainer.withAlpha(alpha),
        colorScheme.primaryContainer.withAlpha(alpha),
      ],
    );
  }

  static const Duration animationDuration = Duration(milliseconds: 250);
  static const Curve animationCurve = Curves.easeInOut;

  /// Das Farbschema der App, auch ohne [BuildContext] (Homescreen-Widgets).
  static ColorScheme colorSchemeOf(Brightness brightness, [Color? seed]) =>
      ColorScheme.fromSeed(
        brightness: brightness,
        seedColor: seed ?? Color(AppSettings.colorSchemeSeedInt.value),
        dynamicSchemeVariant: DynamicSchemeVariant.rainbow,
      );

  static ThemeData buildTheme(
    BuildContext context,
    Brightness brightness, [
    Color? seed,
  ]) {
    final colorScheme = colorSchemeOf(brightness, seed);
    final isColumnMode = FluffyThemes.isColumnMode(context);
    final dividerColor = brightness == Brightness.dark
        ? colorScheme.surfaceContainerHighest
        : colorScheme.surfaceContainer;
    // Messenger (Dialog-Stil): Dialoge, Popups und Toasts, siehe
    // popup_style.dart.
    final popup = PopupStyle.fromScheme(colorScheme);
    final popupText = PopupStyle.textThemeFor(colorScheme);
    return ThemeData(
      visualDensity: VisualDensity.standard,
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      dividerColor: dividerColor,
      extensions: [AppColors.from(colorScheme, brightness), popup],

      popupMenuTheme: PopupMenuThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          iconColor: colorScheme.onSurface,
          disabledIconColor: colorScheme.onSurface,
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: colorScheme.onSurface.withAlpha(128),
        selectionHandleColor: colorScheme.secondary,
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
        ),
        contentPadding: const EdgeInsets.all(12),
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        backgroundColor: colorScheme.surfaceContainer,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        ),
      ),
      appBarTheme: AppBarTheme(
        toolbarHeight: isColumnMode ? 72 : 56,
        surfaceTintColor: isColumnMode ? colorScheme.surface : null,
        backgroundColor: isColumnMode ? colorScheme.surface : null,
        actionsPadding: isColumnMode
            ? const EdgeInsets.symmetric(horizontal: 16.0)
            : null,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: brightness.reversed,
          statusBarBrightness: brightness,
          systemNavigationBarIconBrightness: brightness.reversed,
          systemNavigationBarColor: colorScheme.surface,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: BorderSide(width: 1, color: colorScheme.primary),
          shape: RoundedRectangleBorder(
            side: BorderSide(color: colorScheme.primary),
            borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
          ),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        strokeCap: StrokeCap.round,
        circularTrackColor: colorScheme.primaryContainer,
      ),
      snackBarTheme: popup.snackBarTheme(
        popupText,
        showCloseIcon: isColumnMode ? true : null,
        width: isColumnMode ? FluffyThemes.columnWidth * 1.5 : null,
      ),
      dialogTheme: popup.dialogTheme(popupText),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: colorScheme.secondaryContainer,
          foregroundColor: colorScheme.onSecondaryContainer,
          elevation: 0,
          padding: const EdgeInsets.all(16),
          textStyle: const TextStyle(fontSize: 16),
        ),
      ),
    );
  }
}

extension on Brightness {
  Brightness get reversed =>
      this == Brightness.dark ? Brightness.light : Brightness.dark;
}

extension BubbleColorTheme on ThemeData {
  Color get bubbleColor => brightness == Brightness.light
      ? colorScheme.primary
      : colorScheme.primaryContainer;

  Color get onBubbleColor => brightness == Brightness.light
      ? colorScheme.onPrimary
      : colorScheme.onPrimaryContainer;

  Color get secondaryBubbleColor => HSLColor.fromColor(
    brightness == Brightness.light
        ? colorScheme.tertiary
        : colorScheme.tertiaryContainer,
  ).withSaturation(0.5).toColor();
}
