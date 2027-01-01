import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openreads/core/dependency_injection.dart';
import 'package:openreads/data/cover/cover_cache_service.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/domain/models/app_preferences.dart';
import 'package:openreads/domain/models/book_metadata.dart';
import 'package:openreads/domain/models/enums.dart';
import 'package:openreads/domain/models/import.dart';
import 'package:openreads/domain/services/cover_sync_service.dart';
import 'package:openreads/domain/services/data_wipe_service.dart';
import 'package:openreads/domain/services/import_service.dart';
import 'package:openreads/domain/services/metadata_aggregator_service.dart';
import 'package:openreads/domain/services/metadata_lookup_queue.dart';
import 'package:openreads/features/library/add_book_screen.dart';
import 'package:openreads/features/library/book_detail_screen.dart';
import 'package:openreads/features/locations/location_tree_screen.dart';
import 'package:openreads/features/reading/reading_screen.dart';
import 'package:openreads/features/settings/settings_cubit.dart';
import 'package:openreads/features/trash/trash_cubit.dart';
import 'package:openreads/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_images.dart';

const _isbn = '9783161484100';
final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

class _Source implements MetadataSourceStrategy {
  final BookMetadata? Function(String isbn) answer;
  const _Source(this.id, this.answer);

  @override
  final MetadataSource id;

  @override
  Future<BookMetadata?> lookupByIsbn(String isbn13) async => answer(isbn13);
}

/// Whole-app flows on an in-memory database: what several screens have to
/// agree on, and what the back key does.
void main() {
  late AppDatabase db;
  late AppDependencies deps;
  late Directory dir;
  late SettingsCubit settings;
  late int novel, lent, compartment;
  late CoverCacheService covers;
  late Future<http.Response> Function(http.Request) network;
  late BookMetadata? Function(String isbn) metadata;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('app_flows_test');
    db = AppDatabase(NativeDatabase.memory());
    deps = AppDependencies(db);
    network = (_) async => http.Response('', 503);
    metadata = (_) => null;
    covers = CoverCacheService(
      baseDirectory: dir,
      client: MockClient((request) => network(request)),
    );
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> settle(WidgetTester tester, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> seed() async {
    final locations = deps.locationRepository;
    Future<int> shelfIn(String room) async {
      final id = await locations.createLocation(
        name: room,
        type: LocationType.room,
      );
      return locations.createLocation(
        name: 'Fach 1',
        type: LocationType.compartment,
        parentId: id,
      );
    }

    compartment = await shelfIn('Wohnzimmer');
    await shelfIn('Schlafzimmer');
    final series = await deps.seriesRepository.findOrCreate('Nebelküste');
    novel = await deps.bookRepository.insertBook(
      BooksCompanion.insert(
        title: 'Der Leuchtturm',
        authors: const ['Mara Lindqvist'],
        editedFields: const [],
        isbn13: const Value(_isbn),
        pageCount: const Value(300),
        currentPage: const Value(120),
        status: const Value(BookStatus.reading),
        locationId: Value(compartment),
        seriesId: Value(series.id),
        seriesVolume: const Value(2),
        createdAt: Value(DateTime(2024, 3, 1)),
      ),
    );
    lent = await deps.bookRepository.insertBook(
      BooksCompanion.insert(
        title: 'Winterlicht',
        authors: const ['Mara Lindqvist'],
        editedFields: const [],
        isbn13: const Value('9783161484117'),
        status: const Value(BookStatus.read),
        finishedAt: Value(DateTime(2024, 11, 2)),
      ),
    );
    await deps.lendingRepository.lend(lent, borrowerName: 'Alex');
    await deps.goalRepository.setGoal(DateTime.now().year, 24);
  }

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(412, 3000),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.runAsync(seed);
    settings = SettingsCubit(deps.settingsRepository);
    await tester.runAsync(settings.load);
    final aggregator = MetadataAggregatorService([
      for (final id in [MetadataSource.dnb, MetadataSource.googleBooks])
        _Source(id, (isbn) => metadata(isbn)),
    ]);
    await tester.pumpWidget(
      OpenShelfApp(
        deps: deps,
        aggregator: aggregator,
        importers: const [],
        importService: ImportService(deps.bookRepository, coverCache: covers),
        lookupQueue: MetadataLookupQueue(aggregator),
        settingsCubit: settings,
        coverCache: covers,
        coverSync: CoverSyncService(deps.bookRepository, covers),
        dataWipe: DataWipeService(
          books: deps.bookRepository,
          reset: deps.dataResetRepository,
          settings: deps.settingsRepository,
          covers: covers,
        ),
      ),
    );
    await settle(tester);
  }

  /// Lets drift's streams end, then closes the database in the real zone: its
  /// futures never complete under the fake clock of a tearDown.
  Future<void> stop(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 4);
    await tester.runAsync(db.close);
  }

  NavigatorState navigator(WidgetTester tester) =>
      tester.state(find.byType(Navigator).first);

  Future<void> push(WidgetTester tester, Widget screen) async {
    navigator(tester).push(MaterialPageRoute<void>(builder: (_) => screen));
    await settle(tester);
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      ),
    );
    await settle(tester);
  }

  int tabIndex(WidgetTester tester) =>
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

  Future<Book> load(WidgetTester tester, int id) async =>
      (await tester.runAsync(() => deps.bookRepository.getBook(id)))!;

  group('library', () {
    Future<void> select(WidgetTester tester, int id) async {
      await openTab(tester, 'Bibliothek');
      await tester.longPress(find.byKey(ValueKey('book-tile:$id')));
      await settle(tester, 3);
    }

    testWidgets(
      'the location sheet names the full path and only "no '
      'location" clears it',
      variant: _linux,
      (tester) async {
        await start(tester);
        await select(tester, novel);
        await tester.tap(find.byKey(const ValueKey('bulk-location')));
        await settle(tester);

        final sheet = find.byType(BottomSheet);
        Finder inSheet(String text) =>
            find.descendant(of: sheet, matching: find.text(text));
        expect(inSheet('Abbrechen'), findsNothing);
        expect(inSheet('Wohnzimmer › Fach 1'), findsOneWidget);
        expect(inSheet('Schlafzimmer › Fach 1'), findsOneWidget);

        await tester.tapAt(const Offset(200, 20));
        await settle(tester);
        expect((await load(tester, novel)).locationId, compartment);

        await tester.tap(find.byKey(const ValueKey('bulk-location')));
        await settle(tester);
        await tester.tap(inSheet('Kein Standort'));
        await settle(tester);
        expect((await load(tester, novel)).locationId, isNull);
        await stop(tester);
      },
    );

    testWidgets(
      'back ends the selection, then goes home, then leaves',
      variant: _linux,
      (tester) async {
        final calls = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            calls.add(call.method);
            return null;
          },
        );
        await start(tester);
        await select(tester, novel);

        await tester.binding.handlePopRoute();
        await settle(tester, 3);
        expect(find.byKey(const ValueKey('bulk-delete')), findsNothing);
        expect(tabIndex(tester), 1);

        await tester.binding.handlePopRoute();
        await settle(tester, 3);
        expect(tabIndex(tester), 0);
        expect(calls, isNot(contains('SystemNavigator.pop')));

        await tester.binding.handlePopRoute();
        expect(calls, contains('SystemNavigator.pop'));
        await stop(tester);
      },
    );

    testWidgets(
      'a search without a match says so and can be reset',
      variant: _linux,
      (tester) async {
        await start(tester);
        await openTab(tester, 'Bibliothek');
        await tester.enterText(find.byType(TextField).first, 'xyz');
        await settle(tester);
        expect(find.text('Noch keine Bücher'), findsNothing);
        expect(find.text('Keine Treffer'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('reset-filters')));
        await settle(tester);
        expect(find.byKey(ValueKey('book-tile:$novel')), findsOneWidget);
        expect(find.text('xyz'), findsNothing);
        await stop(tester);
      },
    );

    testWidgets(
      'the view toggle returns to the chosen kind of list',
      variant: _linux,
      (tester) async {
        await start(tester);
        await tester.runAsync(
          () => settings.setDisplayType(LibraryDisplayType.compactList),
        );
        await openTab(tester, 'Bibliothek');
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.byKey(const ValueKey('view-toggle')));
          await settle(tester, 4);
        }
        expect(settings.state.displayType, LibraryDisplayType.compactList);
        await stop(tester);
      },
    );
  });

  testWidgets(
    'the goal on the home tab stays the one of this year',
    variant: _linux,
    (tester) async {
      await start(tester);
      await openTab(tester, 'Statistik');
      await tester.tap(find.byKey(const ValueKey('stats-year')));
      await settle(tester);
      await tester.tap(find.text('2024').last);
      await settle(tester);
      await openTab(tester, 'Start');

      expect(find.text('Leseziel ${DateTime.now().year}'), findsOneWidget);
      expect(find.text('Leseziel 2024'), findsNothing);
      await stop(tester);
    },
  );

  group('book page', () {
    testWidgets(
      'keeps its own lending after another book was opened',
      variant: _linux,
      (tester) async {
        await start(tester);
        await push(tester, BookDetailScreen(bookId: novel));
        await push(tester, BookDetailScreen(bookId: lent));
        expect(find.textContaining('Alex'), findsOneWidget);
        navigator(tester).pop();
        await settle(tester);
        expect(find.textContaining('Alex'), findsNothing);
        await stop(tester);
      },
    );

    testWidgets(
      'shows location, series and dates with their year',
      variant: _linux,
      (tester) async {
        await start(tester);
        await push(tester, BookDetailScreen(bookId: novel));
        expect(find.text('Wohnzimmer › Fach 1'), findsOneWidget);
        expect(find.text('Nebelküste, Band 2'), findsOneWidget);
        expect(find.textContaining('März 2024'), findsOneWidget);
        await stop(tester);
      },
    );

    testWidgets(
      'a book marked read shows when, and no page 0',
      variant: _linux,
      (tester) async {
        await start(tester);
        await push(tester, BookDetailScreen(bookId: lent));
        expect(find.textContaining('Nov. 2024'), findsOneWidget);
        expect(find.text('Seite 0'), findsNothing);
        await stop(tester);
      },
    );
  });

  group('reading', () {
    testWidgets(
      'the page slider follows the finger and saves on release',
      variant: _linux,
      (tester) async {
        await start(tester);
        await push(tester, ReadingScreen(bookId: novel));
        final slider = find.byType(Slider);
        final gesture = await tester.startGesture(tester.getCenter(slider));
        await gesture.moveBy(const Offset(30, 0));
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump();
        final shown = tester.widget<Slider>(slider).value.round();
        expect(shown, greaterThan(150));
        expect(find.text('Seite $shown von 300'), findsOneWidget);
        await gesture.up();
        await settle(tester);
        expect((await load(tester, novel)).currentPage, shown);
        await stop(tester);
      },
    );

    testWidgets(
      'stopping the timer asks for the page reached',
      variant: _linux,
      (tester) async {
        await start(tester);
        await push(tester, ReadingScreen(bookId: novel));
        await tester.tap(find.text('Lesen starten'));
        await settle(tester);
        await tester.tap(find.text('Lesen beenden'));
        await settle(tester, 4);
        await tester.enterText(
          find.byKey(const ValueKey('reached-page')),
          '150',
        );
        await tester.tap(find.byKey(const ValueKey('reached-page-save')));
        await settle(tester);
        expect((await load(tester, novel)).currentPage, 150);
        expect(find.text('Lesen starten'), findsOneWidget);
        await stop(tester);
      },
    );
  });

  group('locations', () {
    testWidgets('are labelled in German and can be renamed', variant: _linux, (
      tester,
    ) async {
      await start(tester);
      await push(tester, const LocationTreeScreen());
      expect(find.text('room'), findsNothing);
      expect(find.text('Raum'), findsNWidgets(2));

      await tester.tap(
        find.byKey(ValueKey('location-menu:${compartment - 1}')),
      );
      await settle(tester, 4);
      await tester.tap(find.text('Umbenennen'));
      await settle(tester, 4);
      await tester.enterText(find.byType(TextField), 'Bibliothek oben');
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(find.text('Bibliothek oben'), findsOneWidget);
      await stop(tester);
    });
  });

  group('form', () {
    testWidgets(
      'a duplicate ISBN is explained in plain words',
      variant: _linux,
      (tester) async {
        await start(tester);
        await push(tester, const AddBookScreen());
        await tester.enterText(find.widgetWithText(TextField, 'Titel'), 'Neu');
        await tester.enterText(find.widgetWithText(TextField, 'ISBN'), _isbn);
        await tester.tap(find.text('Speichern'));
        await settle(tester);
        expect(find.textContaining('gibt es schon'), findsOneWidget);
        expect(find.textContaining('SqliteException'), findsNothing);
        await stop(tester);
      },
    );

    testWidgets('back asks before typed text is lost', variant: _linux, (
      tester,
    ) async {
      await start(tester);
      await push(tester, const AddBookScreen());
      await tester.enterText(find.widgetWithText(TextField, 'Titel'), 'Neu');
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text('Änderungen verwerfen?'), findsOneWidget);
      await tester.tap(find.text('Weiter bearbeiten'));
      await settle(tester);
      expect(find.text('Neu'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await settle(tester);
      await tester.tap(find.text('Verwerfen'));
      await settle(tester);
      expect(find.byType(AddBookScreen), findsNothing);
      await stop(tester);
    });

    testWidgets('back leaves an untouched form at once', variant: _linux, (
      tester,
    ) async {
      await start(tester);
      await push(tester, const AddBookScreen());
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byType(AddBookScreen), findsNothing);
      await stop(tester);
    });
  });

  testWidgets(
    'large text overflows nowhere on a small phone',
    variant: _linux,
    (tester) async {
      await start(tester, size: const Size(360, 740), textScale: 1.6);
      await openTab(tester, 'Bibliothek');
      await tester.longPress(find.byKey(ValueKey('book-tile:$novel')));
      await settle(tester, 3);
      await push(tester, BookDetailScreen(bookId: novel));
      await push(tester, ReadingScreen(bookId: novel));
      expect(tester.takeException(), isNull);
      await stop(tester);
    },
  );

  group('editing keeps what is stored', () {
    Finder field(String label) => find.widgetWithText(TextField, label);
    String textOf(WidgetTester tester, String label) =>
        tester.widget<TextField>(field(label)).controller!.text;
    http.Response image(int seed) => http.Response.bytes(
      testPng(seed: seed),
      200,
      headers: {'content-type': 'image/png'},
    );

    Future<void> edit(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Buch bearbeiten').first);
      await settle(tester);
    }

    Future<void> lookup(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Metadaten suchen'));
      await settle(tester);
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.text('Speichern'));
      await settle(tester, 20);
    }

    testWidgets('a cover loaded behind the open book page', variant: _linux, (
      tester,
    ) async {
      final gate = Completer<void>();
      network = (_) async {
        await gate.future;
        return image(1);
      };
      await start(tester);
      // Its own ISBN: failed downloads are remembered for the whole session.
      final id = (await tester.runAsync(
        () => deps.bookRepository.insertBook(
          BooksCompanion.insert(
            title: 'Ohne Cover',
            authors: const [],
            editedFields: const [],
            isbn13: const Value('9780306406157'),
          ),
        ),
      ))!;
      await push(tester, BookDetailScreen(bookId: id));
      gate.complete();
      String? path;
      for (var i = 0; i < 50 && path == null; i++) {
        await settle(tester);
        path = (await load(tester, id)).coverLocalPath;
      }
      expect(path, isNotNull);

      await edit(tester);
      await tester.enterText(field('Verlag'), 'Neu');
      await save(tester);

      final saved = await load(tester, id);
      expect(saved.publisher, 'Neu');
      expect(saved.coverLocalPath, path);
      expect(saved.coverNotFound, isFalse);
      await stop(tester);
    });

    testWidgets('an odd ISBN from an import', variant: _linux, (tester) async {
      await start(tester);
      final id = (await tester.runAsync(
        () => deps.bookRepository.insertBook(
          BooksCompanion.insert(
            title: 'Alt',
            authors: const [],
            editedFields: const [],
            isbn13: const Value('9783161484109'),
            isbn10: const Value('12345'),
          ),
        ),
      ))!;
      await push(tester, BookDetailScreen(bookId: id));
      await edit(tester);
      await tester.enterText(field('Verlag'), 'Neu');
      await save(tester);

      final saved = await load(tester, id);
      expect(
        (saved.publisher, saved.isbn13, saved.isbn10),
        ('Neu', '9783161484109', '12345'),
      );
      await stop(tester);
    });

    testWidgets('a second lookup replaces the first', variant: _linux, (
      tester,
    ) async {
      metadata = (isbn) => isbn == _isbn
          ? const BookMetadata(
              title: 'Falsch',
              subtitle: 'Falscher Untertitel',
              authors: ['A'],
            )
          : const BookMetadata(title: 'Richtig', authors: ['B']);
      await start(tester);
      await push(tester, BookDetailScreen(bookId: novel));
      await edit(tester);
      await lookup(tester);
      expect(textOf(tester, 'Titel'), 'Falsch');
      await tester.enterText(field('ISBN'), '9780306406157');
      await lookup(tester);
      expect(textOf(tester, 'Titel'), 'Richtig');
      expect(textOf(tester, 'Untertitel'), isEmpty);
      await save(tester);

      final saved = await load(tester, novel);
      expect(saved.authors, ['B']);
      expect(saved.editedFields, ['isbn13']);
      await stop(tester);
    });

    testWidgets(
      'own description and own photo survive a lookup',
      variant: _linux,
      (tester) async {
        network = (_) async => image(2);
        metadata = (_) => const BookMetadata(
          title: 'Gefunden',
          description: 'Fremd',
          coverUrl: 'https://new.example/c.jpg',
        );
        await start(tester);
        final own = (await tester.runAsync(() async {
          final path = await covers.saveCover('detail-1', testPng(seed: 7));
          await deps.bookRepository.setChosenCover(novel, path: path);
          return path;
        }))!;
        await push(tester, BookDetailScreen(bookId: novel));
        await edit(tester);
        await tester.enterText(field('Beschreibung'), 'Meine');
        await lookup(tester);
        await save(tester);

        final saved = await load(tester, novel);
        expect(
          (saved.title, saved.description, saved.coverLocalPath),
          ('Gefunden', 'Meine', own),
        );
        await stop(tester);
      },
    );

    testWidgets(
      'the old cover stays when the new one cannot be loaded',
      variant: _linux,
      (tester) async {
        final gate = Completer<void>();
        network = (_) async {
          await gate.future;
          return http.Response('', 503);
        };
        metadata = (_) => const BookMetadata(
          title: 'Gefunden',
          coverUrl: 'https://new.example/c.jpg',
        );
        await start(tester);
        final old = (await tester.runAsync(() async {
          final path = await covers.saveCover(_isbn, testPng(seed: 1));
          await deps.bookRepository.setCoverLocalPath(novel, path);
          return path;
        }))!;
        await push(tester, BookDetailScreen(bookId: novel));
        await edit(tester);
        await lookup(tester);
        await tester.tap(find.text('Speichern'), warnIfMissed: false);
        await settle(tester);
        expect(
          find.byType(AddBookScreen),
          findsOneWidget,
          reason: 'saving waits for the cover',
        );
        gate.complete();
        await settle(tester, 30);
        await save(tester);

        final saved = await load(tester, novel);
        expect(
          (saved.title, saved.coverUrl, saved.coverLocalPath),
          ('Gefunden', null, old),
        );
        await stop(tester);
      },
    );

    testWidgets('a new book keeps what was typed before the lookup', (
      tester,
    ) async {
      metadata = (_) => const BookMetadata(title: 'Gefunden', authors: ['A']);
      await start(tester);
      await push(tester, const AddBookScreen());
      await tester.enterText(field('Titel'), 'Mein Titel');
      await tester.enterText(field('ISBN'), '9780306406157');
      await lookup(tester);
      expect(textOf(tester, 'Titel'), 'Mein Titel');
      expect(textOf(tester, 'Autoren (durch Komma getrennt)'), 'A');
      await stop(tester);
    }, variant: _linux);

    testWidgets('a bulk change next to the open page', variant: _linux, (
      tester,
    ) async {
      await start(tester, size: const Size(1280, 2000));
      await openTab(tester, 'Bibliothek');
      await tester.tap(find.byKey(ValueKey('book-tile:$novel')));
      await settle(tester);
      expect(find.text('Wohnzimmer › Fach 1'), findsOneWidget);
      await tester.runAsync(
        () => deps.bookRepository.bulkAssignLocation([novel], null),
      );
      await settle(tester);
      expect(find.text('Wohnzimmer › Fach 1'), findsNothing);
      await edit(tester);
      await tester.enterText(field('Verlag'), 'Neu');
      await save(tester);

      expect((await load(tester, novel)).locationId, isNull);
      await stop(tester);
    });
  });

  testWidgets('a double tap on save adds one book', variant: _linux, (
    tester,
  ) async {
    await start(tester);
    await push(tester, const AddBookScreen());
    await tester.enterText(find.widgetWithText(TextField, 'Titel'), 'Doppelt');
    final hold = Completer<void>();
    final busy = db.transaction(() => hold.future);
    await settle(tester, 2);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Speichern'), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    hold.complete();
    await settle(tester, 20);
    await busy;
    final books = (await tester.runAsync(deps.bookRepository.getAllBooks))!;
    expect(books.where((b) => b.title == 'Doppelt'), hasLength(1));
    expect(find.byType(NavigationBar), findsOneWidget);
    await stop(tester);
  });

  test('emptying the trash keeps a cover another book uses', () async {
    final service = ImportService(deps.bookRepository, coverCache: covers);
    Stream<ImportRow> rows() => Stream.value(
      ImportRow(
        rowNumber: 1,
        book: BookImport(
          title: 'Alt',
          authors: const ['X'],
          coverBytes: testPng(seed: 5),
        ),
      ),
    );
    Future<Book> imported() async {
      await service.import(rows());
      final books = await deps.bookRepository.getAllBooks();
      return books.firstWhere((b) => b.title == 'Alt');
    }

    final first = await imported();
    await deps.bookRepository.updateBook(
      first.id,
      const BooksCompanion(title: Value('Umbenannt')),
    );
    final twin = await imported();
    expect(twin.coverLocalPath, first.coverLocalPath);

    await deps.bookRepository.deleteBook(twin.id);
    final trash = TrashCubit(deps.bookRepository, coverCache: covers)..load();
    await trash.stream.firstWhere((s) => s is TrashLoaded);
    await trash.emptyTrash();
    expect(File(first.coverLocalPath!).existsSync(), isTrue);
    await trash.close();
    await db.close();
  });
}
