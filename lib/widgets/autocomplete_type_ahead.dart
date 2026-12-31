/// Autocomplete TypeAhead field for song search
///
/// Provides real-time song suggestions as user types, combining:
/// - Personal library
/// - Group libraries
/// - MusicBrainz API
///
/// Features:
/// - Debounced search (300ms delay)
/// - Overlay dropdown with suggestions
/// - Loading indicator
/// - Keyboard navigation
/// - Touch-friendly cards (≥48dp)
///
/// Usage:
/// ```dart
/// AutocompleteTypeAhead(
///   onSuggestionSelected: (suggestion) {
///     // Handle selection
///   },
///   bandId: currentBandId, // Optional
/// )
/// ```
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/song_suggestion.dart';
import '../providers/song_autocomplete_provider.dart';
import '../theme/mono_pulse_theme.dart';
import 'custom_text_field.dart';
import 'suggestion_card.dart';

/// Autocomplete TypeAhead widget for song search.
class AutocompleteTypeAhead extends ConsumerStatefulWidget {
  const AutocompleteTypeAhead({
    required this.onSuggestionSelected,
    super.key,
    this.hint = 'Search songs...',
    this.icon = Icons.music_note,
    this.minLength = 2,
    this.debounceMs = 300,
    this.maxSuggestions = 8,
    this.bandId,
    this.onSearchWeb,
  });

  /// Callback when user selects a suggestion
  final ValueChanged<SongSuggestion> onSuggestionSelected;

  /// Band ID for group song suggestions
  final String? bandId;

  /// Hint text for the input field
  final String hint;

  /// Icon to show in prefix
  final IconData icon;

  /// Minimum characters before searching
  final int minLength;

  /// Debounce delay in milliseconds
  final int debounceMs;

  /// Maximum suggestions to show
  final int maxSuggestions;

  /// Opens the current form's title/artist in web search.
  final VoidCallback? onSearchWeb;

  @override
  ConsumerState<AutocompleteTypeAhead> createState() =>
      _AutocompleteTypeAheadState();
}

class _AutocompleteTypeAheadState extends ConsumerState<AutocompleteTypeAhead> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final LayerLink _layerLink = LayerLink();

  OverlayEntry? _overlayEntry;
  String _lastText = '';

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
    _controller.addListener(_onTextChanged);

    // Initialize provider with context after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(autocompleteSearchProvider.notifier).init(bandId: widget.bandId);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    _hideOverlay();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant AutocompleteTypeAhead oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bandId != widget.bandId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref
            .read(autocompleteSearchProvider.notifier)
            .init(bandId: widget.bandId);
        ref.read(autocompleteSearchProvider.notifier).clear();
        _hideOverlay();
      });
    }
  }

  void _onFocusChange() {
    if (_focusNode.hasFocus) {
      if (_controller.text.length >= widget.minLength) {
        ref
            .read(autocompleteSearchProvider.notifier)
            .updateQuery(_controller.text, debounceMs: widget.debounceMs);
      }
    } else {
      Future.delayed(const Duration(milliseconds: 200), _hideOverlay);
    }
  }

  void _onTextChanged() {
    // The controller also reports cursor moves; only new text is a new search.
    if (_controller.text == _lastText) return;
    _lastText = _controller.text;
    ref
        .read(autocompleteSearchProvider.notifier)
        .updateQuery(_controller.text, debounceMs: widget.debounceMs);
  }

  void _showOverlay() {
    if (_overlayEntry != null) return;

    _overlayEntry = OverlayEntry(
      builder: (context) {
        final searchState = ref.read(autocompleteSearchProvider);
        // The stack covers the screen, so taps reach the list wherever it
        // follows the field to.
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _hideOverlay,
              ),
            ),
            CompositedTransformFollower(
              link: _layerLink,
              // Anchor below the field, not on top of it (#87).
              targetAnchor: Alignment.bottomLeft,
              offset: const Offset(0, 4),
              child: SizedBox(
                width: MediaQuery.of(context).size.width - 32,
                child: TextFieldTapRegion(
                  child: _SuggestionDropdown(
                    suggestions: searchState.suggestions,
                    isLoading: searchState.isLoading,
                    error: searchState.error,
                    selectedIndex: searchState.selectedIndex,
                    onSuggestionSelected: _selectSuggestion,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );

    Overlay.of(context).insert(_overlayEntry!);
  }

  void _hideOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  void _selectSuggestion(SongSuggestion suggestion) {
    ref.read(autocompleteSearchProvider.notifier).selectSuggestion(suggestion);
    widget.onSuggestionSelected(suggestion);
    _hideOverlay();
  }

  /// Arrow keys move through the open list and Enter picks the marked song.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final state = ref.read(autocompleteSearchProvider);
    if (event is KeyUpEvent ||
        _overlayEntry == null ||
        state.isLoading ||
        state.suggestions.isEmpty) {
      return KeyEventResult.ignored;
    }
    final notifier = ref.read(autocompleteSearchProvider.notifier);
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      notifier.navigate(1);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      notifier.navigate(-1);
    } else if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        state.selectedIndex >= 0) {
      _selectSuggestion(state.suggestions[state.selectedIndex]);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    // Watch provider for loading state (suffix icon) and suggestions count
    final searchState = ref.watch(autocompleteSearchProvider);

    // Show/hide overlay based on state
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // An outcome ("failed", "no songs") only counts for the text on screen.
      final hasOutcome =
          searchState.searched &&
          searchState.query == _controller.text &&
          _controller.text.length >= widget.minLength;
      final shouldShowOverlay =
          _focusNode.hasFocus &&
          (searchState.suggestions.isNotEmpty ||
              searchState.isLoading ||
              hasOutcome);
      if (shouldShowOverlay) {
        _showOverlay();
        _overlayEntry?.markNeedsBuild();
      } else {
        _hideOverlay();
      }
    });

    return CompositedTransformTarget(
      link: _layerLink,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          decoration: InputDecoration(
            hintText: widget.hint,
            prefixIcon: Icon(widget.icon),
            suffixIcon: _buildSuffixIcon(searchState.isLoading),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(MonoPulseRadius.large),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: MonoPulseSpacing.lg,
              vertical: MonoPulseSpacing.md,
            ),
          ),
          textInputAction: TextInputAction.search,
          onSubmitted: (_) {
            // The keyboard's search button picks the marked song.
            final state = ref.read(autocompleteSearchProvider);
            if (state.suggestions.isNotEmpty && state.selectedIndex >= 0) {
              _selectSuggestion(state.suggestions[state.selectedIndex]);
            }
          },
        ).namedByHint,
      ),
    );
  }

  Widget? _buildSuffixIcon(bool isLoading) {
    Widget? status;
    if (isLoading) {
      status = const Padding(
        padding: EdgeInsets.all(MonoPulseSpacing.md),
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    } else if (_controller.text.isNotEmpty) {
      status = IconButton(
        tooltip: 'Clear search',
        icon: const Icon(Icons.clear, size: 20),
        onPressed: () {
          _controller.clear();
          _hideOverlay();
          ref.read(autocompleteSearchProvider.notifier).clear();
          _focusNode.requestFocus();
        },
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      );
    }

    if (widget.onSearchWeb == null) return status;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ?status,
        IconButton(
          tooltip: 'Search the web',
          icon: const Icon(Icons.travel_explore),
          onPressed: widget.onSearchWeb,
        ),
      ],
    );
  }
}

/// Suggestion dropdown widget
class _SuggestionDropdown extends StatelessWidget {
  const _SuggestionDropdown({
    required this.suggestions,
    required this.isLoading,
    required this.selectedIndex,
    required this.onSuggestionSelected,
    this.error,
  });

  final List<SongSuggestion> suggestions;
  final bool isLoading;
  final String? error;
  final int selectedIndex;
  final ValueChanged<SongSuggestion> onSuggestionSelected;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(MonoPulseRadius.large),
      child: Container(
        constraints: const BoxConstraints(maxHeight: 400, minHeight: 100),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(MonoPulseRadius.large),
          border: Border.all(
            color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.1),
          ),
        ),
        child: _buildContent(context),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    if (error != null) {
      return _buildErrorState(context);
    }
    if (isLoading) {
      return _buildLoadingState();
    }
    if (suggestions.isEmpty) {
      return _buildEmptyState(context);
    }
    return _buildSuggestionsList(context);
  }

  Widget _buildErrorState(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.error_outline,
            color: Theme.of(context).colorScheme.error,
            size: 32,
          ),
          const SizedBox(height: MonoPulseSpacing.sm),
          Text('Search failed', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: MonoPulseSpacing.xs),
          Text(
            'Please try again',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingState() {
    return const SizedBox(
      height: 100,
      child: Center(child: CircularProgressIndicator()),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.search_off,
            color: Theme.of(context).colorScheme.outline,
            size: 32,
          ),
          const SizedBox(height: MonoPulseSpacing.sm),
          Text('No songs found', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: MonoPulseSpacing.xs),
          Text(
            'Try a different search',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestionsList(BuildContext context) {
    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: MonoPulseSpacing.xs),
      itemCount: suggestions.length,
      itemBuilder: (context, index) {
        final suggestion = suggestions[index];
        final isSelected = index == selectedIndex;

        final card = SuggestionCard(
          suggestion: suggestion,
          isSelected: isSelected,
          onTap: () => onSuggestionSelected(suggestion),
        );
        if (!isSelected) return card;
        return Builder(
          builder: (context) {
            // Keep the marked song in view while moving with the keyboard.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted) {
                Scrollable.ensureVisible(context, alignment: 0.5);
              }
            });
            return card;
          },
        );
      },
    );
  }
}
