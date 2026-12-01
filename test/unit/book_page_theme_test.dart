import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openreads/core/themes/app_theme.dart';
import 'package:openreads/domain/models/app_preferences.dart';
import 'package:openreads/features/library/widgets/book_page_theme.dart';

double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    final base = buildAppTheme(brightness: brightness);

    group('${brightness.name} (FR-09-02)', () {
      test('clear goes far beyond AAA, secondary text included', () {
        // The normal theme already reaches AAA (7:1); clear must do more.
        final scheme = bookPageTheme(base, BookPageStyle.clear).colorScheme;

        expect(contrast(scheme.onSurface, scheme.surface), greaterThan(12));
        expect(
          contrast(scheme.onSurfaceVariant, scheme.surface),
          greaterThan(12),
        );
        expect(contrast(scheme.primary, scheme.surface), greaterThan(12));
      });

      test('clear cards are opaque with a strong outline', () {
        final theme = bookPageTheme(base, BookPageStyle.clear);
        final shape = theme.cardTheme.shape! as RoundedRectangleBorder;

        expect(theme.cardTheme.color!.a, 1);
        expect(shape.side.width, 2);
        expect(
          contrast(shape.side.color, theme.colorScheme.surface),
          greaterThan(12),
        );
      });

      test('clear text and icons use the full-contrast colours', () {
        final theme = bookPageTheme(base, BookPageStyle.clear);

        expect(theme.textTheme.bodyMedium!.color, theme.colorScheme.onSurface);
        expect(theme.iconTheme.color, theme.colorScheme.onSurface);
      });

      test('glass keeps the status bar icons readable', () {
        final overlay = bookPageTheme(
          base,
          BookPageStyle.glass,
        ).appBarTheme.systemOverlayStyle;

        expect(
          overlay,
          brightness == Brightness.dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
        );
      });

      for (final cover in const [
        Color(0xFFFFE600),
        Color(0xFFFFFFFF),
        Color(0xFF000000),
        Color(0xFF1E3A8A),
      ]) {
        test('glass tint keeps text readable on cover $cover', () {
          final theme = bookPageTheme(base, BookPageStyle.glass);
          final scheme = theme.colorScheme;
          final tint = glassTint(cover, scheme);
          final card = Color.alphaBlend(theme.cardTheme.color!, tint);

          for (final ground in [tint, card]) {
            expect(
              contrast(scheme.onSurfaceVariant, ground),
              greaterThanOrEqualTo(4.5),
            );
          }
        });
      }

      test('glass tint still shows the cover colour', () {
        final scheme = base.colorScheme;

        expect(
          glassTint(const Color(0xFF9A3412), scheme),
          isNot(scheme.surface),
        );
      });

      test('glass cards are translucent', () {
        final card = bookPageTheme(base, BookPageStyle.glass).cardTheme;

        expect(card.color!.a, lessThan(1));
      });
    });
  }

  test('clear keeps an AMOLED theme black', () {
    final amoled = buildAppTheme(brightness: Brightness.dark, amoled: true);

    expect(
      bookPageTheme(amoled, BookPageStyle.clear).colorScheme.surface,
      Colors.black,
    );
  });
}
