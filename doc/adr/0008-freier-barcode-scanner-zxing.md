# ADR-0008: Freier ISBN-Scanner mit zxing-cpp statt ML Kit

- **Status:** Angenommen
- **Datum:** 2026-12-01
- **Entscheider:** Projektinhaber

## Kontext
Der ISBN-Scanner nutzt `mobile_scanner`, unter Android mit ML Kit Barcode (Google, proprietär). Das steht in der F-Droid-Arbeitsliste von ADR-0006. Upstream Openreads ist im November 2026 auf `flutter_zxing` umgestiegen (`8210a371`, Spec 007 P4).

## Optionen
1. **A: `mobile_scanner` behalten.** Liest beschädigte und schräge Codes am besten, bleibt aber proprietär.
2. **B: `flutter_zxing` 4 (MIT) mit zxing-cpp 3.2 (Apache-2.0).** Ohne Google-Dienste und ohne Netzwerk, alles auf dem Gerät. Ein fertiges `BarcodeScanner`-Widget mit Controller, Scanfenster und Fehleransicht (z. B. Kamera verweigert). Laut Autor +2,7 MB pro Android-ABI.
3. **C: `mobile_scanner` mit eigenem ZXing-Backend.** Gibt es für Android nicht als gepflegte Variante.

## Entscheidung
Option B. Der Scanner liest nur EAN-13, in einem flachen Scanfenster (90 % Breite, 3:1, wie vom Paket für 1D-Codes empfohlen), und der `ScannerCubit` nimmt nur Codes mit 978/979 (ISBN) an. `DetectionMode.distinct` meldet einen Code einmal, solange er im Bild bleibt, wie zuvor `DetectionSpeed.noDuplicates`.

Aktualisierte Arbeitsliste aus ADR-0006:

| Teil | Wofür | Status |
|---|---|---|
| `google_mlkit_document_scanner` | Cover-Zuschnitt (ADR-0002) | proprietär, bleibt vorerst |
| ~~`mobile_scanner` mit ML Kit Barcode~~ | ISBN-Scanner | **ersetzt durch `flutter_zxing`** |
| Google Books API | Metadaten und Cover (nur Web-API) | bleibt, bis es eine Lösung gibt |

## Bewertung der Abhängigkeit
- **Warum der Stack nicht reicht:** Flutter liest keine Barcodes; ohne Bibliothek gibt es keinen Scanner.
- **Pflege:** `flutter_zxing` ist aktiv gepflegt (4.0.0, Nov. 2026); zxing-cpp ist das Standardprojekt für freie Barcode-Erkennung.
- **Lizenz:** MIT und Apache-2.0. Apache-2.0 und GPL-2.0-only: dieselbe offene Frage wie in ADR-0006, Teil der Lizenzprüfung vor F-Droid.
- **Build:** Ein Build-Hook kompiliert zxing-cpp mit dem NDK (Android) bzw. dem System-Compiler (Linux). Kein Gradle- oder CMake-Eingriff bei uns. Bringt das `camera`-Plugin (CameraX) mit.
- **Größe:** etwa +2,7 MB pro ABI; das bisherige ML-Kit-Barcode-Modell entfällt.
- **Qualität:** ML Kit liest stark beschädigte oder weit entfernte Codes besser. ISBN-Barcodes auf Buchrückseiten sind meist sauber gedruckt; auf dem Gerät noch nicht gemessen.

## Konsequenzen
- `mobile_scanner` entfällt.
- Das `camera`-Plugin deklariert Mikrofon-Zugriff; das Manifest entfernt ihn (`tools:node="remove"`), Kamera ist `required="false"`.

## Rückbau
`flutter_zxing` gegen `mobile_scanner` tauschen, nur der Kamerablock in `scanner_screen.dart` und die Manifest-Zeilen sind betroffen. Der `ScannerCubit` bekommt weiter Roh-Strings.
