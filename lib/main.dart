import 'dart:async';

import 'package:drift_flutter/drift_flutter.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:openreads/core/dependency_injection.dart';
import 'package:openreads/core/themes/app_theme.dart';
import 'package:openreads/data/cover/cover_cache_service.dart';
import 'package:openreads/data/cover/cover_picker.dart';
import 'package:openreads/data/cover/spine_color_service.dart';
import 'package:openreads/data/export/export_file_saver.dart';
import 'package:openreads/data/ocr/photo_picker.dart';
import 'package:openreads/data/ocr/tesseract_text_recognizer.dart';
import 'package:openreads/domain/services/text_recognizer.dart';
import 'package:openreads/domain/services/cover_compaction_job.dart';
import 'package:openreads/domain/services/cover_sync_service.dart';
import 'package:openreads/domain/services/data_wipe_service.dart';
import 'package:openreads/features/trash/trash_cubit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/data/importers/book_importer.dart';
import 'package:openreads/data/importers/importers.dart';
import 'package:openreads/data/metadata/dnb_client.dart';
import 'package:openreads/data/metadata/google_books_client.dart';
import 'package:openreads/data/metadata/open_library_client.dart';
import 'package:openreads/data/metadata/open_library_search_client.dart';
import 'package:openreads/domain/services/import_service.dart';
import 'package:openreads/domain/services/metadata_aggregator_service.dart';
import 'package:openreads/domain/services/metadata_lookup_queue.dart';
import 'package:openreads/domain/services/ownership_checker.dart';
import 'package:openreads/features/importer/importer_cubit.dart';
import 'package:openreads/features/library/library_cubit.dart';
import 'package:openreads/features/home/home_cubit.dart';
import 'package:openreads/features/home/home_screen.dart';
import 'package:openreads/features/library/library_screen.dart';
import 'package:openreads/features/locations/location_tree_cubit.dart';
import 'package:openreads/features/locations/shelf_wall_screen.dart';
import 'package:openreads/features/metadata/metadata_cubit.dart';
import 'package:openreads/features/scanner/scanner_cubit.dart';
import 'package:openreads/features/scanner/scanner_screen.dart';
import 'package:openreads/features/settings/settings_cubit.dart';
import 'package:openreads/features/statistics/custom_stats_cubit.dart';
import 'package:openreads/features/statistics/reading_calendar_cubit.dart';
import 'package:openreads/features/statistics/statistics_cubit.dart';
import 'package:openreads/features/tags/tags_cubit.dart';
import 'package:openreads/features/statistics/statistics_screen.dart';
import 'package:openreads/l10n/app_localizations.dart';
import 'package:openreads/core/bundled_licenses.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerBundledLicenses();

  final database = AppDatabase(driftDatabase(name: 'openshelf'));
  final deps = AppDependencies(database);

  // The key is baked in at build time and never lives in the repository:
  // flutter build apk --dart-define=GOOGLE_BOOKS_API_KEY=$GOOGLE_BOOKS_API_KEY
  final settingsCubit = SettingsCubit(
    deps.settingsRepository,
    defaultGoogleBooksApiKey: const String.fromEnvironment(
      'GOOGLE_BOOKS_API_KEY',
    ),
  );
  await settingsCubit.load();

  final aggregator = MetadataAggregatorService([
    DnbClient(),
    GoogleBooksClient(apiKey: () => settingsCubit.state.googleBooksApiKey),
    OpenLibraryClient(),
  ]);

  final importers = defaultImporters();

  final coverCache = CoverCacheService(
    baseDirectory: await getApplicationDocumentsDirectory(),
  );
  final coverSync = CoverSyncService(deps.bookRepository, coverCache);
  final importService = ImportService(
    deps.bookRepository,
    coverCache: coverCache,
  );
  final dataWipe = DataWipeService(
    books: deps.bookRepository,
    reset: deps.dataResetRepository,
    settings: deps.settingsRepository,
    covers: coverCache,
  );
  final lookupQueue = MetadataLookupQueue(aggregator);

  runApp(
    OpenShelfApp(
      deps: deps,
      aggregator: aggregator,
      importers: importers,
      importService: importService,
      lookupQueue: lookupQueue,
      settingsCubit: settingsCubit,
      coverCache: coverCache,
      coverSync: coverSync,
      dataWipe: dataWipe,
    ),
  );

  // Background housekeeping; the app never waits for it.
  unawaited(compactStoredCoversOnce(deps.settingsRepository, coverCache));
}

class OpenShelfApp extends StatelessWidget {
  final AppDependencies deps;
  final MetadataAggregatorService aggregator;
  final List<BookImporter> importers;
  final ImportService importService;
  final MetadataLookupQueue lookupQueue;
  final SettingsCubit settingsCubit;
  final CoverCacheService coverCache;
  final CoverSyncService coverSync;
  final DataWipeService dataWipe;
  final CoverPicker coverPicker;
  final ExportFileSaver exportFileSaver;

  OpenShelfApp({
    super.key,
    required this.deps,
    required this.aggregator,
    required this.importers,
    required this.importService,
    required this.lookupQueue,
    required this.settingsCubit,
    required this.coverCache,
    required this.coverSync,
    required this.dataWipe,
    CoverPicker? coverPicker,
    ExportFileSaver? exportFileSaver,
  }) : coverPicker = coverPicker ?? platformCoverPicker(),
       exportFileSaver = exportFileSaver ?? PlatformExportFileSaver();

  /// Looks up the covers of freshly added books in the background, so their
  /// placeholder says "no cover online" instead of "not searched" (P1).
  void _searchCovers() => unawaited(
    // A failed background search only leaves the placeholder as it was.
    coverSync.downloadMissing().then((_) {}, onError: (Object _) {}),
  );

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider.value(value: deps.bookRepository),
        RepositoryProvider.value(value: deps.locationRepository),
        RepositoryProvider.value(value: deps.seriesRepository),
        RepositoryProvider.value(value: deps.lendingRepository),
        RepositoryProvider.value(value: deps.settingsRepository),
        RepositoryProvider.value(value: deps.exportService),
        RepositoryProvider.value(value: deps.readingRepository),
        RepositoryProvider.value(value: deps.notesRepository),
        RepositoryProvider.value(value: deps.tagRepository),
        RepositoryProvider.value(value: deps.goalRepository),
        RepositoryProvider.value(value: deps.statTileRepository),
        RepositoryProvider.value(value: deps.readingTracker),
        RepositoryProvider.value(value: coverCache),
        RepositoryProvider(create: (_) => SpineColorService()),
        RepositoryProvider(create: (_) => OpenLibrarySearchClient()),
        RepositoryProvider.value(value: coverSync),
        RepositoryProvider.value(value: dataWipe),
        RepositoryProvider<CoverPicker>.value(value: coverPicker),
        // Photo-to-text needs the Android OCR channel.
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
          RepositoryProvider<TextPhotoPicker>(
            create: (_) => ImagePickerTextPhotoPicker(),
          ),
          RepositoryProvider<TextRecognizer>(
            create: (_) => TesseractTextRecognizer(
              workDirectory: getApplicationSupportDirectory,
            ),
          ),
        ],
        RepositoryProvider<ExportFileSaver>.value(value: exportFileSaver),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider(
            create: (_) => LibraryCubit(
              deps.bookRepository,
              tagRepository: deps.tagRepository,
              readingRepository: deps.readingRepository,
            ),
          ),
          BlocProvider(
            create: (_) =>
                TrashCubit(deps.bookRepository, coverCache: coverCache),
          ),
          BlocProvider(create: (_) => TagsCubit(deps.tagRepository)..load()),
          BlocProvider(
            create: (_) => LocationTreeCubit(deps.locationRepository),
          ),
          BlocProvider(create: (_) => MetadataCubit(aggregator)),
          BlocProvider(create: (_) => HomeCubit(deps.bookRepository)),
          BlocProvider(
            create: (_) => ScannerCubit(
              deps.bookRepository,
              lookupQueue,
              ownership: OwnershipChecker(
                deps.bookRepository,
                deps.locationRepository,
                deps.seriesRepository,
              ),
              onBooksAdded: _searchCovers,
            ),
          ),
          BlocProvider(
            create: (_) => ImporterCubit(
              importService,
              importers,
              onBooksAdded: _searchCovers,
            ),
          ),
          BlocProvider(
            create: (_) => StatisticsCubit(
              deps.bookRepository,
              deps.locationRepository,
              goalRepository: deps.goalRepository,
              readingRepository: deps.readingRepository,
            ),
          ),
          BlocProvider(
            create: (_) => CustomStatsCubit(
              tiles: deps.statTileRepository,
              books: deps.bookRepository,
              reading: deps.readingRepository,
              tags: deps.tagRepository,
              locations: deps.locationRepository,
            )..load(),
          ),
          BlocProvider(
            create: (_) => ReadingCalendarCubit(deps.readingRepository)..load(),
          ),
          BlocProvider.value(value: settingsCubit),
        ],
        child: BlocBuilder<SettingsCubit, SettingsState>(
          builder: (context, state) {
            // DynamicColorBuilder yields the wallpaper colours on platforms
            // that have them (Android 12+), otherwise nulls.
            return DynamicColorBuilder(
              builder: (lightDynamic, darkDynamic) {
                ThemeData theme(Brightness brightness) => buildAppTheme(
                  brightness: brightness,
                  accentColor: state.accentColor,
                  materialYou: state.materialYou,
                  dynamicScheme: brightness == Brightness.light
                      ? lightDynamic
                      : darkDynamic,
                  amoled: state.amoled,
                  fontFamily: state.fontFamily,
                );
                return MaterialApp(
                  onGenerateTitle: (context) =>
                      AppLocalizations.of(context).appTitle,
                  locale: Locale(state.localeCode),
                  localizationsDelegates:
                      AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  themeMode: state.themeMode,
                  theme: theme(Brightness.light),
                  darkTheme: theme(Brightness.dark),
                  home: const HomeShell(),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  static const _libraryIndex = 1;
  static const _scannerIndex = 2;
  static const _shelfIndex = 4;

  int _index = 0;
  bool _shelfVisited = false;
  final _library = GlobalKey<LibraryScreenState>();

  /// Back ends a selection, then leads to the home tab, then leaves the app.
  void _onBack(bool didPop, Object? _) {
    if (didPop) return;
    final ended =
        _index == _libraryIndex &&
        (_library.currentState?.endSelection() ?? false);
    if (!ended) setState(() => _index = 0);
  }

  @override
  Widget build(BuildContext context) {
    void showLibrary() => setState(() => _index = _libraryIndex);
    final screens = [
      HomeScreen(onShowLibrary: showLibrary),
      LibraryScreen(
        key: _library,
        onScan: () => setState(() => _index = _scannerIndex),
      ),
      // Built only while its tab is open: the IndexedStack would otherwise
      // start the camera (and its permission prompt) at app launch and keep it
      // running in the background. Staged scans live in the ScannerCubit.
      if (_index == _scannerIndex)
        const ScannerScreen()
      else
        const SizedBox.shrink(),
      StatisticsScreen(onShowLibrary: showLibrary),
      // Built on the first visit: laying out the wall reads every book.
      if (_shelfVisited || _index == _shelfIndex)
        const ShelfWallScreen()
      else
        const SizedBox.shrink(),
    ];

    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: _onBack,
      child: Scaffold(
        body: IndexedStack(index: _index, children: screens),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() {
            _index = i;
            if (i == _shelfIndex) _shelfVisited = true;
          }),
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.home_outlined),
              label: AppLocalizations.of(context).navHome,
            ),
            NavigationDestination(
              icon: const Icon(Icons.library_books),
              label: AppLocalizations.of(context).navLibrary,
            ),
            NavigationDestination(
              icon: const Icon(Icons.qr_code_scanner),
              label: AppLocalizations.of(context).navScan,
            ),
            NavigationDestination(
              icon: const Icon(Icons.bar_chart),
              label: AppLocalizations.of(context).navStats,
            ),
            NavigationDestination(
              icon: const Icon(Icons.shelves),
              label: AppLocalizations.of(context).navShelf,
            ),
          ],
        ),
      ),
    );
  }
}
