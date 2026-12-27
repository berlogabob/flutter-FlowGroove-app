import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../models/api_error.dart';
import '../../models/band.dart';
import '../../models/song.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/confirmed_write.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_menu_sheet.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/custom_text_field.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/menu_items_scope.dart';
import '../../widgets/unified_item/adapters/song_item_adapter.dart';
import '../../widgets/unified_item/song_card_actions.dart';
import '../../widgets/unified_item/unified_item_list.dart';
import '../songs/components/csv_import_export/song_export_dialog.dart';

/// Screen for displaying a band's shared songs.
///
/// This screen shows all songs that have been shared to the band's
/// song bank, with filtering by contributor and attribution badges.
class BandSongsScreen extends ConsumerStatefulWidget {
  const BandSongsScreen({required this.band, super.key});

  /// The band whose songs to display.
  final Band band;

  @override
  ConsumerState<BandSongsScreen> createState() => _BandSongsScreenState();
}

class _BandSongsScreenState extends ConsumerState<BandSongsScreen>
    with SongCardActions {
  String _searchQuery = '';
  String? _filterContributor;

  @override
  String get songActionsBandId => widget.band.id;

  // Permissions come from canEditBandProvider/isBandAdminProvider (the
  // adminUids/editorUids arrays Firestore rules read) — never from the
  // widget.band.members snapshot, which can be stale or role-drifted.

  /// Filter songs based on search query and contributor filter.
  List<Song> _filterSongs(List<Song> songs) {
    var filtered = songs;

    // Apply search filter
    if (_searchQuery.trim().isNotEmpty) {
      final query = _searchQuery.toLowerCase().trim();
      filtered = filtered.where((song) {
        final titleMatch = song.title.toLowerCase().contains(query);
        final artistMatch = song.artist.toLowerCase().contains(query);
        final tagsMatch = song.tags.any(
          (tag) => tag.toLowerCase().contains(query),
        );
        return titleMatch || artistMatch || tagsMatch;
      }).toList();
    }

    // Apply contributor filter
    if (_filterContributor != null) {
      filtered = filtered.where((song) {
        return song.contributedBy == _filterContributor;
      }).toList();
    }

    return filtered;
  }

  /// Get unique contributors from the songs.
  List<String> _getContributors(List<Song> songs) {
    final contributors = songs
        .where((s) => s.contributedBy != null)
        .map((s) => s.contributedBy!)
        .toSet()
        .toList();
    contributors.sort();
    return contributors;
  }

  @override
  Widget build(BuildContext context) {
    final songsAsync = ref.watch(bandSongsProvider(widget.band.id));
    final canEdit = ref.watch(canEditBandProvider(widget.band.id));
    final isAdmin = ref.watch(isBandAdminProvider(widget.band.id));

    // Pushed branch child: title + actions are published for the shell's
    // bottom bar ([← Back] [title] [⋮ Menu]); there is no top app bar. The
    // "clear filter" action (previously an AppBar icon) moved into the Menu
    // sheet.
    return MenuScopePublisher(
      data: MenuScopeData(
        title: '${widget.band.name} Songs',
        items: [
          if (_filterContributor != null)
            AppMenuItem(
              icon: Icons.filter_alt_off,
              label: 'Clear filter',
              onTap: () {
                setState(() {
                  _filterContributor = null;
                });
              },
            ),
          if (canEdit) ...[
            AppMenuItem(
              icon: Icons.content_paste,
              label: 'Paste a list',
              onTap: pasteSongList,
            ),
            // CSV import needs a band-aware merge; only export is shared.
            AppMenuItem(
              icon: Icons.download,
              label: 'Export songs',
              onTap: () => _exportCsv(songsAsync.value ?? const <Song>[]),
            ),
          ],
        ],
      ),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: songsAsync.when(
            data: (songs) =>
                _buildContent(context, ref, songs, canEdit, isAdmin),
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, stack) => Center(
              child: Text(
                userMessage(
                  e,
                  what: 'Could not load songs.',
                  stackTrace: stack,
                ),
              ),
            ),
          ),
        ),
        floatingActionButton: canEdit
            ? FloatingActionButton(
                heroTag: 'band_songs_fab',
                onPressed: () => _addSongToBand(context, ref),
                tooltip: 'Add song',
                child: const Icon(Icons.add),
              )
            : null,
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    WidgetRef ref,
    List<Song> songs,
    bool canEdit,
    bool isAdmin,
  ) {
    final filteredSongs = _filterSongs(songs);
    final contributors = _getContributors(songs);

    return Column(
      children: [
        // Search and filter section
        _buildSearchAndFilter(context, contributors),
        // Songs list
        Expanded(
          child: filteredSongs.isEmpty
              ? _buildEmptyState(songs.isEmpty, canEdit)
              : UnifiedItemList<SongItemAdapter>(
                  items: [
                    for (final song in filteredSongs) SongItemAdapter(song),
                  ],
                  // Non-editors still get a working card: tap opens the Song
                  // Page read view instead of falling through to a null
                  // onEdit (the "tap does nothing" bug).
                  onTap: (index) => _openSong(context, filteredSongs[index]),
                  onEdit: canEdit
                      ? (index) => _openSong(context, filteredSongs[index])
                      : null,
                  // Rules allow band-song delete for admins only — offering
                  // it to editors just produces permission-denied.
                  onDelete: isAdmin
                      ? (index) => _removeFromBand(filteredSongs[index])
                      : null,
                  additionalActionsBuilder: (index) =>
                      buildSongActions(filteredSongs[index], bands: const []),
                ),
        ),
      ],
    );
  }

  Widget _buildSearchAndFilter(
    BuildContext context,
    List<String> contributors,
  ) {
    return Column(
      children: [
        // Search field
        Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg),
          child: CustomTextField(
            hint: 'Search songs...',
            prefixIcon: Icons.search,
            onChanged: (value) => setState(() => _searchQuery = value),
          ),
        ),
        // Contributor filter chips
        if (contributors.isNotEmpty)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: MonoPulseSpacing.lg,
              ),
              children: [
                FilterChip(
                  label: const Text('All'),
                  selected: _filterContributor == null,
                  onSelected: (selected) {
                    setState(() {
                      _filterContributor = null;
                    });
                  },
                ),
                const SizedBox(width: MonoPulseSpacing.sm),
                ...contributors.map(
                  (contributor) => Padding(
                    padding: const EdgeInsets.only(right: MonoPulseSpacing.sm),
                    child: FilterChip(
                      label: Text(contributor),
                      selected: _filterContributor == contributor,
                      onSelected: (selected) {
                        setState(() {
                          _filterContributor = selected ? contributor : null;
                        });
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (contributors.isNotEmpty)
          const SizedBox(height: MonoPulseSpacing.sm),
      ],
    );
  }

  Widget _buildEmptyState(bool isEmpty, bool canEdit) {
    if (isEmpty) {
      return EmptyState(
        icon: Icons.music_note,
        message: 'No songs yet',
        hint: canEdit
            ? "Add songs to your band's collection"
            : 'No songs have been shared to this band yet',
        actionLabel: canEdit ? 'Add Song' : null,
        onAction: canEdit ? () => _addSongToBand(context, ref) : null,
      );
    }
    return EmptyState.search(query: _searchQuery);
  }

  Future<void> _removeFromBand(Song song) async {
    final confirmed = await ConfirmationDialog.showDeleteDialog(
      context,
      title: 'Remove from Band',
      message: 'Are you sure you want to remove this song from the band?',
      confirmLabel: 'Remove',
    );
    if (!confirmed) return;
    if (!mounted) return;
    // The answer can come after the page is gone, so it is shown globally.
    void failed(Object error, StackTrace? stack) => showGlobalSnackBar(
      userMessage(error, what: 'Could not remove the song.', stackTrace: stack),
      error: true,
    );
    try {
      final ack = await awaitServerAck(
        ref.read(firestoreProvider).deleteBandSong(widget.band.id, song.id),
        onLate: (error, stack) {
          // A late "no connection" only says the removal is still waiting.
          if (error != null && !(error is ApiError && error.isNetwork)) {
            failed(error, stack);
          }
        },
      );
      if (ack == WriteAck.queued) {
        showGlobalSnackBar(
          'Song removed on this phone. It will sync when you are online.',
        );
      }
    } catch (e, stack) {
      failed(e, stack);
    }
  }

  Future<void> _exportCsv(List<Song> songs) async {
    if (songs.isEmpty) {
      showAppSnackBar(context, 'No songs to export');
      return;
    }
    await showSongExportDialog(context, songs);
  }

  void _addSongToBand(BuildContext context, WidgetRef ref) {
    // Open the song form scoped to this band: the bandId makes the save target
    // saveBandSong instead of the user's personal library. Pushed, not go'd, so
    // saving pops back here instead of stranding the user in the Songs tab.
    context.pushNamed('add-song', queryParameters: {'bandId': widget.band.id});
  }

  void _openSong(BuildContext context, Song song) {
    // Open the band copy's Song Page. bandId scopes the live stream and the
    // Edit tab's save target (updateBandSong, not the personal library); the
    // query parameter keeps that scope across a web refresh. Pushed, not
    // go'd, so Back returns here (band sub-routes are flat siblings). The
    // page itself hides the Edit tab for non-editors.
    context.pushNamed(
      'song',
      pathParameters: {'id': song.id},
      queryParameters: {'bandId': widget.band.id},
      extra: {'song': song, 'bandId': widget.band.id},
    );
  }
}
