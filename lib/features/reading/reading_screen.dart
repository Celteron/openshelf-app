import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/domain/models/reading_stats.dart';
import 'package:openreads/domain/repositories/book_repository.dart';
import 'package:openreads/domain/repositories/reading_repository.dart';
import 'package:openreads/domain/services/reading_tracker_service.dart';
import 'package:openreads/features/common/confirm_delete.dart';
import 'package:openreads/features/common/format_date.dart';
import 'package:openreads/features/common/format_duration.dart';
import 'package:openreads/features/reading/reading_cubit.dart';
import 'package:openreads/features/reading/widgets/log_session_dialog.dart';
import 'package:openreads/l10n/app_localizations.dart';

/// Live reading timer, current-page tracker, reading speed and the session
/// history of one book (Phase 2, US-A).
class ReadingScreen extends StatelessWidget {
  final int bookId;
  const ReadingScreen({super.key, required this.bookId});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) => ReadingCubit(
        bookId: bookId,
        tracker: context.read<ReadingTrackerService>(),
        readingRepository: context.read<ReadingRepository>(),
        bookRepository: context.read<BookRepository>(),
      )..load(),
      child: const _ReadingView(),
    );
  }
}

class _ReadingView extends StatefulWidget {
  const _ReadingView();

  @override
  State<_ReadingView> createState() => _ReadingViewState();
}

class _ReadingViewState extends State<_ReadingView> {
  final _pageController = TextEditingController();
  int? _syncedPage;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  /// Mirrors the persisted page into the text field whenever it changes.
  void _syncPage(int page) {
    if (_syncedPage == page) return;
    _syncedPage = page;
    _pageController.text = page.toString();
  }

  int? get _enteredPage => int.tryParse(_pageController.text.trim());

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.readingTitle)),
      body: BlocConsumer<ReadingCubit, ReadingState>(
        listener: (context, state) {
          if (state is ReadingLoaded) _syncPage(state.book.currentPage);
        },
        builder: (context, state) {
          return switch (state) {
            ReadingLoading() => const Center(
              child: CircularProgressIndicator(),
            ),
            ReadingError() => Center(child: Text(l10n.errorLoadingLibrary)),
            ReadingLoaded() => _buildLoaded(context, state, l10n),
          };
        },
      ),
    );
  }

  Widget _buildLoaded(
    BuildContext context,
    ReadingLoaded state,
    AppLocalizations l10n,
  ) {
    _syncPage(state.book.currentPage);
    final cubit = context.read<ReadingCubit>();
    final active = state.active;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(state.book.title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        _ProgressCard(
          book: state.book,
          controller: _pageController,
          onSave: () {
            final page = _enteredPage;
            if (page != null) cubit.setPage(page);
          },
          onSlide: cubit.setPage,
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                if (active != null)
                  _ElapsedClock(startedAt: active.startedAt)
                else
                  const _IdleClock(),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: active == null
                      ? FilledButton.icon(
                          onPressed: cubit.start,
                          icon: const Icon(Icons.play_arrow),
                          label: Text(l10n.readingStart),
                        )
                      : FilledButton.tonalIcon(
                          onPressed: () => _stop(cubit, state.book),
                          icon: const Icon(Icons.stop),
                          label: Text(l10n.readingStop),
                        ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _StatsCard(stats: state.stats),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.readingSessionsTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              onPressed: () => _logSession(context, state.book),
              icon: const Icon(Icons.add),
              label: Text(l10n.logSession),
            ),
          ],
        ),
        if (state.sessions.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(l10n.noSessionsYet),
          )
        else
          for (final session in state.sessions)
            _SessionTile(
              session: session,
              onDelete: () async {
                final confirmed = await confirmDelete(
                  context,
                  l10n.deleteSessionTitle,
                );
                if (confirmed) await cubit.deleteSession(session.id);
              },
            ),
      ],
    );
  }

  /// A session without the page reached has no pages and no speed, so the
  /// page is asked for, unless it was typed already. Dismissing keeps the
  /// timer running.
  Future<void> _stop(ReadingCubit cubit, Book book) async {
    final entered = _enteredPage;
    if (entered != null && entered != book.currentPage) {
      return cubit.stop(endPage: entered);
    }
    final page = await showDialog<int>(
      context: context,
      builder: (_) => _ReachedPageDialog(page: book.currentPage),
    );
    if (page != null) await cubit.stop(endPage: page);
  }

  Future<void> _logSession(BuildContext context, Book book) async {
    final cubit = context.read<ReadingCubit>();
    final result = await showDialog<ManualSession>(
      context: context,
      builder: (_) => LogSessionDialog(startPage: book.currentPage),
    );
    if (result == null) return;
    await cubit.logSession(
      startedAt: result.date,
      duration: result.duration,
      startPage: result.startPage,
      endPage: result.endPage,
      endedAt: result.endDate,
    );
  }
}

class _ReachedPageDialog extends StatefulWidget {
  final int page;
  const _ReachedPageDialog({required this.page});

  @override
  State<_ReachedPageDialog> createState() => _ReachedPageDialogState();
}

class _ReachedPageDialogState extends State<_ReachedPageDialog> {
  late final _page = TextEditingController(text: '${widget.page}')
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: '${widget.page}'.length,
    );

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  void _save() =>
      Navigator.pop(context, int.tryParse(_page.text) ?? widget.page);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.reachedPageTitle),
      content: TextField(
        key: const ValueKey('reached-page'),
        controller: _page,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, widget.page),
          child: Text(l10n.skip),
        ),
        FilledButton(
          key: const ValueKey('reached-page-save'),
          onPressed: _save,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _ProgressCard extends StatefulWidget {
  final Book book;
  final TextEditingController controller;
  final VoidCallback onSave;
  final ValueChanged<int> onSlide;

  const _ProgressCard({
    required this.book,
    required this.controller,
    required this.onSave,
    required this.onSlide,
  });

  @override
  State<_ProgressCard> createState() => _ProgressCardState();
}

class _ProgressCardState extends State<_ProgressCard> {
  /// The page under a finger that is still dragging; not saved yet.
  int? _dragged;

  @override
  Widget build(BuildContext context) {
    final _ProgressCard(:book, :controller, :onSave, :onSlide) = widget;
    final l10n = AppLocalizations.of(context);
    final total = book.pageCount;
    final hasTotal = total != null && total > 0;
    final page =
        _dragged ??
        (hasTotal
            ? book.currentPage.clamp(0, total).toInt()
            : book.currentPage);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hasTotal
                  ? l10n.pageOfTotal(page, total)
                  : l10n.pageOnly(book.currentPage),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (hasTotal) ...[
              const SizedBox(height: 8),
              Semantics(
                label: l10n.currentPageLabel,
                child: Slider(
                  value: page.toDouble(),
                  max: total.toDouble(),
                  divisions: total > 1 ? total : null,
                  onChanged: (v) => setState(() => _dragged = v.round()),
                  onChangeEnd: (v) {
                    onSlide(v.round());
                    setState(() => _dragged = null);
                  },
                ),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: l10n.currentPageLabel,
                    ),
                    onSubmitted: (_) => onSave(),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: FilledButton(
                    onPressed: onSave,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    child: Text(l10n.savePage, textAlign: TextAlign.center),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _IdleClock extends StatelessWidget {
  const _IdleClock();

  @override
  Widget build(BuildContext context) {
    return Text(
      formatClock(Duration.zero),
      style: Theme.of(context).textTheme.displaySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// Ticks once per second; the elapsed time is derived from the persisted
/// start time, so it stays correct across app restarts.
class _ElapsedClock extends StatefulWidget {
  final DateTime startedAt;
  const _ElapsedClock({required this.startedAt});

  @override
  State<_ElapsedClock> createState() => _ElapsedClockState();
}

class _ElapsedClockState extends State<_ElapsedClock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = DateTime.now().difference(widget.startedAt);
    return Text(
      formatClock(elapsed),
      key: const ValueKey('reading-clock'),
      style: Theme.of(context).textTheme.displaySmall?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _StatsCard extends StatelessWidget {
  final ReadingStats stats;
  const _StatsCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final speed = stats.pagesPerHour;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StatRow(
              label: l10n.readingSpeed,
              value: speed == null
                  ? l10n.notEnoughData
                  : l10n.pagesPerHourValue(speed.toStringAsFixed(1)),
            ),
            _StatRow(
              label: l10n.totalReadingTime,
              value: formatDurationSeconds(l10n, stats.totalSeconds),
            ),
            _StatRow(
              label: l10n.readingSessionsTitle,
              value: l10n.readingSessionsCount(stats.sessionCount),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  final String label;
  final String value;
  const _StatRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 12),
          Flexible(child: Text(value, textAlign: TextAlign.end)),
        ],
      ),
    );
  }
}

class _SessionTile extends StatelessWidget {
  final ReadingSession session;
  final VoidCallback onDelete;
  const _SessionTile({required this.session, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final running = session.endedAt == null;
    final date = formatDate(context, session.startedAt);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(running ? Icons.timer : Icons.menu_book),
      title: Text(date),
      subtitle: running
          ? Text(l10n.readingRunning)
          : Text(
              l10n.sessionPagesLine(
                sessionPages(session),
                formatDurationSeconds(l10n, session.durationSeconds),
              ),
            ),
      trailing: running
          ? null
          : IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: l10n.deleteSession,
              onPressed: onDelete,
            ),
    );
  }
}
