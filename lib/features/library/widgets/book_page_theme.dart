import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:openreads/domain/models/app_preferences.dart';

ThemeData bookPageTheme(ThemeData base, BookPageStyle style) => switch (style) {
  BookPageStyle.glass => _glass(base),
  BookPageStyle.clear => _clear(base),
};

/// The page background tinted with the [cover] colour, as strong as text and
/// cards on it stay readable (4.5:1): a bright cover on a dark page gets
/// less of it.
Color glassTint(Color cover, ColorScheme scheme) {
  final card = _glassCard(scheme.brightness);
  for (var alpha = 0.55; alpha > 0; alpha -= 0.05) {
    final tint = Color.alphaBlend(
      cover.withValues(alpha: alpha),
      scheme.surface,
    );
    final readable = [
      tint,
      Color.alphaBlend(card, tint),
    ].every((ground) => _contrast(scheme.onSurfaceVariant, ground) >= 4.5);
    if (readable) return tint;
  }
  return scheme.surface;
}

Color _glassCard(Brightness brightness) =>
    Colors.white.withValues(alpha: brightness == Brightness.dark ? 0.08 : 0.55);

double _contrast(Color a, Color b) {
  final (la, lb) = (a.computeLuminance(), b.computeLuminance());
  return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}

ThemeData _glass(ThemeData base) {
  final scheme = base.colorScheme;
  final dark = base.brightness == Brightness.dark;
  return base.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: WidgetStateColor.fromMap({
        WidgetState.scrolledUnder: scheme.surface.withValues(alpha: 0.9),
        WidgetState.any: Colors.transparent,
      }),
      // A transparent bar would make Flutter guess light icons.
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: _glassCard(base.brightness),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: Colors.white.withValues(alpha: dark ? 0.2 : 0.8),
        ),
      ),
    ),
  );
}

/// Full contrast for readers who need it (BITV): every text colour, the
/// secondary ones too, reaches WCAG AAA on the page.
ThemeData _clear(ThemeData base) {
  var scheme = ColorScheme.fromSeed(
    seedColor: base.colorScheme.primary,
    brightness: base.brightness,
    contrastLevel: 1,
  );
  if (base.colorScheme.surface == Colors.black) {
    scheme = scheme.copyWith(surface: Colors.black);
  }
  return base.copyWith(
    colorScheme: scheme,
    textTheme: base.textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    ),
    iconTheme: base.iconTheme.copyWith(color: scheme.onSurface),
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: base.appBarTheme.copyWith(backgroundColor: scheme.surface),
    cardTheme: base.cardTheme.copyWith(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.onSurface, width: 2),
      ),
    ),
  );
}
