import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../models/api_error.dart';
import '../../models/band.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/data/manual_order_store.dart';
import '../../providers/permissions_provider.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/error_banner.dart' show ErrorBanner, ErrorBannerStyle;
import '../../widgets/fab_variants.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/standard_screen_scaffold.dart';
import '../../widgets/unified_item/adapters/band_item_adapter.dart';
import '../../widgets/unified_item/unified_filter_sort_widget.dart';
import '../../widgets/unified_item/unified_item_list.dart';
import '../../widgets/unified_item/unified_item_model.dart';

/// Screen for displaying the user's bands with search, filter, sort,
/// swipe-to-delete, and drag-and-drop reordering.
class MyBandsScreen extends ConsumerStatefulWidget {
  const MyBandsScreen({super.key});

  @override
  ConsumerState<MyBandsScreen> createState() => _MyBandsScreenState();
}

class _MyBandsScreenState extends ConsumerState<MyBandsScreen> {
  String _searchQuery = '';
  SortOption _sortOption = SortOption.manual;

  // Manual order: band ids saved on this device. Null until loaded or when the
  // user never reordered.
  List<String>? _manualOrder;
  String? _manualOrderKey;

  /// Loads the saved order for the signed-in user once per user.
  void _loadManualOrder(String? uid) {
    if (uid == null) return;
    final key = 'bands.$uid';
    if (_manualOrderKey == key) return;
    _manualOrderKey = key;
    _manualOrder = null;
    ManualOrderStore.load(key).then((ids) {
      if (mounted && _manualOrderKey == key) {
        setState(() => _manualOrder = ids);
      }
    });
  }

  /// [bands] in the saved order; new ones first, left ones are gone.
  List<Band> _orderedBands(List<Band> bands) => _manualOrder == null
      ? bands
      : ManualOrderStore.apply(bands, _manualOrder!, (b) => b.id);

  List<BandItemAdapter> _filterAndSortBands(List<Band> bands) {
    // Apply manual order if in manual sort mode
    final bandsToUse = _sortOption == SortOption.manual
        ? _orderedBands(bands)
        : bands;

    // Convert bands to adapters
    var adapters = bandsToUse.map(BandItemAdapter.new).toList();

    // Apply search filter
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
          // Band model doesn't have updatedAt, fallback to createdAt
          adapters.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        case SortOption.manual:
          break; // Already handled above
      }
    }

    return adapters;
  }

  /// Handle band reordering (manual sort mode).
  void _handleReorder(int oldIndex, int newIndex) {
    final key = _manualOrderKey;
    final bands = ref.read(bandsProvider).value;
    if (key == null || bands == null || _sortOption != SortOption.manual) {
      return;
    }
    final full = [for (final b in _orderedBands(bands)) b.id];
    final visible = [for (final a in _filterAndSortBands(bands)) a.band.id];
    final next = ManualOrderStore.moveVisible(
      full,
      visible,
      oldIndex,
      newIndex,
    );
    if (identical(next, full)) return;
    setState(() => _manualOrder = next);
    unawaited(ManualOrderStore.save(key, next));
  }

  /// Handle band deletion with confirmation.
  Future<bool> _handleDelete(int index) async {
    if (ref.read(isDemoUserProvider)) return false;
    final bands = ref.read(bandsProvider).value;
    if (bands == null) return false;
    // Resolve via the same filtered/sorted list the UI shows, not the raw list.
    final adapters = _filterAndSortBands(bands);
    if (index >= adapters.length) return false;

    final band = adapters[index].band;
    final confirmed = await ConfirmationDialog.showDeleteDialog(
      context,
      title: 'Leave Band',
      message: 'Are you sure you want to leave this band?',
      confirmLabel: 'Leave',
    );

    if (confirmed && !ref.read(isDemoUserProvider)) {
      final userAsync = ref.read(currentUserProvider);
      final user = userAsync.value;
      if (user != null) {
        try {
          // Leaving is server-authoritative: updateBandMember rewrites the
          // band's memberUids and deletes the personal band ref atomically, so
          // the bands stream (which watches global memberUids) updates the list
          // and home count in lockstep. A direct client write to the global
          // band doc is admin-gated and would be denied for ordinary members.
          await ref
              .read(bandFunctionServiceProvider)
              .removeMember(bandId: band.id, targetUid: user.uid);

          if (mounted) {
            showAppSnackBar(context, 'Successfully left the band');
          }
          return true;
        } on ApiError catch (e) {
          if (mounted) {
            showAppSnackBar(context, e.message);
          }
          return false; // Don't dismiss on error
        } catch (e, stackTrace) {
          final error = ApiError.fromException(e, stackTrace: stackTrace);
          if (mounted) {
            showAppSnackBar(context, error.message);
          }
          return false; // Don't dismiss on error
        }
      }
    }
    return confirmed && !ref.read(isDemoUserProvider);
  }

  /// Handle band edit - navigate to edit screen. Saving the band doc is
  /// admin-only per Firestore rules, so non-admins are stopped here instead
  /// of at a failing save.
  void _handleEdit(int index) {
    final bands = ref.read(bandsProvider).value;
    if (bands == null) return;
    final adapters = _filterAndSortBands(bands);
    if (index >= adapters.length) return;

    final band = adapters[index].band;
    if (!ref.read(isBandAdminProvider(band.id))) {
      showAppSnackBar(context, 'Only band admins can edit the band');
      return;
    }
    context.pushNamed(
      'edit-band',
      pathParameters: {'id': band.id},
      extra: band,
    );
  }

  /// Handle band tap - navigate to the band screen.
  void _handleTap(int index) {
    final bands = ref.read(bandsProvider).value;
    if (bands == null) return;
    final adapters = _filterAndSortBands(bands);
    if (index >= adapters.length) return;

    final band = adapters[index].band;
    context.goNamed('the-band', pathParameters: {'id': band.id}, extra: band);
  }

  @override
  Widget build(BuildContext context) {
    final bandsAsync = ref.watch(bandsProvider);
    _loadManualOrder(ref.watch(currentUserProvider).value?.uid);

    return StandardScreenScaffold(
      title: 'My Bands',
      showBackButton: false, // Hide back button for main tabs
      floatingActionButton: SingleFab(
        icon: Icons.add,
        tooltip: 'Create band',
        heroTag: 'bands_fab',
        onPressed: () => context.goNamed('create-band'),
      ),
      body: _buildBody(bandsAsync),
    );
  }

  Widget _buildBody(AsyncValue<List<Band>> bandsAsync) {
    if (bandsAsync.hasFailed) {
      return _buildErrorState(bandsAsync.error!, bandsAsync.stackTrace);
    }
    return bandsAsync.when(
      data: _buildContent,
      loading: () => const LoadingIndicator(),
      error: _buildErrorState,
    );
  }

  Widget _buildErrorState(Object error, StackTrace? stack) => Center(
    child: Padding(
      padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
      child: ErrorBanner(
        message: userMessage(
          error,
          what: 'Could not load your bands.',
          stackTrace: stack,
        ),
        onRetry: () => reloadList(ref, bandsProvider),
        showRetry: true,
        style: ErrorBannerStyle.card,
      ),
    ),
  );

  Widget _buildContent(List<Band> bands) {
    final filteredBands = _filterAndSortBands(bands);

    return Column(
      children: [
        if (bands.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: MonoPulseSpacing.lg),
            child: CustomButton(
              icon: Icons.group_add_outlined,
              label: 'Join band',
              onPressed: () => context.pushNamed('join-band'),
              variant: ButtonVariant.outline,
            ),
          ),
        // Unified filter/sort widget
        Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg),
          child: UnifiedFilterSortWidget(
            currentSort: _sortOption,
            hintText: 'Search bands...',
            onSortChanged: (option) {
              if (option != null) {
                setState(() => _sortOption = option);
              }
            },
            filterText: _searchQuery.isEmpty ? null : _searchQuery,
            onFilterChanged: (value) =>
                setState(() => _searchQuery = value ?? ''),
          ),
        ),
        Expanded(
          child: filteredBands.isEmpty
              ? _buildEmptyState(bands.isEmpty)
              : Padding(
                  padding: const EdgeInsets.only(
                    bottom: 56 + MonoPulseSpacing.lg,
                  ),
                  child: _buildBandList(filteredBands),
                ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(bool isEmpty) {
    if (isEmpty) {
      return EmptyState.bands(
        onCreate: () => context.goNamed('create-band'),
        onJoin: () => context.pushNamed('join-band'),
      );
    }
    return EmptyState.search(query: _searchQuery);
  }

  Widget _buildBandList(List<BandItemAdapter> adapters) {
    // Computed here, not inside additionalActionsBuilder: that builder runs
    // lazily during list layout, outside this widget's build, where ref.watch
    // is invalid. The adapters come from the live bandsProvider stream, so
    // checking their adminUids matches isBandAdminProvider.
    final appUser = ref.read(appUserProvider).value;
    final isDemo = ref.watch(isDemoUserProvider);
    bool isAdminOf(Band band) =>
        !isDemo && appUser != null && band.adminUids.contains(appUser.uid);
    return UnifiedItemList<BandItemAdapter>(
      items: adapters,
      padding: const EdgeInsets.only(
        bottom: MonoPulseSpacing.fabClearance,
      ), // clear the FAB (F-004)
      enableReorder: _sortOption == SortOption.manual,
      onReorder: _sortOption == SortOption.manual ? _handleReorder : null,
      onDelete: isDemo ? null : _handleDelete,
      onEdit: _handleEdit,
      onTap: _handleTap,
      additionalActionsBuilder: (index) {
        if (index >= adapters.length) return [];
        final adapter = adapters[index];
        return [
          // View Band Songs button - using inline action
          _ViewSongsAction(band: adapter.band, onNavigate: _handleViewSongs),
          // Overflow menu for parity with Songs/Setlists (UX audit F-008) —
          // makes Edit/Delete discoverable, not just tap/swipe.
          OverflowMenuAction(
            tooltip: 'More actions for ${adapter.band.name}',
            entries: [
              // Band-doc edits are admin-only per rules; hide the entry for
              // everyone else. "Delete" = leave band and is open to any
              // member (server-authoritative removeMember).
              if (isAdminOf(adapter.band))
                ('Edit band', Icons.edit, () => _handleEdit(index)),
              if (!isDemo)
                ('Delete', Icons.delete, () => unawaited(_handleDelete(index))),
            ],
          ),
        ];
      },
    );
  }

  /// Handle view band songs
  void _handleViewSongs(Band band) {
    context.pushNamed(
      'band-songs',
      pathParameters: {'id': band.id},
      extra: band,
    );
  }
}

/// Action class for View Songs button
class _ViewSongsAction implements UnifiedItemAction {
  _ViewSongsAction({required this.band, required this.onNavigate});
  final Band band;
  final void Function(Band) onNavigate;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.music_note, size: 20),
      onPressed: () => onNavigate(band),
      tooltip: 'View songs for ${band.name}',
    );
  }
}
