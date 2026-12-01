import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A licence of something the app ships that is no Dart package (FR-07-05):
/// Flutter's licence page lists packages by itself, but not fonts, OCR models
/// or native libraries built from C++.
typedef BundledLicense = ({
  List<String> packages,
  String asset,
  String? fontFamily,
});

BundledLicense _font(String family, String name, String file) => (
  packages: [name],
  asset: 'assets/licenses/fonts/$file.txt',
  fontFamily: family,
);

final List<BundledLicense> bundledLicenses = [
  (
    packages: ['Tesseract OCR', 'Tesseract4Android', 'tessdata_fast'],
    asset: 'assets/licenses/tesseract.txt',
    fontFamily: null,
  ),
  (
    packages: ['zxing-cpp', 'stb_image'],
    asset: 'assets/licenses/zxing-cpp.txt',
    fontFamily: null,
  ),
  // Apache-2.0 asks for the licence text itself, not only a link (4a).
  (
    packages: [
      'Tesseract OCR',
      'Tesseract4Android',
      'tessdata_fast',
      'zxing-cpp',
    ],
    asset: 'assets/licenses/apache-2.0.txt',
    fontFamily: null,
  ),
  // Compiled into the scanner library by flutter_zxing's build hook.
  (packages: ['libzint'], asset: 'assets/licenses/zint.txt', fontFamily: null),
  (
    packages: ['libzueci'],
    asset: 'assets/licenses/zueci.txt',
    fontFamily: null,
  ),
  _font(
    'AtkinsonHyperlegible',
    'Atkinson Hyperlegible',
    'atkinson_hyperlegible',
  ),
  _font('Barlow', 'Barlow', 'barlow'),
  _font('Inter', 'Inter', 'inter'),
  _font('Jost', 'Jost', 'jost'),
  _font('Kanit', 'Kanit', 'kanit'),
  _font('Lato', 'Lato', 'lato'),
  _font('Lora', 'Lora', 'lora'),
  _font('Montserrat', 'Montserrat', 'montserrat'),
  _font('Nunito', 'Nunito', 'nunito'),
  _font('OpenDyslexic', 'OpenDyslexic', 'open_dyslexic'),
  _font('PlayfairDisplay', 'Playfair Display', 'playfair_display'),
  _font('Poppins', 'Poppins', 'poppins'),
  _font('Quicksand', 'Quicksand', 'quicksand'),
  _font('Raleway', 'Raleway', 'raleway'),
  _font('SofiaSans', 'Sofia Sans', 'sofia_sans'),
];

/// The texts of [bundledLicenses], read lazily from [bundle]: the licence
/// page asks only when it is opened.
Stream<LicenseEntry> bundledLicenseEntries(AssetBundle bundle) async* {
  for (final license in bundledLicenses) {
    yield LicenseEntryWithLineBreaks(
      license.packages,
      await bundle.loadString(license.asset),
    );
  }
}

void registerBundledLicenses() =>
    LicenseRegistry.addLicense(() => bundledLicenseEntries(rootBundle));
