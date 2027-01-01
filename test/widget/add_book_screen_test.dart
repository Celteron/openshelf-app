import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openreads/data/cover/cover_cache_service.dart';
import 'package:openreads/data/cover/cover_picker.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/data/metadata/open_library_search_client.dart';
import 'package:openreads/domain/models/book_draft.dart';
import 'package:openreads/domain/models/book_metadata.dart';
import 'package:openreads/domain/models/enums.dart';
import 'package:openreads/domain/repositories/book_repository.dart';
import 'package:openreads/domain/repositories/location_repository.dart';
import 'package:openreads/domain/repositories/reading_repository.dart';
import 'package:openreads/domain/repositories/tag_repository.dart';
import 'package:openreads/domain/services/metadata_aggregator_service.dart';
import 'package:openreads/features/common/widgets/book_cover.dart';
import 'package:openreads/features/library/add_book_screen.dart';
import 'package:openreads/features/library/cover_search_screen.dart';
import 'package:openreads/features/library/library_cubit.dart';
import 'package:openreads/features/metadata/metadata_cubit.dart';
import 'package:openreads/features/settings/settings_cubit.dart';
import 'package:openreads/l10n/app_localizations.dart';

import '../helpers/fake_settings_repository.dart';
import '../helpers/pump_until.dart';
import '../helpers/test_images.dart';

class _Books implements BookRepository {
  final added = <BookDraft>[];
  final updated = <(int, BookDraft)>[];
  final coverNotFound = <int>[];

  /// Makes saving fail, like a database that is out of date.
  Object? failWith;

  @override
  Future<int> addBook(BookDraft draft) async {
    if (failWith != null) throw failWith!;
    added.add(draft);
    return 77;
  }

  @override
  Future<void> updateBookDraft(int id, BookDraft draft) async =>
      updated.add((id, draft));

  @override
  Future<void> setCoverNotFound(int id) async => coverNotFound.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Locations implements LocationRepository {
  @override
  Future<List<Location>> getLocations() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Tags implements TagRepository {
  final assigned = <(int, Set<int>)>[];

  @override
  Future<void> setBookTags(int bookId, Set<int> tagIds) async =>
      assigned.add((bookId, tagIds));

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Reading implements ReadingRepository {
  List<ReadingSession> sessions = const [];
  final dates = <(int, DateTime?, DateTime?)>[];

  @override
  Stream<List<ReadingSession>> watchSessions(int bookId) =>
      Stream.value(sessions);

  @override
  Future<void> setReadingDates(
    int bookId, {
    DateTime? start,
    DateTime? end,
  }) async => dates.add((bookId, start, end));

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Picker implements CoverPicker {
  Uint8List? next;
  Object? error;
  final requested = <CoverPickSource>[];

  @override
  Future<Uint8List?> pick(CoverPickSource source) async {
    requested.add(source);
    if (error != null) throw error!;
    return next;
  }
}

Book existing({
  String? coverUrl,
  String? coverLocalPath,
  String? genre,
  int? priceCents,
  DateTime? receivedAt,
  ReceivedAs? receivedAs,
  int? readingSeconds,
}) => Book(
  id: 5,
  title: 'Bestehend',
  authors: const ['Autorin'],
  status: BookStatus.read,
  rating: 3,
  seriesId: 9,
  olid: 'OL1M',
  genre: genre,
  priceCents: priceCents,
  receivedAt: receivedAt,
  receivedAs: receivedAs,
  readingSeconds: readingSeconds,
  coverUrl: coverUrl,
  coverLocalPath: coverLocalPath,
  editedFields: const [],
  currentPage: 0,
  isFavorite: false,
  coverNotFound: false,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  late Directory dir;
  late _Books books;
  late _Tags tags;
  late _Reading reading;
  late _Picker picker;
  late FakeSettingsRepository settings;
  late CoverCacheService cache;
  late http.Client olHttp;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('add_book_test');
    books = _Books();
    tags = _Tags();
    reading = _Reading();
    picker = _Picker();
    settings = FakeSettingsRepository();
    cache = CoverCacheService(
      baseDirectory: dir,
      client: MockClient((_) async => http.Response('x', 404)),
    );
    olHttp = MockClient((_) async => http.Response('{}', 404));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pump(
    WidgetTester tester, {
    Book? book,
    bool withPicker = true,
    MetadataAggregatorService aggregator = const MetadataAggregatorService([]),
    bool searchOnline = false,
    BookStatus? listStatus,
  }) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // The app loads the settings before it starts.
    final settingsCubit = SettingsCubit(settings);
    await settingsCubit.load();
    addTearDown(settingsCubit.close);

    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<LocationRepository>.value(value: _Locations()),
          RepositoryProvider<TagRepository>.value(value: tags),
          RepositoryProvider<ReadingRepository>.value(value: reading),
          RepositoryProvider<CoverCacheService>.value(value: cache),
          RepositoryProvider<OpenLibrarySearchClient>.value(
            value: OpenLibrarySearchClient(client: olHttp),
          ),
          if (withPicker) RepositoryProvider<CoverPicker>.value(value: picker),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider(create: (_) => LibraryCubit(books)),
            BlocProvider(create: (_) => MetadataCubit(aggregator)),
            BlocProvider.value(value: settingsCubit),
          ],
          child: MaterialApp(
            locale: const Locale('de'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            // "Search online" is pushed from the library's add sheet.
            home: searchOnline
                ? Builder(
                    builder: (context) => TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              const AddBookScreen(searchOnline: true),
                        ),
                      ),
                      child: const Text('launch'),
                    ),
                  )
                : AddBookScreen(book: book, listStatus: listStatus),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> enterTitle(WidgetTester tester, String title) async {
    await tester.enterText(find.widgetWithText(TextField, 'Titel'), title);
  }

  group('defaults for new books', () {
    testWidgets('start from the format and status chosen in the settings', (
      tester,
    ) async {
      settings
        ..values['defaultFormat'] = 'hardcover'
        ..values['defaultStatus'] = 'wishlist';
      await pump(tester);

      expect(
        tester
            .widget<DropdownButton<BookFormat?>>(
              find.byType(DropdownButton<BookFormat?>),
            )
            .value,
        BookFormat.hardcover,
      );
      expect(
        tester
            .widget<DropdownButton<BookStatus>>(
              find.byType(DropdownButton<BookStatus>),
            )
            .value,
        BookStatus.wishlist,
      );
    });

    testWidgets('the status of the open list wins over the setting', (
      tester,
    ) async {
      settings.values['defaultStatus'] = 'unread';
      await pump(tester, listStatus: BookStatus.wishlist);

      expect(
        tester
            .widget<DropdownButton<BookStatus>>(
              find.byType(DropdownButton<BookStatus>),
            )
            .value,
        BookStatus.wishlist,
      );
    });

    testWidgets('the default tags are assigned to the saved book', (
      tester,
    ) async {
      settings.values['defaultTags'] = '2,5';
      await pump(tester);
      await enterTitle(tester, 'Mit Tags');

      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(books.added.single.title, 'Mit Tags');
      expect(tags.assigned.single.$1, 77);
      expect(tags.assigned.single.$2, {2, 5});
    });

    testWidgets('no tag assignment without default tags', (tester) async {
      await pump(tester);
      await enterTitle(tester, 'Ohne Tags');
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(books.added, hasLength(1));
      expect(tags.assigned, isEmpty);
    });

    testWidgets('editing a book does not apply the defaults', (tester) async {
      settings.values['defaultStatus'] = 'wishlist';
      await pump(tester, book: existing());

      expect(
        tester
            .widget<DropdownButton<BookStatus>>(
              find.byType(DropdownButton<BookStatus>),
            )
            .value,
        BookStatus.read,
      );
    });
  });

  group('cover', () {
    testWidgets('picking from the gallery shows and saves the cover', (
      tester,
    ) async {
      picker.next = testPng(seed: 5);
      await pump(tester);
      expect(find.byKey(const ValueKey('cover-placeholder')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('cover-gallery')));
      await pumpUntil(
        tester,
        () => find.byKey(const ValueKey('cover-remove')).evaluate().isNotEmpty,
      );
      expect(picker.requested, [CoverPickSource.gallery]);
      expect(find.byKey(const ValueKey('cover-placeholder')), findsNothing);
      expect(find.byKey(const ValueKey('cover-remove')), findsOneWidget);

      await enterTitle(tester, 'Mit Cover');
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      final path = books.added.single.coverLocalPath!;
      expect(path.startsWith('${dir.path}/covers/manual-'), isTrue);
      expect(File(path).readAsBytesSync(), testPng(seed: 5));
    });

    testWidgets('the camera button asks for the camera', (tester) async {
      picker.next = testPng();
      await pump(tester);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('cover-camera')));
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await tester.pump();
      });

      expect(picker.requested, [CoverPickSource.camera]);
    });

    testWidgets('a denied camera says so and keeps the form', (tester) async {
      picker.error = PlatformException(code: 'camera_access_denied');
      await pump(tester);

      await tester.tap(find.byKey(const ValueKey('cover-camera')));
      await tester.pump();

      expect(find.text('Bild konnte nicht geladen werden'), findsOneWidget);
      expect(find.byKey(const ValueKey('cover-placeholder')), findsOneWidget);
    });

    testWidgets('cancelling the picker changes nothing', (tester) async {
      picker.next = null;
      await pump(tester);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('cover-gallery')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      });

      expect(find.byKey(const ValueKey('cover-placeholder')), findsOneWidget);
      expect(find.byKey(const ValueKey('cover-remove')), findsNothing);
    });

    testWidgets('removing the cover clears both the file and the URL', (
      tester,
    ) async {
      final path = (await tester.runAsync(
        () => cache.saveCover('old', testPng()),
      ))!;
      await pump(
        tester,
        book: existing(coverUrl: 'https://x/c.jpg', coverLocalPath: path),
      );

      await tester.tap(find.byKey(const ValueKey('cover-remove')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cover-placeholder')), findsOneWidget);

      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      final draft = books.updated.single.$2;
      expect(draft.coverLocalPath, isNull);
      expect(draft.coverUrl, isNull);
    });

    testWidgets('without a picker (e.g. desktop) there are no pick buttons', (
      tester,
    ) async {
      await pump(tester, withPicker: false);
      expect(find.byKey(const ValueKey('cover-gallery')), findsNothing);
      expect(find.byKey(const ValueKey('cover-camera')), findsNothing);
    });

    group('online search (FR-R2-13)', () {
      void serveCovers() {
        cache = CoverCacheService(
          baseDirectory: dir,
          client: MockClient(
            (_) async => http.Response.bytes(
              testPng(seed: 3),
              200,
              headers: {'content-type': 'image/jpeg'},
            ),
          ),
        );
      }

      void serveSearch(List<Map<String, Object>> docs) {
        olHttp = MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(jsonEncode({'docs': docs})),
            200,
            headers: {'content-type': 'application/json'},
          ),
        );
      }

      Future<void> pickFirst(WidgetTester tester) async {
        // The form sits offstage under the search, its cover still counts.
        Set<Key?> covers() => {
          for (final e
              in find
                  .byWidgetPredicate(
                    (w) => '${w.key}'.contains('cover-image:'),
                    skipOffstage: false,
                  )
                  .evaluate())
            e.widget.key,
        };
        final before = covers();
        await tester.tap(find.byType(CoverCandidateTile).first);
        await pumpUntil(
          tester,
          () =>
              !setEquals(covers(), before) ||
              find
                  .text('Bild konnte nicht geladen werden')
                  .evaluate()
                  .isNotEmpty,
        );
        await tester.pumpAndSettle();
      }

      Future<void> openSearch(WidgetTester tester) async {
        await tester.tap(find.byKey(const ValueKey('cover-online')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }

      testWidgets('a picked cover is downloaded and saved as an edit', (
        tester,
      ) async {
        serveCovers();
        serveSearch([
          {'title': 'Bestehend', 'cover_i': 123},
        ]);
        await pump(tester, book: existing());

        await openSearch(tester);
        expect(find.byType(CoverSearchScreen), findsOneWidget);

        await pickFirst(tester);
        expect(find.byKey(const ValueKey('cover-remove')), findsOneWidget);

        await tester.tap(find.text('Speichern'));
        await tester.pumpAndSettle();

        final draft = books.updated.single.$2;
        expect(draft.coverUrl, OpenLibrarySearchClient.coverUrlForId(123));
        expect(File(draft.coverLocalPath!).existsSync(), isTrue);
        expect(draft.editedFields, contains('coverUrl'));
      });

      testWidgets('a pick leaves the stored cover alone until saving', (
        tester,
      ) async {
        serveCovers();
        serveSearch([
          {'title': 'Bestehend', 'cover_i': 123},
        ]);
        // The stored cover sits under the book's own cache key.
        final old = (await tester.runAsync(
          () => cache.saveCover(BookCover.keyFor(existing()), testPng(seed: 9)),
        ))!;
        await pump(tester, book: existing(coverLocalPath: old));

        await openSearch(tester);
        await pickFirst(tester);

        expect(File(old).readAsBytesSync(), testPng(seed: 9));
        await tester.tap(find.text('Speichern'));
        await tester.pumpAndSettle();
        expect(books.updated.single.$2.coverLocalPath, isNot(old));
      });

      testWidgets('nothing online marks the book as without cover', (
        tester,
      ) async {
        serveSearch(const []);
        await pump(tester, book: existing());

        await openSearch(tester);

        expect(find.byKey(const ValueKey('cover-search-empty')), findsOne);
        expect(books.coverNotFound, [5]);
      });

      testWidgets('a cover that fails to download keeps the form', (
        tester,
      ) async {
        serveSearch([
          {'title': 'Bestehend', 'cover_i': 123},
        ]);
        await pump(tester, book: existing());

        await openSearch(tester);
        await pickFirst(tester);

        expect(find.text('Bild konnte nicht geladen werden'), findsOneWidget);
        expect(find.byKey(const ValueKey('cover-placeholder')), findsOneWidget);
      });
    });

    testWidgets(
      'editing keeps the series link, Open Library id and cover URL',
      (tester) async {
        await pump(tester, book: existing(coverUrl: 'https://x/c.jpg'));

        await tester.tap(find.text('Speichern'));
        await tester.pumpAndSettle();

        final (id, draft) = books.updated.single;
        expect(id, 5);
        expect(draft.seriesId, 9, reason: 'was silently dropped before');
        expect(draft.olid, 'OL1M');
        expect(draft.coverUrl, 'https://x/c.jpg');
      },
    );
  });

  group('description', () {
    testWidgets('can be entered and is saved', (tester) async {
      await pump(tester);
      await enterTitle(tester, 'Mit Text');
      await tester.enterText(
        find.widgetWithText(TextField, 'Beschreibung'),
        '  Ein langer Klappentext.  ',
      );

      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(books.added.single.description, 'Ein langer Klappentext.');
    });
  });

  group('Open Library', () {
    http.Response ok(Object body) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: {'content-type': 'application/json'},
    );

    group('completing a saved book (FR-R2-23)', () {
      void serveVorleser() {
        olHttp = MockClient(
          (_) async => ok({
            'docs': [
              {
                'key': '/works/OL45W',
                'title': 'Der Vorleser',
                'author_name': ['Bernhard Schlink'],
                'number_of_pages_median': 207,
                'isbn': ['9783257229530'],
                'publisher': ['Diogenes'],
                'cover_i': 1234,
              },
            ],
          }),
        );
      }

      Future<void> pick(WidgetTester tester) async {
        await tester.tap(find.byKey(const ValueKey('open-library-search')));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('ol-search')));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
        await tester.tap(find.text('Der Vorleser'));
        await tester.pumpAndSettle();
      }

      testWidgets('searches by title and first author', (tester) async {
        await pump(tester, book: existing());

        await tester.tap(find.byKey(const ValueKey('open-library-search')));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('ol-query')))
              .controller
              ?.text,
          'Bestehend Autorin',
        );
      });

      testWidgets('fills only the empty fields and keeps what is there', (
        tester,
      ) async {
        serveVorleser();
        await pump(tester, book: existing());
        await tester.enterText(
          find.widgetWithText(TextField, 'Verlag'),
          'Eigenverlag',
        );

        await pick(tester);
        await tester.tap(find.text('Speichern'));
        await tester.pumpAndSettle();

        final draft = books.updated.single.$2;
        expect(draft.title, 'Bestehend');
        expect(draft.authors, ['Autorin']);
        expect(draft.publisher, 'Eigenverlag');
        expect(draft.isbn13, '9783257229530');
        expect(draft.pageCount, 207);
        expect(draft.coverUrl, OpenLibrarySearchClient.coverUrlForId(1234));
      });

      testWidgets('keeps an existing cover', (tester) async {
        serveVorleser();
        await pump(tester, book: existing(coverUrl: 'https://x/c.jpg'));

        await pick(tester);
        await tester.tap(find.text('Speichern'));
        await tester.pumpAndSettle();

        expect(books.updated.single.$2.coverUrl, 'https://x/c.jpg');
      });
    });

    testWidgets('a picked result fills the form and is saved with its id', (
      tester,
    ) async {
      olHttp = MockClient((req) async {
        expect(req.url.path, '/search.json');
        return ok({
          'docs': [
            {
              'key': '/works/OL45W',
              'title': 'Der Vorleser',
              'author_name': ['Bernhard Schlink'],
              'first_publish_year': 1995,
              'number_of_pages_median': 207,
              'isbn': ['9783257229530'],
              'publisher': ['Diogenes'],
              'language': ['ger'],
              'cover_i': 1234,
              'cover_edition_key': 'OL99M',
            },
          ],
        });
      });
      await pump(tester);

      await tester.tap(find.byKey(const ValueKey('open-library-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('ol-query')),
        'Vorleser',
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('ol-search')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();

      await tester.tap(find.text('Der Vorleser'));
      await tester.pumpAndSettle();

      // Back on the form, prefilled.
      expect(find.byType(AddBookScreen), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Der Vorleser'), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'Bernhard Schlink'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextField, '9783257229530'), findsOneWidget);
      expect(find.widgetWithText(TextField, '1995'), findsOneWidget);
      expect(find.widgetWithText(TextField, '207'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Diogenes'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'de'), findsOneWidget);

      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      final draft = books.added.single;
      expect(draft.olid, 'OL99M');
      expect(draft.isbn13, '9783257229530');
      expect(draft.coverUrl, 'https://covers.openlibrary.org/b/id/1234-L.jpg');
      expect(draft.language, 'de');
    });

    testWidgets('"search online" starts with the search, back leaves it', (
      tester,
    ) async {
      olHttp = MockClient((_) async => ok({'docs': []}));
      await pump(tester, searchOnline: true);
      await tester.tap(find.text('launch'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('ol-query')), findsOneWidget);

      // Leaving the search without a pick leaves the whole add flow.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AddBookScreen), findsNothing);
      expect(find.text('launch'), findsOneWidget);
    });

    testWidgets('no results shows a message', (tester) async {
      olHttp = MockClient((_) async => ok({'docs': []}));
      await pump(tester);

      await tester.tap(find.byKey(const ValueKey('open-library-search')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('ol-query')), 'zzz');
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('ol-search')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();

      expect(find.text('Keine Treffer'), findsOneWidget);
    });
  });
  group('received as (spec 004)', () {
    Future<void> pick(WidgetTester tester, String label) async {
      final field = find.byKey(const ValueKey('received-as'));
      await tester.ensureVisible(field);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    testWidgets('is saved with a new book', (tester) async {
      await pump(tester);
      await enterTitle(tester, 'Neu');
      await pick(tester, 'Geschenk');
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(books.added.single.receivedAs, ReceivedAs.gift);
    });

    testWidgets('is kept when editing and can be cleared', (tester) async {
      await pump(tester, book: existing(receivedAs: ReceivedAs.loan));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('received-as')),
          matching: find.text('Leihe'),
        ),
        findsOneWidget,
      );

      await pick(tester, 'Unbekannt');
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(books.updated.single.$2.receivedAs, isNull);
    });
  });

  group('genre, price and received date (spec 003)', () {
    testWidgets('are saved with a new book', (tester) async {
      await pump(tester);
      await enterTitle(tester, 'Neu');
      await tester.enterText(find.widgetWithText(TextField, 'Genre'), 'Krimi');
      await tester.enterText(
        find.widgetWithText(TextField, 'Preis in Euro'),
        '12,90',
      );
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      final draft = books.added.single;
      expect((draft.genre, draft.priceCents), ('Krimi', 1290));
      expect(draft.receivedAt, isNull);
    });

    testWidgets('are pre-filled and kept when editing', (tester) async {
      await pump(
        tester,
        book: existing(
          genre: 'Fantasy',
          priceCents: 999,
          receivedAt: DateTime(2025, 12, 24),
        ),
      );

      expect(find.widgetWithText(TextField, 'Fantasy'), findsOneWidget);
      expect(find.widgetWithText(TextField, '9,99'), findsOneWidget);

      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      final draft = books.updated.single.$2;
      expect(
        (draft.genre, draft.priceCents, draft.receivedAt),
        ('Fantasy', 999, DateTime(2025, 12, 24)),
      );
      expect(
        draft.editedFields,
        isNot(contains('genre')),
        reason: 'only DNB-sourced fields drive the verification badge',
      );
    });

    testWidgets('clearing the fields removes the values', (tester) async {
      await pump(
        tester,
        book: existing(
          genre: 'Fantasy',
          priceCents: 999,
          receivedAt: DateTime(2025, 12, 24),
        ),
      );
      await tester.enterText(find.widgetWithText(TextField, 'Fantasy'), '');
      await tester.enterText(find.widgetWithText(TextField, '9,99'), '');
      await tester.tap(find.byKey(const ValueKey('received-at-clear')));
      await tester.pump();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      final draft = books.updated.single.$2;
      expect(
        (draft.genre, draft.priceCents, draft.receivedAt),
        (null, null, null),
      );
    });

    testWidgets('an invalid price blocks saving and shows a hint', (
      tester,
    ) async {
      await pump(tester);
      await enterTitle(tester, 'Neu');
      await tester.enterText(
        find.widgetWithText(TextField, 'Preis in Euro'),
        'gratis',
      );
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(books.added, isEmpty);
      expect(
        find.descendant(
          of: find.byType(TextField),
          matching: find.text(
            'Bitte einen gültigen Preis eingeben, z. B. 12,90',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the received date is picked from a date picker', (
      tester,
    ) async {
      await pump(tester);
      await enterTitle(tester, 'Neu');
      await tester.tap(find.byKey(const ValueKey('received-at-field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(books.added.single.receivedAt, isNotNull);
    });
  });

  group('data the form does not show (regressions)', () {
    testWidgets('editing keeps an imported reading time', (tester) async {
      await pump(tester, book: existing(readingSeconds: 19800));

      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(books.updated.single.$2.readingSeconds, 19800);
    });

    testWidgets('a metadata lookup without a real cover keeps a manual one', (
      tester,
    ) async {
      final path = (await tester.runAsync(
        () => cache.saveCover('manual-1', testPng()),
      ))!;
      await pump(
        tester,
        book: existing(coverLocalPath: path),
        aggregator: MetadataAggregatorService([_TitleOnlySource()]),
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'ISBN'),
        '9783833874239',
      );
      await tester.tap(find.byTooltip('Metadaten suchen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      final draft = books.updated.single.$2;
      expect(draft.coverLocalPath, path, reason: 'the user picked this cover');
      expect(draft.coverUrl, isNull);
    });
  });

  group('what the form does not show is kept', () {
    final book = existing().copyWith(
      isbn13: const Value('9783161484100'),
      isbn10: const Value('316148410X'),
      editedFields: const ['title'],
    );

    testWidgets('ISBN-10, unknown format and earlier edits survive a save', (
      tester,
    ) async {
      await pump(tester, book: book);
      await tester.enterText(find.widgetWithText(TextField, 'Verlag'), 'V');
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      final draft = books.updated.single.$2;
      expect(draft.isbn10, '316148410X');
      expect(draft.format, isNull);
      expect(draft.editedFields, {'title', 'publisher'});
    });

    testWidgets('a lookup leaves fields the user edited alone', (tester) async {
      await pump(
        tester,
        book: book,
        aggregator: MetadataAggregatorService([_TitleOnlySource()]),
      );
      await tester.tap(find.byTooltip('Metadaten suchen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      final draft = books.updated.single.$2;
      expect(draft.title, 'Bestehend');
      expect(draft.authors, ['A'], reason: 'never edited by hand');
    });
  });

  group('input checks', () {
    testWidgets('a book needs a title', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(books.added, isEmpty);
      expect(find.text('Bitte einen Titel eingeben'), findsOneWidget);
    });

    testWidgets('a mistyped ISBN is reported, not stored', (tester) async {
      await pump(tester);
      await enterTitle(tester, 'Buch');
      await tester.enterText(
        find.widgetWithText(TextField, 'ISBN'),
        '9783161484109',
      );
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(books.added, isEmpty);
      expect(find.text('Ungültige ISBN'), findsOneWidget);
    });

    testWidgets('pages and year take digits only', (tester) async {
      await pump(tester);
      await enterTitle(tester, 'Buch');
      await tester.enterText(
        find.widgetWithText(TextField, 'Seiten'),
        '320 S.',
      );
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(books.added.single.pageCount, 320);
    });
  });

  group('a failing save', () {
    testWidgets('is reported and keeps the form open', (tester) async {
      books.failWith = StateError('no such column: genre');
      await pump(tester);
      await enterTitle(tester, 'Neu');

      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(find.byType(AddBookScreen), findsOneWidget);
      expect(
        find.textContaining('Das Buch konnte nicht gespeichert werden'),
        findsOneWidget,
      );
      expect(find.textContaining('no such column: genre'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Neu'), findsOneWidget);
    });
  });
  group('reading dates (FR-R2-22)', () {
    testWidgets('start and end show and can be changed', (tester) async {
      reading.sessions = [
        ReadingSession(
          id: 1,
          bookId: 5,
          startedAt: DateTime(2024, 3, 1, 20),
          endedAt: DateTime(2024, 3, 8, 21),
          durationSeconds: 3600,
          startPage: 0,
        ),
      ];
      await pump(tester, book: existing());

      expect(find.text('1. März 2024'), findsOne);
      expect(find.text('8. März 2024'), findsOne);

      await tester.tap(find.byKey(const ValueKey('reading-end-field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('12'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(reading.dates, [(5, null, DateTime(2024, 3, 12))]);
    });

    testWidgets('unchanged dates are left alone', (tester) async {
      await pump(tester, book: existing());

      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(reading.dates, isEmpty);
    });
  });
}

/// Knows the book but has no cover, so the aggregator adds the DNB fallback URL.
class _TitleOnlySource implements MetadataSourceStrategy {
  @override
  MetadataSource get id => MetadataSource.dnb;

  @override
  Future<BookMetadata?> lookupByIsbn(String isbn13) async =>
      const BookMetadata(title: 'Gefunden', authors: ['A']);
}
