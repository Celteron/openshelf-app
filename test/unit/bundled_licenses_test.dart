import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openreads/core/bundled_licenses.dart';

/// Fonts and native parts are no Dart packages, so Flutter's licence page
/// only lists them when the app registers them (FR-07-05).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every font family in pubspec.yaml has a licence', () {
    final families = RegExp(r'^\s+- family: (\w+)', multiLine: true)
        .allMatches(File('pubspec.yaml').readAsStringSync())
        .map((m) => m[1]!)
        .toSet();

    expect(families, isNotEmpty);
    expect(
      bundledLicenses.map((l) => l.fontFamily).whereType<String>().toSet(),
      families,
    );
  });

  test('every licence text is a bundled asset', () async {
    final entries = await bundledLicenseEntries(rootBundle).toList();

    expect(entries, hasLength(bundledLicenses.length));
    for (final entry in entries) {
      expect(entry.packages, isNotEmpty);
      expect(entry.paragraphs.map((p) => p.text).join(), isNotEmpty);
    }
    expect(
      entries.expand((e) => e.packages),
      containsAll([
        'Tesseract OCR',
        'zxing-cpp',
        'libzint',
        'libzueci',
        'Jost',
      ]),
    );
  });

  test('Apache-2.0 parts ship the full licence text (section 4a)', () async {
    final entries = await bundledLicenseEntries(rootBundle).toList();
    final apache = entries.where(
      (e) => e.paragraphs.any((p) => p.text.contains('TERMS AND CONDITIONS')),
    );

    expect(
      apache.expand((e) => e.packages),
      containsAll(['Tesseract OCR', 'Tesseract4Android', 'zxing-cpp']),
    );
  });

  test('registers with Flutter so the licence page shows them', () async {
    registerBundledLicenses();

    final packages = await LicenseRegistry.licenses
        .expand((e) => e.packages)
        .toList();
    expect(packages, contains('Tesseract4Android'));
  });
}
