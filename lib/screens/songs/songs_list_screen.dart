import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/api_error.dart';
import '../../models/band.dart';
import '../../models/song.dart';
import '../../models/song_import_plan.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/auth/error_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../services/analytics_service.dart';
import '../../services/song_library_merge_service.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/key_utils.dart';
import '../../utils/snackbar.dart';
import '../../utils/song_tags.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_filter_chip.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/first_run_hint.dart';
import '../../widgets/tag_input_dialog.dart';
import '../../widgets/custom_text_field.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/error_banner.dart' show ErrorBanner, ErrorBannerStyle;
import '../../widgets/fab_variants.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/stable_slot_text.dart';
import '../../widgets/standard_screen_scaffold.dart';
import '../../widgets/tag_cloud_widget.dart';
import '../../widgets/unified_item/adapters/song_item_adapter.dart';
import '../../widgets/unified_item/song_card_actions.dart';
import '../../widgets/unified_item/unified_filter_sort_widget.dart';
import '../../widgets/unified_item/unified_item_list.dart';
import 'components/csv_import_export/csv_import_export.dart';
import 'components/paste_list/paste_list_flow.dart';
import 'components/song_selection_bar.dart';

/// Notifier for songs filter/sort state.
class SongsFilterSortNotifier extends Notifier<SongsFilterSortState> {
  @override
  SongsFilterSortState build() {
    return const SongsFilterSortState();
  }

  void setSortOption(SortOption option) {
    state = state.copyWith(sortOption: option);
  }

  void setFilterText(String text) {
    state = state.copyWith(filterText: text);
  }

  void setKeyFilter(String? key) =>
      state = state.copyWith(keyFilter: key, clearKeyFilter: key == null);

  void setBpmFilter(int? bpm) =>
      state = state.copyWith(bpmFilter: bpm, clearBpmFilter: bpm == null);

  void setTagFilter(String? tag) {
    if (tag == null) {
      state = state.copyWith(clearTagFilter: true);
    } else {
      state = state.copyWith(tagFilter: tag);
    }
  }

  void clearFilters() {
    state = const SongsFilterSortState();
  }
}

/// Provider for songs filter/sort state.
final songsFilterSortProvider =
    NotifierProvider<SongsFilterSortNotifier, SongsFilterSortState>(() {
      return SongsFilterSortNotifier();
    });

/// State class for songs filter/sort.
class SongsFilterSortState {
  const SongsFilterSortState({
    this.sortOption = SortOption.alphabetical,
    this.filterText = '',
    this.keyFilter,
    this.bpmFilter,
    this.tagFilter,
  });
  final SortOption sortOption;
  final String filterText;
  final String? keyFilter;
  final int? bpmFilter;
  final String? tagFilter;

  SongsFilterSortState copyWith({
    SortOption? sortOption,
    String? filterText,
    String? keyFilter,
    int? bpmFilter,
    String? tagFilter,
    bool clearKeyFilter = false,
    bool clearBpmFilter = false,
    bool clearTagFilter = false,
  }) {
    return SongsFilterSortState(
      sortOption: sortOption ?? this.sortOption,
      filterText: filterText ?? this.filterText,
      keyFilter: clearKeyFilter ? null : (keyFilter ?? this.keyFilter),
      bpmFilter: clearBpmFilter ? null : (bpmFilter ?? this.bpmFilter),
      tagFilter: clearTagFilter ? null : (tagFilter ?? this.tagFilter),
    );
  }
}

/// Screen for displaying the list of songs with search, filter, and sort functionality.
class SongsListScreen extends ConsumerStatefulWidget {
  const SongsListScreen({super.key});

  @override
  ConsumerState<SongsListScreen> createState() => _SongsListScreenState();
}

class _SongsListScreenState extends ConsumerState<SongsListScreen>
    with SongCardActions {
  ApiError? _currentError;
  final TextEditingController _filterController = TextEditingController();
  List<String>? _manualOrder; // Song ids in the user's order, on this phone.
  // Dedupes filter_zero_results so it fires once per filter value, not once
  // per rebuild (build() re-runs on every provider tick).
  String? _loggedZeroResultsKey;

  @override
  void initState() {
    super.initState();
    // Initialize filter controller with current filter text
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final state = ref.read(songsFilterSortProvider);
        _filterController.text = state.filterText;
      }
    });
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  /// Handle CSV import
  Future<void> _handleImport() async {
    final currentSongs = ref.read(songsProvider).value ?? const <Song>[];
    final result = await showDialog<SongImportAnalysis>(
      context: context,
      builder: (_) => SongImportDialog(librarySongs: currentSongs),
    );

    if (result == null || !result.hasWork || !mounted) {
      return;
    }

    final totalOperations = result.songsToCreate.length + result.updates.length;
    final completedOperations = ValueNotifier<int>(0);
    var progressDialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('Importing songs'),
            content: ValueListenableBuilder<int>(
              valueListenable: completedOperations,
              builder: (context, completed, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(
                    value: totalOperations == 0
                        ? 1
                        : completed / totalOperations,
                  ),
                  const SizedBox(height: MonoPulseSpacing.md),
                  Text('$completed of $totalOperations changes completed'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);

    void closeProgress() {
      if (!progressDialogOpen || !mounted) return;
      progressDialogOpen = false;
      Navigator.of(context, rootNavigator: true).pop();
      Future<void>.delayed(
        const Duration(milliseconds: 300),
        completedOperations.dispose,
      );
    }

    try {
      // Get current user
      final user = ref.read(firebaseAuthProvider).currentUser;
      if (user == null) {
        if (!mounted) return;
        closeProgress();
        showAppSnackBar(context, 'Error: User not logged in', error: true);
        return;
      }

      // Save each song through the repository so linked canonical songs use
      // the v2 LibrarySong write path.
      final songRepo = ref.read(songRepositoryProvider);
      var addedCount = 0;
      var mergedCount = 0;
      var queued = false;
      final failures = <String>[];
      final warnings = <String>[];
      final mergeService = SongLibraryMergeService(
        firestore: ref.read(firebaseFirestoreProvider),
      );

      Future<void> run(
        Future<void> write,
        String what,
        VoidCallback onDone,
      ) async {
        try {
          final ack = await awaitOneOfMany(write, what: what);
          if (ack == WriteAck.queued) queued = true;
          onDone();
        } catch (e, stack) {
          failures.add(userMessage(e, what: what, stackTrace: stack));
        } finally {
          completedOperations.value++;
        }
      }

      // All at once: without a connection each one waits by itself.
      await Future.wait([
        for (final song in result.songsToCreate)
          run(
            songRepo.saveSong(song, uid: user.uid),
            '${song.title}: not saved.',
            () => addedCount++,
          ),
        for (final update in result.updates)
          run(
            mergeService
                .mergeImportedSong(
                  uid: user.uid,
                  original: update.original,
                  merged: update.merged,
                  sources: update.sources,
                  songRepository: songRepo,
                )
                .then((warning) {
                  if (warning != null) warnings.add(warning);
                }),
            '${update.merged.title}: not merged.',
            () => mergedCount += update.sources.length,
          ),
      ]);

      if (!mounted) return;
      closeProgress();

      final summary = addedCount + mergedCount == 0
          ? 'Failed to import songs'
          : 'Imported $addedCount new, merged $mergedCount'
                '${queued ? savedOnPhone : ''}';
      if (failures.isEmpty && warnings.isEmpty) {
        showAppSnackBar(context, summary);
      } else {
        unawaited(
          ConfirmationDialog.showConfirmDialog(
            context,
            title: summary,
            message: [...failures, ...warnings].join('\n'),
            confirmLabel: 'OK',
            cancelLabel: null,
          ),
        );
      }

      // Refresh songs list
      ref.invalidate(songsProvider);
    } catch (e, stack) {
      if (!mounted) return;
      closeProgress();
      showAppSnackBar(
        context,
        userMessage(e, what: 'Could not import the songs.', stackTrace: stack),
        error: true,
      );
    }
  }

  /// Handle CSV export
  Future<void> _handleExport(List<Song> songs) async {
    if (songs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No songs to export'),
          backgroundColor: MonoPulseColors.warning,
        ),
      );
      return;
    }

    await showSongExportDialog(context, songs);
  }

  // (The app menu sheet already closes itself and defers each action to the
  // next frame, so the old _runAfterPopupClose wrapper is gone.)

  /// Whose order is loaded.
  String? _manualOrderUid;

  String get _manualOrderKey => 'songs.manual_order.$_manualOrderUid';

  Future<void> _saveManualOrder(List<String> order) async {
    try {
      await (await SharedPreferences.getInstance()).setStringList(
        _manualOrderKey,
        order,
      );
    } catch (_) {
      // As above.
    }
  }

  /// Filter and sort songs based on search query, key, BPM, tag, and sort option.
  List<Song> _filterAndSortSongs(List<Song> songs) {
    final state = ref.read(songsFilterSortProvider);
    final searchQuery = state.filterText.trim().toLowerCase();
    final keyFilter = state.keyFilter;
    final bpmFilter = state.bpmFilter;
    final tagFilter = state.tagFilter;
    final sortOption = state.sortOption;

    // Apply filters
    final filtered = songs.where((song) {
      // Search filter
      if (searchQuery.isNotEmpty) {
        final titleMatch = song.title.toLowerCase().contains(searchQuery);
        final artistMatch = song.artist.toLowerCase().contains(searchQuery);
        final tagsMatch = song.tags.any(
          (tag) => tag.toLowerCase().contains(searchQuery),
        );
        if (!titleMatch && !artistMatch && !tagsMatch) {
          return false;
        }
      }

      // Key filter (canonicalized: flats == sharps, case-insensitive; a
      // song with no key never matches a specific key chip).
      if (keyFilter != null && keyFilter.isNotEmpty) {
        if (!keyMatchesFilter(song.ourKey, keyFilter)) {
          return false;
        }
      }

      // BPM filter
      if (bpmFilter != null && song.ourBPM != null) {
        if (song.ourBPM! != bpmFilter) {
          return false;
        }
      }

      // Tag filter
      if (tagFilter != null && tagFilter.isNotEmpty) {
        final hasTag = song.tags.any(
          (tag) => tag.toLowerCase() == tagFilter.toLowerCase(),
        );
        if (!hasTag) {
          return false;
        }
      }

      return true;
    }).toList();

    // Apply sorting
    switch (sortOption) {
      case SortOption.alphabetical:
        filtered.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case SortOption.dateAdded:
        filtered.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case SortOption.dateModified:
        filtered.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case SortOption.manual:
        // Songs not ordered yet go last, as they came.
        final order = _manualOrder ?? const <String>[];
        final rank = {for (final (i, id) in order.indexed) id: i};
        for (final (i, song) in filtered.indexed) {
          rank[song.id] ??= order.length + i;
        }
        filtered.sort((a, b) => rank[a.id]!.compareTo(rank[b.id]!));
    }

    return filtered;
  }

  /// Clears the current error.
  void _clearError() {
    setState(() {
      _currentError = null;
    });
  }

  /// Handles an error from a stream.
  void _handleStreamError(Object error, StackTrace stackTrace) {
    final apiError = ApiError.fromException(error, stackTrace: stackTrace);
    setState(() {
      _currentError = apiError;
    });
    ref.read(errorStateProvider.notifier).handleError(apiError);
  }

  /// The 12 chromatic root notes (sharp spelling), used to build both the
  /// major and minor key filter chips.
  static const _keyRoots = [
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];

  /// Show filter options bottom sheet.
  ///
  /// Frame songs_list_filter_options: Major / Minor / All chips and a BPM
  /// input. The frame has no per-root key chips; they appear under the chips
  /// once Major or Minor is chosen so a specific key stays reachable.
  void _showFilterOptions() {
    // Local (non-provider) UI state for the Major / Minor / All mode. Declared
    // outside the StatefulBuilder's rebuilding closure so it survives
    // setModalState calls. Starts from the current key filter, if any.
    final initialKey = canonicalKey(
      ref.read(songsFilterSortProvider).keyFilter,
    );
    var keyMode = initialKey == null
        ? 'all'
        : (initialKey.endsWith('m') ? 'minor' : 'major');
    final bpmFieldKey = GlobalKey();
    final bpmController = TextEditingController();

    showAppSheet<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) {
          final state = ref.read(songsFilterSortProvider);
          final currentKey = state.keyFilter;
          final currentBpm = state.bpmFilter;
          final canonicalCurrentKey = canonicalKey(currentKey);
          final keyIsMinor = keyMode == 'minor';
          bpmController.text = currentBpm == null
              ? ''
              : 'Exact $currentBpm BPM';
          final labelStyle = MonoPulseTypography.labelMedium.copyWith(
            color: context.mp.textSecondary,
          );

          Future<void> pickBpm() async {
            final box =
                bpmFieldKey.currentContext!.findRenderObject()! as RenderBox;
            final origin = box.localToGlobal(Offset.zero);
            final overlay =
                Overlay.of(context).context.findRenderObject()! as RenderBox;
            final rect = RelativeRect.fromRect(
              origin & box.size,
              Offset.zero & overlay.size,
            );
            final picked = await showMenu<int>(
              context: context,
              position: rect,
              constraints: BoxConstraints.tightFor(width: box.size.width),
              items: [
                const PopupMenuItem(value: 0, child: Text('Any BPM')),
                ...[60, 80, 100, 120, 140, 160, 180].map(
                  (bpm) =>
                      PopupMenuItem(value: bpm, child: Text('Exact $bpm BPM')),
                ),
              ],
            );
            if (picked == null) return;
            ref
                .read(songsFilterSortProvider.notifier)
                .setBpmFilter(picked == 0 ? null : picked);
            setModalState(() {});
          }

          return Padding(
            padding: const EdgeInsets.only(
              left: MonoPulseSpacing.lg,
              right: MonoPulseSpacing.lg,
              bottom: MonoPulseSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 12,
                      children: [
                        const Text(
                          'Filter Options',
                          style: MonoPulseTypography.headlineMedium,
                        ),
                        Text('Key', style: labelStyle),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            AppFilterChip(
                              label: 'Major',
                              selected: keyMode == 'major',
                              onSelected: (_) =>
                                  setModalState(() => keyMode = 'major'),
                            ),
                            AppFilterChip(
                              label: 'Minor',
                              selected: keyIsMinor,
                              onSelected: (_) =>
                                  setModalState(() => keyMode = 'minor'),
                            ),
                            AppFilterChip(
                              label: 'All',
                              selected: keyMode == 'all',
                              onSelected: (_) {
                                ref
                                    .read(songsFilterSortProvider.notifier)
                                    .setKeyFilter(null);
                                setModalState(() => keyMode = 'all');
                              },
                            ),
                          ],
                        ),
                        if (keyMode != 'all')
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _keyRoots.map((root) {
                              final value = keyIsMinor ? '${root}m' : root;
                              final selected =
                                  canonicalCurrentKey != null &&
                                  canonicalCurrentKey == canonicalKey(value);
                              final flat = const {
                                'C#': 'Db',
                                'D#': 'Eb',
                                'F#': 'Gb',
                                'G#': 'Ab',
                                'A#': 'Bb',
                              }[root];
                              final label = flat == null
                                  ? value
                                  : '$value/$flat${keyIsMinor ? 'm' : ''}';
                              return AppFilterChip(
                                label: label,
                                selected: selected,
                                onSelected: (_) {
                                  ref
                                      .read(songsFilterSortProvider.notifier)
                                      .setKeyFilter(value);
                                  setModalState(() {});
                                },
                              );
                            }).toList(),
                          ),
                        // Exact Our BPM; songs without one stay visible.
                        Text('BPM', style: labelStyle),
                        KeyedSubtree(
                          key: bpmFieldKey,
                          child: CustomTextField(
                            hint: 'Any BPM',
                            readOnly: true,
                            controller: bpmController,
                            suffix: const Icon(Icons.arrow_drop_down),
                            onFocus: pickBpm,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: MonoPulseSpacing.md),
                SizedBox(
                  width: double.infinity,
                  child: CustomButton(
                    onPressed: () {
                      ref.read(songsFilterSortProvider.notifier).clearFilters();
                      Navigator.pop(context);
                    },
                    label: 'Clear All Filters',
                    variant: ButtonVariant.outline,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final songsAsync = ref.watch(songsProvider);
    final bandsAsync = ref.watch(bandsProvider);
    // Stream errors update state from a listener, never from build.
    ref.listen(songsProvider, (_, next) {
      if (next.hasError && !next.isLoading) {
        _handleStreamError(next.error!, next.stackTrace ?? StackTrace.current);
      } else if (next.hasValue && !next.hasError && _currentError != null) {
        _clearError();
      }
    });
    // Rebuild cards when the pinned quick action changes.
    ref.watch(songQuickActionProvider);
    final canEdit = ref.watch(
      canEditProvider,
    ); // false for the shared demo account

    return StandardScreenScaffold(
      title: 'Songs',
      showBackButton: false, // Hide back button for main tabs
      floatingActionButton: canEdit
          ? SingleFab(
              icon: Icons.add,
              onPressed: () => context.goNamed('add-song'),
              heroTag: 'songs_fab',
              tooltip: 'Add song',
            )
          : null,
      body: _buildBody(songsAsync, bandsAsync),
    );
  }

  Widget _buildBody(
    AsyncValue<List<Song>> songsAsync,
    AsyncValue<List<Band>> bandsAsync,
  ) {
    return songsAsync.when(
      data: (songs) => _buildContent(context, ref, songs, bandsAsync),
      loading: () => const LoadingIndicator(),
      // The listener in build records the error after this frame; derive the
      // banner from the AsyncValue so the first error frame already shows it.
      error: (e, stack) => _buildErrorState(
        _currentError ?? ApiError.fromException(e, stackTrace: stack),
      ),
    );
  }

  Widget _buildErrorState(ApiError? error) {
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
          child: ErrorBanner(
            message: error.message,
            onRetry: () {
              _clearError();
              // Trigger a refresh by re-watching the provider
              ref.invalidate(songsProvider);
            },
            showRetry: error.isNetwork,
            style: ErrorBannerStyle.card,
          ),
        ),
      );
    }
    return const Center(child: Text('An error occurred'));
  }

  Widget _buildContent(
    BuildContext context,
    WidgetRef ref,
    List<Song> songs,
    AsyncValue<List<Band>> bandsAsync,
  ) {
    final uid = ref.watch(appUserProvider).value?.uid;
    if (uid != null && uid != _manualOrderUid) unawaited(_loadManualOrder(uid));
    final filteredSongs = _filterAndSortSongs(songs);
    final bands = bandsAsync.value ?? [];
    final state = ref.watch(songsFilterSortProvider);
    final canEdit = ref.watch(canEditProvider); // demo account is read-only

    _maybeLogFilterZeroResults(songs, filteredSongs, state);

    // Convert songs to adapters with callbacks
    final songAdapters = filteredSongs.map((song) {
      return SongItemAdapter(
        song,
        onEdit: canEdit ? () => _navigateToEdit(song) : null,
        onDelete: canEdit ? () => _deleteSong(song) : null,
        onTap: () => _navigateToEdit(song),
      );
    }).toList();

    return Column(
      children: [
        // Inline error banner if there's an error but we have cached data
        if (_currentError != null && filteredSongs.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.all(MonoPulseSpacing.lg),
            child: ErrorBanner(
              message: _currentError?.message ?? 'An unexpected error occurred',
              onRetry: () {
                _clearError();
                ref.invalidate(songsProvider);
              },
              showRetry: _currentError!.isNetwork,
              style: ErrorBannerStyle.inline,
            ),
          ),
        ],

        // Unified filter/sort widget
        Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg),
          child: Row(
            children: [
              Expanded(
                child: UnifiedFilterSortWidget(
                  currentSort: state.sortOption,
                  onSortChanged: (option) {
                    if (option != null) {
                      ref
                          .read(songsFilterSortProvider.notifier)
                          .setSortOption(option);
                    }
                  },
                  filterText: state.filterText,
                  onFilterChanged: (value) {
                    // song_search: once per search, when the query starts.
                    if (state.filterText.trim().isEmpty &&
                        (value ?? '').trim().isNotEmpty) {
                      AnalyticsService.logSongSearch();
                    }
                    ref
                        .read(songsFilterSortProvider.notifier)
                        .setFilterText(value ?? '');
                    _filterController.text = value ?? '';
                  },
                ),
              ),
              PopupMenuButton<VoidCallback>(
                tooltip: 'Library actions',
                onSelected: (action) => action(),
                itemBuilder: (context) => [
                  PopupMenuItem<VoidCallback>(
                    value: () => context.pushNamed('canonical-browse'),
                    child: const Text('Browse catalog'),
                  ),
                  PopupMenuItem<VoidCallback>(
                    enabled: songs.isNotEmpty,
                    value: songs.isNotEmpty
                        ? () async => context.pushNamed('song-duplicates')
                        : null,
                    child: const Text('Find duplicates'),
                  ),
                  PopupMenuItem<VoidCallback>(
                    value: pasteSongList,
                    child: const Text('Paste a list'),
                  ),
                  if (canEdit && songs.isNotEmpty)
                    PopupMenuItem<VoidCallback>(
                      value: () => setState(() => _selected = {}),
                      child: const Text('Select songs'),
                    ),
                  PopupMenuItem<VoidCallback>(
                    value: _handleImport,
                    child: const Text('Import songs'),
                  ),
                  PopupMenuItem<VoidCallback>(
                    enabled: songs.isNotEmpty,
                    value: songs.isNotEmpty
                        ? () => _handleExport(List<Song>.from(songs))
                        : null,
                    child: const Text('Export songs'),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Tag cloud filter
        if (songs.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MonoPulseSpacing.lg,
              vertical: MonoPulseSpacing.sm,
            ),
            child: _buildTagCloud(songs),
          ),

        // Filter button
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MonoPulseSpacing.lg,
            vertical: MonoPulseSpacing.sm,
          ),
          child: Row(
            children: [
              // Active filters join this row and scroll sideways, so switching
              // one on never adds a row (S1/S5).
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: MonoPulseSpacing.sm,
                    children: [
                      Text(
                        'Filters:',
                        style: MonoPulseTypography.bodyMedium.copyWith(
                          fontWeight: MonoPulseTypography.semibold,
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _showFilterOptions,
                        icon: const Icon(Icons.filter_list, size: 18),
                        label: const Text('Key / BPM'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: MonoPulseSpacing.md,
                            vertical: MonoPulseSpacing.sm,
                          ),
                        ),
                      ),
                      if (state.keyFilter != null)
                        Chip(
                          label: Text('Key: ${state.keyFilter}'),
                          onDeleted: () => ref
                              .read(songsFilterSortProvider.notifier)
                              .setKeyFilter(null),
                          deleteIcon: const Icon(Icons.close, size: 18),
                        ),
                      if (state.bpmFilter != null)
                        Chip(
                          label: Text('BPM: ${state.bpmFilter}'),
                          onDeleted: () => ref
                              .read(songsFilterSortProvider.notifier)
                              .setBpmFilter(null),
                          deleteIcon: const Icon(Icons.close, size: 18),
                        ),
                      if (state.keyFilter != null || state.bpmFilter != null)
                        TextButton(
                          onPressed: () => ref
                              .read(songsFilterSortProvider.notifier)
                              .clearFilters(),
                          child: const Text('Clear'),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: MonoPulseSpacing.sm),
              StableSlotText(
                '${filteredSongs.length} ${filteredSongs.length == 1 ? 'song' : 'songs'}',
                sample: '${songs.length} songs',
                alignment: Alignment.centerRight,
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: context.mp.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),

        if (_selected case final selected?)
          SongSelectionBar(
            count: selected.length,
            onDone: () => setState(() => _selected = null),
            onAddToBand: editableBands(bands).isEmpty
                ? null
                : () => _addSelectedToBand(filteredSongs, bands),
            onTag: () => _tagSelected(filteredSongs),
            onDelete: () => _deleteSelected(filteredSongs),
          )
        else if (filteredSongs.isNotEmpty)
          const FirstRunHint(
            tips: FirstRunTips.songs,
            padding: EdgeInsets.only(
              left: MonoPulseSpacing.lg,
              right: MonoPulseSpacing.lg,
              bottom: MonoPulseSpacing.sm,
            ),
          ),
        Expanded(
          child: filteredSongs.isEmpty
              ? _buildEmptyState(songs.isEmpty)
              : _buildSongList(
                  songAdapters,
                  bands,
                  state.sortOption == SortOption.manual,
                ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(bool isEmpty) {
    if (isEmpty) {
      return EmptyState.songs(onAdd: () => context.goNamed('add-song'));
    }
    return EmptyState.search(
      query: ref.read(songsFilterSortProvider).filterText,
    );
  }

  Widget _buildTagCloud(List<Song> songs) {
    final state = ref.watch(songsFilterSortProvider);
    final counts = <String, int>{};
    for (final song in songs) {
      for (final tag in song.tags) {
        final lower = tag.toLowerCase();
        counts[lower] = (counts[lower] ?? 0) + 1;
      }
    }
    // Most used first. The picked tag leads when no song has it any more, so
    // that it can still be switched off.
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final picked = state.tagFilter;
    final shown = Map.fromEntries([
      if (picked != null && !counts.containsKey(picked)) MapEntry(picked, 0),
      ...sorted.take(20),
    ]);

    return TagCloudWidget(
      tagCounts: shown,
      maxTags: shown.length,
      selectedTag: picked,
      onTagSelected: (tag) {
        ref.read(songsFilterSortProvider.notifier).setTagFilter(tag);
      },
    );
  }

  Widget _buildSongList(
    List<SongItemAdapter> songAdapters,
    List<Band> bands,
    bool enableReorder,
  ) {
    return UnifiedItemList<SongItemAdapter>(
      items: songAdapters,
      padding: const EdgeInsets.only(
        bottom: MonoPulseSpacing.fabClearance,
      ), // clear the FAB (F-004)
      enableReorder: enableReorder,
      onReorder: _handleReorder,
      onDelete: _deleteSongByIndex,
      onEdit: _navigateToEditByIndex,
      additionalActionsBuilder: (index) => buildSongActions(
        songAdapters[index].song,
        bands: bands,
        onDelete: songAdapters[index].onDelete,
      ),
      selectedIds: _selected,
      onToggleSelected: (index) => setState(() {
        final id = songAdapters[index].id;
        if (!_selected!.remove(id)) _selected!.add(id);
      }),
    );
  }

  /// Logs `filter_zero_results` once per distinct key/BPM filter value that
  /// produces an empty result set (not on every rebuild, and not for a plain
  /// search-text miss — the audit scoped this to the key/BPM filters).
  void _maybeLogFilterZeroResults(
    List<Song> songs,
    List<Song> filteredSongs,
    SongsFilterSortState state,
  ) {
    if (songs.isEmpty || filteredSongs.isNotEmpty) {
      _loggedZeroResultsKey = null;
      return;
    }
    String? filterType;
    String? value;
    if (state.keyFilter != null && state.keyFilter!.isNotEmpty) {
      filterType = 'key';
      value = state.keyFilter!;
    } else if (state.bpmFilter != null) {
      filterType = 'bpm';
      value = state.bpmFilter.toString();
    }
    if (filterType == null || value == null) {
      _loggedZeroResultsKey = null;
      return;
    }
    final key = '$filterType:$value';
    if (_loggedZeroResultsKey == key) return;
    _loggedZeroResultsKey = key;
    AnalyticsService.logFilterZeroResults(filterType: filterType, value: value);
  }

  /// Open the Song Page (Sheet · Edit · Lab).
  void _navigateToEdit(Song song) {
    if (ref.read(songsFilterSortProvider).filterText.trim().isNotEmpty) {
      AnalyticsService.logSearchSongOpen();
    }
    context.pushNamed('song', pathParameters: {'id': song.id}, extra: song);
  }

  /// Navigate to edit song screen by index.
  void _navigateToEditByIndex(int index) {
    final songs = ref.read(songsProvider).value ?? [];
    final filteredSongs = _filterAndSortSongs(songs);
    if (index >= 0 && index < filteredSongs.length) {
      _navigateToEdit(filteredSongs[index]);
    }
  }

  /// Delete song with confirmation.
  Future<void> _deleteSong(Song song) async {
    final confirmed = await ConfirmationDialog.showDeleteDialog(
      context,
      title: 'Delete Song',
      message: 'Are you sure you want to delete "${song.title}"?',
    );

    if (!confirmed) return;

    final userAsync = ref.read(currentUserProvider);
    final user = userAsync.value;
    if (user == null) return;

    try {
      final repo = ref.read(songRepositoryProvider);
      await awaitServerAck(repo.deleteSong(song.id, uid: user.uid));
      if (!mounted) return;
      showAppSnackBar(
        context,
        'Song "${song.title}" deleted',
        actionLabel: 'Undo',
        analyticsAction: 'song_delete',
        // Writing the song back under the same id restores it: its lab,
        // comments and setlist entries reference the id and are left intact.
        onAction: () => unawaited(
          awaitServerAck(repo.saveSong(song, uid: user.uid)).then<void>(
            (_) {},
            onError: (Object e, StackTrace stack) => showGlobalSnackBar(
              userMessage(
                e,
                what: 'Could not restore "${song.title}".',
                stackTrace: stack,
              ),
              error: true,
            ),
          ),
        ),
      );
    } catch (e, stackTrace) {
      _handleStreamError(e, stackTrace);
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(
          e,
          what: 'Could not delete the song.',
          stackTrace: stackTrace,
        ),
      );
    }
  }

  /// Delete song by index.
  void _deleteSongByIndex(int index) {
    final songs = ref.read(songsProvider).value ?? [];
    final filteredSongs = _filterAndSortSongs(songs);
    if (index >= 0 && index < filteredSongs.length) {
      _deleteSong(filteredSongs[index]);
    }
  }

  Future<void> _loadManualOrder(String uid) async {
    _manualOrderUid = uid;
    _manualOrder = null;
    try {
      final saved = (await SharedPreferences.getInstance()).getStringList(
        _manualOrderKey,
      );
      // A drag made while loading wins.
      if (mounted && _manualOrderUid == uid) {
        setState(() => _manualOrder ??= saved);
      }
    } catch (_) {
      // No storage: the order lasts as long as the screen.
    }
  }

  /// [oldIndex] and [newIndex] count the listed songs; the order holds all.
  void _handleReorder(int oldIndex, int newIndex) {
    final songs = ref.read(songsProvider).value;
    if (songs == null) return;
    final visible = _filterAndSortSongs(songs);
    if (oldIndex < 0 || oldIndex >= visible.length) return;
    if (newIndex < 0 || newIndex >= visible.length) return;
    final known = {...?_manualOrder};
    final order = [
      ...?_manualOrder,
      for (final song in songs)
        if (!known.contains(song.id)) song.id,
    ];
    final moved = visible[oldIndex].id;
    final to = order.indexOf(visible[newIndex].id);
    order
      ..remove(moved)
      ..insert(to, moved);
    setState(() => _manualOrder = order);
    unawaited(_saveManualOrder(order));
  }

  // ── Multi-select (UX audit P3-11) ────────────────────────────────────────
  // Kept at the end of the file: design specs anchor to line numbers above.

  /// Ids picked in selection mode; null when not selecting.
  Set<String>? _selected;

  List<Song> _pickedFrom(List<Song> visible) => [
    for (final song in visible)
      if (_selected!.contains(song.id)) song,
  ];

  Future<void> _addSelectedToBand(List<Song> visible, List<Band> bands) async {
    await pickBandAndAddAll(_pickedFrom(visible), bands);
    if (mounted) setState(() => _selected = null);
  }

  Future<void> _tagSelected(List<Song> visible) async {
    final picked = _pickedFrom(visible);
    final user = ref.read(currentUserProvider).value;
    if (picked.isEmpty || user == null) return;
    final result = await TagInputDialog.show(
      context,
      title: 'Add tags to ${picked.length} songs',
      hintText: 'Add a tag',
    );
    if (result == null || result.isEmpty) return;
    final added = SongTags.normalizeAll(result);
    final repo = ref.read(songRepositoryProvider);
    final targets = [
      for (final song in picked)
        if (!song.tags.toSet().containsAll(added)) song,
    ];
    final errors = <String>[];
    // All at once: without a connection each one waits for a timeout.
    final waiting = await Future.wait([
      for (final song in targets)
        repo
            .updateSongFields(song.id, addTags: added, uid: user.uid)
            .catchError((Object e, StackTrace stackTrace) {
              errors.add(
                ApiError.fromException(e, stackTrace: stackTrace).message,
              );
              return false;
            }),
    ]);
    if (!mounted) return;
    if (errors.isNotEmpty && errors.length == targets.length) {
      showAppSnackBar(context, errors.first);
      return;
    }
    setState(() => _selected = null);
    final tagged = picked.length - errors.length;
    showAppSnackBar(
      context,
      errors.isNotEmpty
          ? 'Tagged $tagged of ${picked.length} songs'
                '${waiting.contains(true) ? savedOnPhone : ''}'
          : waiting.contains(true)
          ? "No connection. The tags will be saved online when you're back."
          : 'Tagged $tagged songs',
    );
  }

  Future<void> _deleteSelected(List<Song> visible) async {
    final picked = _pickedFrom(visible);
    final user = ref.read(currentUserProvider).value;
    if (picked.isEmpty || user == null) return;
    final confirmed = await ConfirmationDialog.showDeleteDialog(
      context,
      title: 'Delete ${picked.length} songs',
      message: 'Delete ${picked.length} songs from your library?',
    );
    if (!confirmed) return;
    final repo = ref.read(songRepositoryProvider);
    var queued = false;
    Object? refused;
    Future<Song?> delete(Song song) async {
      try {
        final ack = await awaitOneOfMany(
          repo.deleteSong(song.id, uid: user.uid),
          what: 'Could not delete "${song.title}".',
        );
        if (ack == WriteAck.queued) queued = true;
        return song;
      } catch (e) {
        refused = e;
        return null;
      }
    }

    // All at once: without a connection each one waits.
    final deleted = (await Future.wait([
      for (final song in picked) delete(song),
    ])).nonNulls.toList();
    if (!mounted) return;
    if (deleted.isEmpty) {
      showAppSnackBar(
        context,
        userMessage(refused!, what: 'Could not delete the songs.'),
      );
      return;
    }
    setState(() => _selected = null);
    showAppSnackBar(
      context,
      '${deleted.length == picked.length ? '' : '${deleted.length} of '}'
      '${picked.length} songs deleted${queued ? savedOnPhone : ''}',
      actionLabel: 'Undo',
      analyticsAction: 'song_delete_batch',
      // Same restore as a single delete: write each song back by id.
      onAction: () => unawaited(
        awaitServerAck(
          allWrites([
            for (final song in deleted) repo.saveSong(song, uid: user.uid),
          ]),
        ).then<void>(
          (_) {},
          onError: (Object e, StackTrace stack) => showGlobalSnackBar(
            userMessage(
              e,
              what: 'Could not restore the songs.',
              stackTrace: stack,
            ),
            error: true,
          ),
        ),
      ),
    );
  }
}
