import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/song.dart';
import '../../models/user_error.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../services/matching/song_cluster.dart';
import '../../services/matching/song_duplicate_detector.dart';
import '../../services/song_library_merge_service.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/confirmed_write.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/menu_items_scope.dart';
import 'song_cluster_merge_screen.dart';

/// Duplicate songs, clustered (#81): similar songs group into one cluster
/// card ("3 versions"), merged in one pass through the field×song matrix —
/// no more pairwise whack-a-mole.
class SongDuplicatesScreen extends ConsumerStatefulWidget {
  const SongDuplicatesScreen({super.key});

  @override
  ConsumerState<SongDuplicatesScreen> createState() =>
      _SongDuplicatesScreenState();
}

class _SongDuplicatesScreenState extends ConsumerState<SongDuplicatesScreen> {
  final _detector = const SongDuplicateDetector();
  bool _includePossible = false;
  bool _merging = false;
  Set<String> _dismissed = {};

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadDismissals);
  }

  SongLibraryMergeService get _service =>
      SongLibraryMergeService(firestore: ref.read(firebaseFirestoreProvider));

  Future<void> _loadDismissals() async {
    // "Try again" stays on screen after this page has closed.
    if (!mounted) return;
    final user = ref.read(firebaseAuthProvider).currentUser;
    if (user == null) return;
    try {
      final dismissed = await _service.loadDismissedPairs(user.uid);
      if (mounted) setState(() => _dismissed = {..._dismissed, ...dismissed});
    } catch (error, stack) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(
          error,
          what: 'Could not load the songs marked "Not duplicates".',
          stackTrace: stack,
        ),
        error: true,
        actionLabel: 'Try again',
        onAction: _loadDismissals,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final songs = ref.watch(songsProvider);
    // Pushed branch child: title is published for the shell's bottom bar
    // ([← Back] [title] [⋮ Menu]); there is no top app bar.
    return MenuScopePublisher(
      data: const MenuScopeData(title: 'Duplicate songs'),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: songs.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, stack) => Center(
              child: Text(
                userMessage(
                  error,
                  what: 'Could not load songs.',
                  stackTrace: stack,
                ),
              ),
            ),
            data: (items) {
              final matches = _detector
                  .findLibraryDuplicates(
                    items,
                    includePossible: _includePossible,
                  )
                  .where((match) => !_dismissed.contains(match.pairKey))
                  .toList();
              final clusters = clusterCandidates(matches);
              return Column(
                children: [
                  SwitchListTile(
                    title: const Text('Include possible matches'),
                    subtitle: const Text(
                      'Shows matches scoring 70-84% and variant conflicts.',
                    ),
                    value: _includePossible,
                    onChanged: (value) =>
                        setState(() => _includePossible = value),
                  ),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: clusters.isEmpty
                              ? const Center(
                                  child: Text('No duplicate songs found.'),
                                )
                              : ListView.builder(
                                  padding: const EdgeInsets.only(
                                    bottom: MonoPulseSpacing.fabClearance,
                                  ),
                                  itemCount: clusters.length,
                                  itemBuilder: (context, index) =>
                                      _clusterCard(clusters[index]),
                                ),
                        ),
                        // Over the list, so nothing moves when it appears.
                        if (_merging)
                          const Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: LinearProgressIndicator(
                              semanticsLabel: 'Merging songs',
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _clusterCard(SongCluster cluster) {
    return Card(
      margin: const EdgeInsets.symmetric(
        horizontal: MonoPulseSpacing.lg,
        vertical: MonoPulseSpacing.xs,
      ),
      child: Padding(
        padding: const EdgeInsets.all(MonoPulseSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${cluster.songs.length} similar songs · '
              '${cluster.maxScore.toStringAsFixed(0)}% match',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: MonoPulseSpacing.xs),
            for (final s in cluster.songs)
              Text(
                '• ${s.title} — ${s.artist}'
                '${s.canonicalSongId != null ? '  (linked)' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            const SizedBox(height: MonoPulseSpacing.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _merging ? null : () => _dismissCluster(cluster),
                  child: const Text('Not duplicates'),
                ),
                const SizedBox(width: MonoPulseSpacing.sm),
                FilledButton(
                  onPressed: _merging ? null : () => _mergeCluster(cluster),
                  child: const Text('Merge…'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _dismissCluster(SongCluster cluster) async {
    final user = ref.read(firebaseAuthProvider).currentUser;
    if (user == null) return;
    try {
      // Offline the write waits on the phone, which counts as saved.
      await awaitServerAck(
        Future.wait([
          for (final key in cluster.pairKeys)
            _service.dismissPair(user.uid, key),
        ]),
      );
    } catch (error, stack) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(error, what: 'Could not save that.', stackTrace: stack),
        error: true,
      );
      return;
    }
    if (mounted) setState(() => _dismissed.addAll(cluster.pairKeys));
  }

  Future<void> _mergeCluster(SongCluster cluster) async {
    // rootNavigator: cover the shell so its bottom bar doesn't stack under the
    // merge screen's own bar (the double-bar bug).
    final merged = await Navigator.of(context, rootNavigator: true).push<Song>(
      MaterialPageRoute(
        builder: (_) => SongClusterMergeScreen(songs: cluster.songs),
      ),
    );
    if (merged == null || !mounted) return;
    final user = ref.read(firebaseAuthProvider).currentUser;
    if (user == null) return;

    final duplicates = cluster.songs.where((s) => s.id != merged.id).toList();
    setState(() => _merging = true);
    String? failure;
    String? warning;
    try {
      warning = await _service.mergeCluster(
        uid: user.uid,
        keeperBefore: cluster.songs.firstWhere((s) => s.id == merged.id),
        duplicates: duplicates,
        merged: merged,
        songRepository: ref.read(songRepositoryProvider),
      );
    } catch (error, stack) {
      failure = userMessage(
        error,
        what: error is UserException ? null : 'Could not finish the merge.',
        stackTrace: stack,
      );
    }
    if (!mounted) return;
    setState(() => _merging = false);
    ref.invalidate(songsProvider);
    ref.invalidate(setlistsProvider);
    showAppSnackBar(
      context,
      failure ??
          'Merged ${cluster.songs.length} songs into "${merged.title}".'
              '${warning == null ? '' : ' $warning'}',
      error: failure != null || warning != null,
    );
  }
}
