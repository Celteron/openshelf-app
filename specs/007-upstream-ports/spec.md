# Spec 007: Ports from upstream Openreads (search, title sort, backup publisher, free barcode scanner, licences, book screen, build)

Status: **approved in chat on 2026-12-01** (all five recommended items and all optional items of the upstream review). Decisions of the product owner are in section 5.

## 1. Goal
Openreads (upstream) shipped a large update in November 2026 (reviewed up to `3e46857a`). OpenShelf is a rewrite, so nothing is cherry-picked; the ideas that serve a German physical library are rebuilt on our architecture, test first.

## 2. Requirements

### P1 Search (upstream `93a549c0`)
- **FR-07-01** The library search ignores case, accents/umlauts (`ü` = `u`, `ß` = `ss`) and punctuation. Every word of the query must appear in title, subtitle, authors or publisher, in any order ("ringe herr" finds "Der Herr der Ringe"). An ISBN matches with or without hyphens. The shelf wall's "find it" uses the same rules.

### P2 Title sort (upstream `cbd1f2c4`)
- **FR-07-02** Sorting by title ignores a leading article (German der/die/das/ein/eine, English the/a/an): "Der Herr der Ringe" sorts under H. This applies to the library and the shelf wall. The displayed title is unchanged.

### P3 Openreads backup (upstream `c214fc92` ff.)
- **FR-07-03** Importing an Openreads JSON backup keeps the book's `publisher` (field added by Openreads in backup v3). Old backups without the field still import.

### P4 Free barcode scanner (upstream `8210a371`, ADR-0008)
- **FR-07-04** The ISBN scanner reads EAN-13 with zxing-cpp (`flutter_zxing`) instead of ML Kit. Only ISBN prefixes 978/979 are taken. The same code is reported once while it stays in view (as before). A camera error (denied permission, no camera) says so instead of a black screen. The app does not request microphone access and stays installable on devices without a camera.

### P5 Licences (upstream `fa0a2c2c`)
- **FR-07-05** Settings → app info has "Open-source licences": Flutter's licence page with all Dart packages, plus the bundled native/asset parts that Dart does not list (Tesseract4Android, tessdata, Jost font).

### P6 Book screen
- **FR-07-06** (upstream `ad7016a3`) A long description is folded to a few lines with "Show more"/"Show less"; a short one shows in full.
- **FR-07-07** (upstream `e12ed7be`) Tapping the publisher on the book screen lists the books of the same publisher (like author and tag already do). Matching ignores case and umlauts.

### P7 Build
- **FR-07-08** (upstream `21f4b4f7`) A debug build installs next to the release app (`de.openshelf.app.debug`, label "OpenShelf Debug"), so testing never touches the real library. Release builds are unchanged (same id, same signing).
- **FR-07-09** (upstream `d1aae81c`, `d2352996`) Toolchain on upstream's level: Flutter 3.47.9, AGP 9.1.1, Kotlin 2.4.21.

## 3. Non-goals
DuckDuckGo cover search (unofficial scraping endpoint, rate limited, no metadata; our sources stay DNB → Google Books → Open Library). Blurhash placeholders (covers are local files). Upstream CI, iOS, Weblate languages, StoryGraph/BookWyrm/CSV fixes (our importers already handle them), swiping between lists.

## 4. Constitution check
- I.1/I.2: no new network use. Search, sort and scanner are local.
- I.3: export unchanged; the backup import loses less data.
- II.3: no schema change.
- III: metadata hierarchy untouched.
- IV.2: search matcher, title sort key and backup parsing have unit tests.
- V: "Show more" and the publisher row are 48 dp targets with screen-reader labels; dark/light via theme.
- VII: `flutter_zxing` (MIT) and zxing-cpp (Apache-2.0) are free software; ADR-0008 updates the F-Droid table of ADR-0006.

## 5. Decisions
- Title sort ignores articles always (library convention, like the non-filing characters the DNB marks in MARC), no setting.
- Search filters in Dart instead of SQL `LIKE` (SQLite folds case only for ASCII); ~800 books are filtered in well under a frame. No extra search column (compact data).
- ML Kit barcode goes; the ML Kit document scanner (ADR-0002) stays for now.
