import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/data/data_providers.dart';
import '../utils/user_message.dart';
import 'empty_state.dart';
import 'error_banner.dart';
import 'loading_indicator.dart';

/// A loaded list in its three states: loading, failed (with Retry) and loaded,
/// where a loaded list without entries shows [empty].
///
/// ```dart
/// AsyncList<Song>(
///   value: ref.watch(songsProvider),
///   failedMessage: 'Could not load songs.',
///   onRetry: () => reloadList(ref, songsProvider),
///   empty: EmptyState.songs(onAdd: _addSong),
///   builder: (songs) => ListView(...),
/// )
/// ```
///
/// Use it instead of `value ?? []`, which shows a failure as an empty list.
class AsyncList<T> extends StatelessWidget {
  const AsyncList({
    required this.value,
    required this.failedMessage,
    required this.onRetry,
    required this.empty,
    required this.builder,
    super.key,
  });

  final AsyncValue<List<T>> value;

  /// What could not be loaded; the reason is added to it.
  final String failedMessage;

  /// Loads the list again, see [reloadList].
  final VoidCallback onRetry;

  final EmptyState empty;

  /// Builds the list; never called with an empty one.
  final Widget Function(List<T> items) builder;

  @override
  Widget build(BuildContext context) {
    if (value.hasFailed) return _failed(value.error!, value.stackTrace);
    return value.when(
      data: (items) => items.isEmpty ? empty : builder(items),
      loading: () => const LoadingIndicator(),
      error: _failed,
    );
  }

  Widget _failed(Object error, StackTrace? stackTrace) => Center(
    child: ErrorBanner(
      message: userMessage(error, what: failedMessage, stackTrace: stackTrace),
      onRetry: onRetry,
      showRetry: true,
      style: ErrorBannerStyle.card,
    ),
  );
}
