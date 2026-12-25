import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../models/setlist.dart';
import '../../models/song.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/data/manual_order_store.dart';
import '../../providers/data/metronome_provider.dart';
import '../../providers/permissions_provider.dart';
import '../../services/export/pdf_service.dart';
import '../../services/export/setlist_export_sheet.dart';
import '../../services/export/setlist_share.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/error_banner.dart' show ErrorBanner, ErrorBannerStyle;
import '../../widgets/fab_variants.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/standard_screen_scaffold.dart';
import '../../widgets/unified_item/adapters/setlist_item_adapter.dart';
import '../../widgets/unified_item/setlist_card_actions.dart';
import '../../widgets/unified_item/unified_filter_sort_widget.dart';
import '../../widgets/unified_item/unified_item_list.dart';
import 'event_kit_editor_screen.dart';

class SetlistsListScreen extends ConsumerStatefulWidget {
  const SetlistsListScreen({super.key});

  @override
  ConsumerState<SetlistsListScreen> createState() => _SetlistsListScreenState();
}

class _SetlistsListScreenState extends ConsumerState<SetlistsListScreen> {
  String _searchQuery = '';
  SortOption _sortOption = SortOption.manual;
  // Manual order: setlist ids saved on this device (setlist docs carry no
  // order field). Null until loaded or when the user never reordered.
  List<String>? _manualOrder;
  String? _manualOrderKey;

  /// Loads the saved order for the signed-in user once per user.
  void _loadManualOrder(String? uid) {
    if (uid == null) return;
    final key = 'setlists.$uid';
    if (_manualOrderKey == key) return;
    _manualOrderKey = key;
    ManualOrderStore.load(key).then((ids) {
      if (mounted && _manualOrderKey == key) {
        setState(() => _manualOrder = ids);
      }
    });
  }

  List<SetlistItemAdapter> _filterAndSortSetlists(List<Setlist> setlists) {
    // Use manual order if in manual sort mode and we have it
    List<Setlist> setlistsToUse = setlists;
    if (_sortOption == SortOption.manual && _manualOrder != null) {
      setlistsToUse = ManualOrderStore.apply(
        setlists,
        _manualOrder!,
        (s) => s.id,
      );
    }

    // Card count = raw entry count (SetlistItemAdapter.songIdsLength reads
    // setlist.effectiveItems.length directly) — an entry that doesn't
    // resolve against any consumer's song corpus is still an entry, not an
    // undercount.
    var adapters = setlistsToUse.map(SetlistItemAdapter.new).toList();

    if (_searchQuery.trim().isNotEmpty) {
      final query = _searchQuery.toLowerCase().trim();
      adapters = adapters.where((adapter) {
        return adapter.title.toLowerCase().contains(query) ||
            (adapter.subtitle?.toLowerCase().contains(query) ?? false);
      }).toList();
    }

    // Apply sorting (only for non-manual modes)
    if (_sortOption != SortOption.manual) {
      switch (_sortOption) {
        case SortOption.alphabetical:
          adapters.sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          );
        case SortOption.dateAdded:
          adapters.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        case SortOption.dateModified:
          adapters.sort(
            (a, b) => (b.updatedAt ?? DateTime(0)).compareTo(
              a.updatedAt ?? DateTime(0),
            ),
          );
        case SortOption.manual:
          break;
      }
    }

    return adapters;
  }

  void _handleReorder(int oldIndex, int newIndex) {
    final key = _manualOrderKey;
    if (key == null) return;
    final all = ref.read(setlistsProvider).value ?? const <Setlist>[];
    final full = [
      for (final s
          in _manualOrder == null
              ? all
              : ManualOrderStore.apply(all, _manualOrder!, (s) => s.id))
        s.id,
    ];
    final visible = [for (final a in _filterAndSortSetlists(all)) a.setlist.id];
    final next = ManualOrderStore.moveVisible(
      full,
      visible,
      oldIndex,
      newIndex,
    );
    if (identical(next, full)) return;
    setState(() => _manualOrder = next);
    _saveManualOrder(key, next);
  }

  /// Saved on this device only. It used to re-save every setlist document,
  /// which stored no order at all and could overwrite newer edits.
  Future<void> _saveManualOrder(String key, List<String> ids) =>
      ManualOrderStore.save(key, ids);

  Future<void> _handleDelete(int index) async {
    final adapters = _filterAndSortSetlists(
      ref.read(setlistsProvider).value ?? [],
    );
    if (index >= adapters.length) return;
    final setlist = adapters[index].setlist;
    final user = ref.read(currentUserProvider).value;
    if (user == null) return;
    // A swipe is easy to do by accident, so ask first like every other
    // delete in the app.
    final confirmed = await ConfirmationDialog.showDeleteDialog(
      context,
      title: 'Delete Setlist',
      message: 'Delete "${setlist.name}"?',
    );
    if (!confirmed || !mounted) return;
    await ref.read(firestoreProvider).deleteSetlist(setlist.id, uid: user.uid);

    // Show snackbar with undo action
    if (mounted) {
      showAppSnackBar(
        context,
        'Setlist "${setlist.name}" deleted',
        actionLabel: 'Undo',
        analyticsAction: 'setlist_delete',
        onAction: () async {
          // restoreSetlist, not saveSetlist: a plain save drops the event
          // kit (stage plot, rider, people).
          await ref
              .read(firestoreProvider)
              .restoreSetlist(setlist, uid: user.uid);
        },
      );
    }
  }

  void _handleTap(int index) {
    final adapters = _filterAndSortSetlists(
      ref.read(setlistsProvider).value ?? [],
    );
    if (index >= adapters.length) return;
    final setlist = adapters[index].setlist;
    // Open the read-only view on tap (P1-7): editing is a deliberate,
    // separate step from the view screen's Edit action, not one tap away.
    context.pushNamed(
      'setlist-view',
      pathParameters: {'id': setlist.id},
      extra: setlist,
    );
  }

  void _handleEdit(int index) {
    final adapters = _filterAndSortSetlists(
      ref.read(setlistsProvider).value ?? [],
    );
    if (index >= adapters.length) return;
    final setlist = adapters[index].setlist;
    context.pushNamed(
      'edit-setlist',
      pathParameters: {'id': setlist.id},
      extra: setlist,
    );
  }

  @override
  Widget build(BuildContext context) {
    final setlistsAsync = ref.watch(setlistsProvider);
    _loadManualOrder(ref.watch(currentUserProvider).value?.uid);
    // Not used for the card count anymore (that's the raw entry count now —
    // see _filterAndSortSetlists) — kept watched so the row actions
    // (metronome/share/PDF export via _songsForSetlist) read from a warm
    // provider instead of a cold autoDispose read (#80).
    ref.watch(songsProvider);
    final canEdit = ref.watch(
      canEditProvider,
    ); // false for the shared demo account

    return StandardScreenScaffold(
      title: 'Setlists',
      showBackButton: false, // Hide back button for main tabs
      floatingActionButton: canEdit
          ? SingleFab(
              icon: Icons.add,
              onPressed: () => context.goNamed('create-setlist'),
              heroTag: 'setlists_fab',
              tooltip: 'Create Setlist',
            )
          : null,
      body: _buildBody(setlistsAsync),
    );
  }

  Widget _buildBody(AsyncValue<List<Setlist>> setlistsAsync) {
    return setlistsAsync.when(
      data: _buildContent,
      loading: () => const LoadingIndicator(),
      error: (e, stack) => Center(
        child: ErrorBanner(
          message: userMessage(
            e,
            what: 'Could not load setlists.',
            stackTrace: stack,
          ),
          onRetry: () => ref.invalidate(setlistsProvider),
          showRetry: true,
          style: ErrorBannerStyle.card,
        ),
      ),
    );
  }

  Widget _buildContent(List<Setlist> setlists) {
    final filteredSetlists = _filterAndSortSetlists(setlists);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg),
          child: UnifiedFilterSortWidget(
            currentSort: _sortOption,
            hintText: 'Search setlists...',
            onSortChanged: (option) {
              if (option != null) setState(() => _sortOption = option);
            },
            filterText: _searchQuery.isEmpty ? null : _searchQuery,
            onFilterChanged: (value) =>
                setState(() => _searchQuery = value ?? ''),
          ),
        ),
        _guestEvents(),
        Expanded(
          child: filteredSetlists.isEmpty
              ? _buildEmptyState(setlists.isEmpty)
              : _buildSetlistList(filteredSetlists),
        ),
      ],
    );
  }

  /// Events this user was invited to as a guest — not theirs, not their band's.
  ///
  /// Without this the invitation is invisible: a guest cannot list a band's
  /// setlists and has no way to know which band the event even belongs to.
  /// Renders nothing at all when there are none, so it costs regular users no
  /// screen space.
  Widget _guestEvents() {
    final events = ref.watch(guestEventsProvider).value ?? const <Setlist>[];
    if (events.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MonoPulseSpacing.lg,
        0,
        MonoPulseSpacing.lg,
        MonoPulseSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'GUEST APPEARANCES',
            style: MonoPulseTypography.labelSmall.copyWith(
              color: MonoPulseColors.accentOrange,
            ),
          ),
          for (final event in events)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_available_outlined),
              title: Text(event.name),
              subtitle: Text(
                [
                  if (event.eventDateTime != null)
                    DateFormat.yMMMd(Localizations.localeOf(context).toString())
                        .format(event.eventDateTime!),
                  if (event.eventLocation != null) event.eventLocation!,
                ].join(' · '),
              ),
              onTap: () => event.bandId.isNotEmpty
                  ? context.pushNamed(
                      'band-setlist-view',
                      pathParameters: {
                        'id': event.bandId,
                        'setlistId': event.id,
                      },
                      extra: event,
                    )
                  : context.pushNamed(
                      'event-share',
                      queryParameters: {
                        'ownerUid': ?event.ownerUid,
                        'setlistId': event.id,
                      },
                    ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(bool isEmpty) {
    if (isEmpty) {
      return EmptyState.setlists(
        onCreate: () => context.goNamed('create-setlist'),
      );
    }
    return EmptyState.search(query: _searchQuery);
  }

  Widget _buildSetlistList(List<SetlistItemAdapter> adapters) {
    final canEdit = ref.watch(canEditProvider); // demo account is read-only
    final quick = ref.watch(setlistQuickActionProvider);
    final canReorder = canEdit && _sortOption == SortOption.manual;
    return UnifiedItemList<SetlistItemAdapter>(
      items: adapters,
      padding: const EdgeInsets.only(
        bottom: MonoPulseSpacing.fabClearance,
      ), // clear the FAB (F-004)
      enableReorder: canReorder,
      onReorder: canReorder ? _handleReorder : null,
      onDelete: canEdit ? _handleDelete : null,
      onTap: _handleTap,
      onEdit: canEdit ? _handleEdit : null,
      additionalActionsBuilder: (index) {
        final setlist = adapters[index].setlist;
        return buildSetlistActions(
          quick: quick,
          canEdit: canEdit,
          setlistName: setlist.name,
          onMetronome: () => _openInMetronome(setlist),
          onEdit: () => _handleEdit(index),
          onEventKit: () => _openEventKit(setlist),
          onShare: () => _shareSetlist(setlist),
          onCopyLinks: () => _copyLinks(setlist),
          onExportPdf: () => _exportPdf(setlist),
          onPickQuickAction: () => showSetlistQuickActionPicker(context, ref),
        );
      },
    );
  }

  /// Awaits the first emission instead of a one-shot `.value` read — a cold
  /// read on this screen resolved 0 songs → blank PDF/share/metronome (#80).
  Future<List<Song>> _songsForSetlist(Setlist setlist) async {
    final allSongs = await ref.read(songsProvider.future);
    return allSongs.where((s) => setlist.songIds.contains(s.id)).toList();
  }

  void _openEventKit(Setlist setlist) {
    // Personal setlist → bandId null. rootNavigator so the editor's bar doesn't
    // stack under the shell bar.
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => EventKitEditorScreen(setlist: setlist),
      ),
    );
  }

  Future<void> _openInMetronome(Setlist setlist) async {
    final songs = await _songsForSetlist(setlist);
    if (!mounted) return;
    final loaded = ref
        .read(metronomeProvider.notifier)
        .loadSetlistQueue(setlist, availableSongs: songs);
    if (!loaded) {
      showAppSnackBar(
        context,
        'This setlist is empty or has unavailable songs.',
      );
      return;
    }
    await context.pushNamed('metronome');
  }

  Future<void> _shareSetlist(Setlist setlist) async {
    final songs = await _songsForSetlist(setlist);
    if (!mounted) return;
    shareSetlistLinks(context, setlist, songs);
  }

  Future<void> _copyLinks(Setlist setlist) async {
    final songs = await _songsForSetlist(setlist);
    if (!mounted) return;
    await copySetlistLinks(context, setlist, songs);
  }

  Future<void> _exportPdf(Setlist setlist) async {
    final choice = await pickSetlistPdfExport(context, setlist);
    if (choice == null) return;
    final setlistSongs = await _songsForSetlist(setlist);
    try {
      await PdfService.exportSetlist(
        setlist,
        setlistSongs,
        layout: choice.layout,
        performerId: choice.performerId,
      );
    } catch (e, stack) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(e, what: 'Could not export the PDF.', stackTrace: stack),
      );
    }
  }
}
