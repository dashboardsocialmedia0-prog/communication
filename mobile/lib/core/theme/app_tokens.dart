import 'package:flutter/material.dart';

/// Design tokens extracted directly from Stitch's `speak_with_subha_design_system.md`.
abstract final class AppColors {
  // Dark Mode (Default)
  static const darkPrimary = Color(0xFFFFFFFF);
  static const darkOnPrimary = Color(0xFF0A0A0A);
  static const darkPrimaryContainer = Color(0xFF262626);
  static const darkOnPrimaryContainer = Color(0xFFFFFFFF);
  static const darkSecondary = Color(0xFFD4D4D4);
  static const darkOnSecondary = Color(0xFF0A0A0A);
  static const darkSecondaryContainer = Color(0xFF1F1F1F);
  static const darkOnSecondaryContainer = Color(0xFFF5F5F5);
  static const darkSurface = Color(0xFF0A0A0A);
  static const darkOnSurface = Color(0xFFFFFFFF);
  static const darkOnSurfaceVariant = Color(0xFFA3A3A3);
  static const darkSurfaceContainerLow = Color(0xFF121212);
  static const darkSurfaceContainer = Color(0xFF171717);
  static const darkSurfaceContainerHigh = Color(0xFF242424);
  static const darkOutline = Color(0xFF333333);
  static const darkOutlineVariant = Color(0xFF525252);

  // White Mode
  static const lightPrimary = Color(0xFF0A0A0A);
  static const lightOnPrimary = Color(0xFFFFFFFF);
  static const lightPrimaryContainer = Color(0xFFE5E5E5);
  static const lightOnPrimaryContainer = Color(0xFF0A0A0A);
  static const lightSecondary = Color(0xFF525252);
  static const lightOnSecondary = Color(0xFFFFFFFF);
  static const lightSecondaryContainer = Color(0xFFEBEBEB);
  static const lightOnSecondaryContainer = Color(0xFF0A0A0A);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightOnSurface = Color(0xFF0A0A0A);
  static const lightOnSurfaceVariant = Color(0xFF525252);
  static const lightSurfaceContainerLow = Color(0xFFFAFAFA);
  static const lightSurfaceContainer = Color(0xFFF5F5F5);
  static const lightSurfaceContainerHigh = Color(0xFFE5E5E5);
  static const lightOutline = Color(0xFFD4D4D4);

  // Leaderboard medal accents (only used on Top 3 podium badges)
  static const gold = Color(0xFFFFD700);
  static const silver = Color(0xFFC0C0C0);
  static const bronze = Color(0xFFCD7F32);
}

abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double section = 32;
  static const double pageMargin = 16;
}

abstract final class AppRadii {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double full = 9999;
}

abstract final class AppMotion {
  static const stateChange = Duration(milliseconds: 120);
  static const surfaceEnter = Duration(milliseconds: 260);
  static const surfaceExit = Duration(milliseconds: 160);
}
