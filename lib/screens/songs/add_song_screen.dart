import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../models/api_error.dart';
import '../../models/section.dart';
import '../../models/song.dart';
import '../../models/song_suggestion.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../providers/song_form_provider.dart';
import '../../services/metadata_function_service.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../../utils/song_tags.dart';
import '../../utils/suggestion_links.dart';
import '../../widgets/app_menu_sheet.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/error_banner.dart' show ErrorBanner;
import '../../widgets/menu_items_scope.dart';
import '../../widgets/primary_action_bar.dart';
import '../../widgets/route_load_error.dart';
import '../../widgets/suggestion_selection_dialog.dart';
import '../performance_sheet_screen.dart';
import 'components/import_lyrics_dialog.dart';
import 'components/song_form.dart';
import 'models/song_form_data.dart';
import 'utils/add_song_screen_helper.dart';

/// Screen for adding or editing a song with comprehensive error handling.
class AddSongScreen extends ConsumerStatefulWidget {
  const AddSongScreen({
    super.key,
    this.song,
    this.bandId,
    this.initialFormData,
    this.embedded = false,
  });

  /// The song to edit. If null, a new song will be created.
  final Song? song;

  /// Optional band ID to associate the song with a band
  final String? bandId;

  final SongFormData? initialFormData;

  /// True when hosted inside the Song Page's Edit tab: the page owns the
  /// shell menu (so nothing is published here) and stays open after a save
  /// (no pop).
  final bool embedded;

  @override
  ConsumerState<AddSongScreen> createState() => _AddSongScreenState();
}

class _AddSongScreenState extends ConsumerState<AddSongScreen>
    with AddSongScreenHelper, WidgetsBindingObserver {
  final _formKey = GlobalKey<FormState>();

  // `late` matters: the constructor resolves FirebaseFunctions.instance, which
  // throws without an initialised Firebase app. Building this eagerly as a field
  // broke every widget test that merely pumps this screen. Deferring to first
  // use means only a test that actually triggers autofill needs Firebase.
  late final MetadataFunctionService _metadataService =
      MetadataFunctionService();
  late TextEditingController _titleController;
  late TextEditingController _artistController;
  late TextEditingController _originalBpmController;
  late TextEditingController _ourBpmController;
  late TextEditingController _notesController;

  /// True once the post-frame _initControllers has reset/seeded the global
  /// form provider — the form body isn't rendered before that (#78).
  bool _formReady = false;

  bool get _isEditing => widget.song != null;

  /// Suggested tags: the predefined catalogue plus any tags already used across
  /// the user's library, so suggestions grow with their own vocabulary.
  List<String> get _availableTags {
    final libraryTags = ref
        .watch(songsProvider)
        .maybeWhen(
          data: (songs) => songs.expand((s) => s.tags),
          orElse: () => const <String>[],
        );
    return SongTags.normalizeAll([...SongTags.predefined, ...libraryTags]);
  }

  @override
  void initState() {
    super.initState();
    // Initialize controllers immediately to avoid LateInitializationError in build
    _titleController = TextEditingController();
    _artistController = TextEditingController();
    _originalBpmController = TextEditingController();
    _ourBpmController = TextEditingController();
    _notesController = TextEditingController();

    // Delay provider initialization until after the first frame to avoid modifying providers during build
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _initControllers();
        // Body is gated on this: the global form provider still holds the
        // previous song until _initControllers resets it, so rendering the
        // form one frame early flashes stale data (#78).
        setState(() => _formReady = true);
      }
    });
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final away =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (!away && state != AppLifecycleState.resumed) return;
    // Android may close the app while it is in the background: save once on the
    // way out, and on the return whatever did not get through.
    if (!_formReady || (away && _away)) return;
    _away = away;
    _syncControllersToFormData();
    unawaited(_autoSave());
  }

  Future<void> _autoSave() async {
    final formState = ref.read(songFormStateProvider);
    if (!formState.hasUnsavedChanges) return;

    final notifier = ref.read(songFormStateProvider.notifier);
    final title = formState.formData.title;
    final untitled = _untitledSong;
    if (title.trim().isEmpty) {
      await untitled?.keep(formState.formData);
      return;
    }

    try {
      final user = ref.read(currentUserProvider).value;
      if (user == null) return;

      final songRepo = ref.read(songRepositoryProvider);
      final outcome = await notifier.autoSave(
        songRepo: songRepo,
        uid: user.uid,
        bandId: widget.bandId,
        isEditing: _isEditing,
        existingSong: widget.song,
      );

      // Deliberately NOT gated on `mounted`: this often runs while the screen
      // is popping, and a silently dropped save was the old bug. The root
      // messenger outlives the screen. `queued` (offline) is not an error —
      // the write is in Firestore's persistent queue and will sync.
      if (outcome == AutoSaveOutcome.failed) {
        showGlobalSnackBar(
          'Couldn\'t save "$title" — your changes were not saved',
          error: true,
        );
      } else {
        await untitled?.drop();
      }
    } catch (e) {
      notifier.setAutoSaving(false);
      showGlobalSnackBar(
        'Couldn\'t save "$title" — your changes were not saved',
        error: true,
      );
    }
  }

  void _initControllers() {
    // Initialize form state from song if editing
    if (_isEditing && widget.song != null) {
      ref.read(songFormStateProvider.notifier).initFromSong(widget.song!);
    } else if (widget.initialFormData != null) {
      ref
          .read(songFormStateProvider.notifier)
          .initFromFormData(widget.initialFormData!);
    } else {
      // Fresh add: the provider is global, so without a reset the form shows
      // the previous session's song and the exit autosave re-writes it as a
      // duplicate (#78).
      ref.read(songFormStateProvider.notifier).reset();
      unawaited(_restoreUntitled());
    }

    final formData = ref.read(songFormStateProvider).formData;
    _fillControllers(formData);

    // Add listeners to sync controller changes to form data
    _titleController.addListener(() {
      ref
          .read(songFormStateProvider.notifier)
          .updateTitle(_titleController.text);
    });
    _artistController.addListener(() {
      ref
          .read(songFormStateProvider.notifier)
          .updateArtist(_artistController.text);
    });
    _originalBpmController.addListener(() {
      ref
          .read(songFormStateProvider.notifier)
          .updateOriginalBpm(_originalBpmController.text);
    });
    _ourBpmController.addListener(() {
      ref
          .read(songFormStateProvider.notifier)
          .updateOurBpm(_ourBpmController.text);
    });
    _notesController.addListener(() {
      ref
          .read(songFormStateProvider.notifier)
          .updateNotes(_notesController.text);
    });

    // Initialize beat modes for new songs or songs without metronome settings
    if (formData.beatModes.isEmpty) {
      ref.read(songFormStateProvider.notifier).initializeBeatModes();
    }
  }

  void _syncControllersToFormData() {
    ref.read(songFormStateProvider.notifier)
      ..updateTitle(_titleController.text)
      ..updateArtist(_artistController.text)
      ..updateOriginalBpm(_originalBpmController.text)
      ..updateOurBpm(_ourBpmController.text)
      ..updateNotes(_notesController.text);
  }

  /// Handle suggestion selection from autocomplete
  Future<void> _handleSuggestionSelected(SongSuggestion suggestion) async {
    // Show dialog to user
    final action = await showDialog<SuggestionAction>(
      context: context,
      builder: (context) => SuggestionSelectionDialog(suggestion: suggestion),
    );

    if (!mounted || action == null) return;

    switch (action) {
      case SuggestionAction.useExisting:
        // Use existing song - populate form and mark as linked
        ref.read(songFormStateProvider.notifier).selectSuggestion(suggestion);
        _titleController.text = suggestion.title;
        _artistController.text = suggestion.artist;

      case SuggestionAction.fork:
        // Fork to a new editable library song based on the selected source.
        ref.read(songFormStateProvider.notifier).selectSuggestion(suggestion);
        _titleController.text = suggestion.title;
        _artistController.text = suggestion.artist;

      case SuggestionAction.createNew:
        // Create new song - just populate form fields
        ref
            .read(songFormStateProvider.notifier)
            .applySuggestionToForm(suggestion);
        _titleController.text = suggestion.title;
        _artistController.text = suggestion.artist;
    }

    // Record where this came from — auto-fill the Links list from everything
    // we know (MusicBrainz/Spotify deep links + YouTube/chords/lyrics search).
    ref
        .read(songFormStateProvider.notifier)
        .addLinks(linksForSuggestion(suggestion));

    // Suggestions carry no BPM or lyrics at search time. One server call now
    // fills both, plus the release metadata.
    await _autofillFromResolver(suggestion);
  }

  int _lastLookup = 0;

  /// Fills BPM and lyric sections from the server-side resolver.
  ///
  /// Replaces three separate client-side fetches (Spotify audio-features, Deezer
  /// BPM, lyrics.ovh) with one callable. Those providers now live in
  /// functions/src/metadata/resolver.js, so the Spotify client secret never
  /// reaches the app bundle and the album heuristic exists in exactly one place.
  ///
  /// Fill-only: anything the user already typed is left alone.
  ///
  /// Deliberately fills no KEY. The old Spotify path defaulted a missing
  /// pitch-class to 0 -> "C", silently reporting "C major from Spotify", which is
  /// a large part of how this library accumulated phantom C values. No provider
  /// exposes musical key, so the field stays empty and honest.
  ///
  /// An answer that comes after another match was picked, or another song was
  /// typed, is dropped: it would fill the form with the wrong song.
  Future<void> _autofillFromResolver(SongSuggestion suggestion) async {
    final lookup = ++_lastLookup;
    final metadata = await _metadataService.lookup(
      title: suggestion.title,
      artist: suggestion.artist,
    );
    if (metadata == null || !mounted || lookup != _lastLookup) return;
    if (!ref.read(songFormStateProvider).isAbout(suggestion)) return;

    final filled = <String>[];

    // The album is the whole reason this stage exists. saveSong reads it off the
    // selected suggestion, and a MusicBrainz suggestion's album is
    // `releases.first.title` — arbitrary order, which is how bootlegs like
    // "Apocalypse Now" got stored as real albums. Overwrite with the resolver's
    // properly-picked release before the save can see it.
    if (metadata.found) {
      ref
          .read(songFormStateProvider.notifier)
          .refineSuggestionMetadata(
            album: metadata.album,
            releaseYear: metadata.releaseYear,
            durationMs: metadata.durationMs,
            musicBrainzId: metadata.musicBrainzId,
            spotifyId: metadata.spotifyId,
          );
      final album = metadata.album;
      if (album != null && album != suggestion.album) {
        final year = metadata.releaseYear;
        filled.add(year == null ? 'album $album' : 'album $album ($year)');
      }
    }

    // The canonical catalog's own BPM wins; otherwise the resolver's (Deezer).
    final bpm = suggestion.bpm ?? metadata.bpm;
    if (bpm != null && bpm > 0 && _originalBpmController.text.trim().isEmpty) {
      // The controller's listener syncs this into the form provider.
      _originalBpmController.text = bpm.toString();
      final source = metadata.sourceOf('bpm');
      filled.add(source == null ? '$bpm BPM' : '$bpm BPM from $source');
    }

    // Lyrics as sections, so they render in the song editor and performance
    // sheet (both read Section.chordChart). Guarded: skip entirely if any
    // section already carries content, so re-selecting never clobbers the
    // user's work or appends a duplicate set.
    final existing = ref.read(songFormStateProvider).formData.sections;
    final hasContent = existing.any(
      (s) => (s.chordChart ?? '').trim().isNotEmpty,
    );
    if (metadata.sections.isNotEmpty && !hasContent) {
      final sections = [
        for (final part in metadata.sections)
          Section(
            id: const Uuid().v4(),
            name: part.name,
            chordChart: part.chart,
          ),
      ];
      ref.read(songFormStateProvider.notifier).setSections([
        ...existing,
        ...sections,
      ]);
      final source = metadata.sourceOf('sections') ?? 'lyrics.ovh';
      filled.add('lyrics (${sections.length} parts) from $source');
    }

    if (filled.isNotEmpty && mounted) {
      showAppSnackBar(context, 'Filled ${filled.join(' · ')}');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _titleController.dispose();
    _artistController.dispose();
    _originalBpmController.dispose();
    _ourBpmController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  set currentError(ApiError? value) {
    ref.read(songFormStateProvider.notifier).setError(value);
  }

  /// Save the song to Firestore with duplicate check.
  Future<void> _saveSong() async {
    final formState = _formKey.currentState;
    if (formState == null || !formState.validate()) return;

    final userAsync = ref.read(currentUserProvider);
    final user = userAsync.value;
    if (user == null) {
      handleError(ApiError.auth(message: 'Please login to save songs.'));
      return;
    }

    final untitled = _untitledSong;
    final songRepo = ref.read(songRepositoryProvider);
    final success = await ref
        .read(songFormStateProvider.notifier)
        .saveWithDuplicateCheck(
          songRepo: songRepo,
          uid: user.uid,
          context: context,
          bandId: widget.bandId,
          isEditing: _isEditing,
          existingSong: widget.song,
        );

    if (success) unawaited(untitled?.drop());
    if (success && mounted) {
      final formData = ref.read(songFormStateProvider).formData;
      if (!widget.embedded) Navigator.pop(context);
      showMessage(
        ref.read(songFormStateProvider.notifier).savedOffline
            ? 'No connection. "${formData.title}" will be saved online when '
                  "you're back."
            : '${formData.title} ${_isEditing ? 'updated' : 'added'}',
      );
    }
  }

  /// Opens the paste-import sheet and applies the result (metadata + sections)
  /// to the form, appending the parsed sections to any existing ones.
  Future<void> _importLyrics() async {
    final form = ref.read(songFormStateProvider).formData;
    final imported = await showAppSheet<ImportedSong>(
      context: context,
      builder: (_) =>
          ImportLyricsDialog(seedTitle: form.title, seedArtist: form.artist),
    );
    if (imported == null || !mounted) return;
    _applyImported(imported);
  }

  /// The app is in the background.
  bool _away = false;

  /// Where the text of a new song without a title is kept, for this user and
  /// this library. Null while editing a stored song.
  _UntitledSong? get _untitledSong {
    final uid = ref.read(currentUserProvider).value?.uid;
    if (_isEditing || uid == null) return null;
    return _UntitledSong(uid, widget.bandId);
  }

  /// Puts back what was typed before Android closed the app.
  Future<void> _restoreUntitled() async {
    final kept = await _untitledSong?.read();
    if (kept == null || !mounted) return;
    if (ref.read(songFormStateProvider).hasUnsavedChanges) return;
    ref.read(songFormStateProvider.notifier)
      ..initFromFormData(kept)
      ..markAsChanged();
    _fillControllers(kept);
  }

  void _fillControllers(SongFormData formData) {
    _titleController.text = formData.title;
    _artistController.text = formData.artist;
    _originalBpmController.text = formData.originalBpm;
    _ourBpmController.text = formData.ourBpm;
    _notesController.text = formData.notes;
  }

  @override
  SongFormData get formData => ref.read(songFormStateProvider).formData;
  @override
  GlobalKey<FormState> get formKey => _formKey;
  @override
  bool get isEditing => _isEditing;
  @override
  ApiError? get currentError => ref.read(songFormStateProvider).error;

  /// Applies parsed song metadata + sections to the form. Controllers drive
  /// title/artist/bpm (setting `.text` fires their listeners); key/time/sections
  /// go straight through the notifier. [replaceSections] replaces the section
  /// list (the editor returns the whole map); otherwise it appends.
  void _applyImported(ImportedSong imported, {bool replaceSections = false}) {
    final notifier = ref.read(songFormStateProvider.notifier);
    if (imported.title != null && imported.title!.isNotEmpty) {
      _titleController.text = imported.title!;
    }
    if (imported.artist != null && imported.artist!.isNotEmpty) {
      _artistController.text = imported.artist!;
    }
    if (imported.ourBpm != null) {
      _ourBpmController.text = imported.ourBpm.toString();
    }
    if (imported.capo != null) notifier.updateCapo(imported.capo!);
    if (imported.ourKey != null && imported.ourKey!.isNotEmpty) {
      final k = imported.ourKey!;
      notifier.updateOurKey(
        k[0].toUpperCase(),
        k.length > 1 ? k.substring(1) : '',
      );
    }
    if (imported.timeTop != null) {
      notifier.updateAccentBeats(imported.timeTop!);
    }
    for (final tag in SongTags.normalizeAll(imported.tags)) {
      notifier.toggleTag(tag, true);
    }
    if (imported.notes != null) {
      _notesController.text =
          joinNotes(_notesController.text, imported.notes) ?? '';
    }
    if (replaceSections) {
      notifier.setSections(imported.sections);
    } else if (imported.sections.isNotEmpty) {
      final existing = ref.read(songFormStateProvider).formData.sections;
      notifier.setSections([...existing, ...imported.sections]);
    }
    notifier.markAsChanged();
  }

  /// Standalone: publish title + menu (draft sheet preview, import) for the
  /// shell bar. Embedded in the Song Page: pass the child through untouched —
  /// publishing here would overwrite the page's menu (same route location).
  Widget _wrapWithMenu({
    required SongFormData formData,
    required PrimaryActionBar saveBar,
    required Widget child,
  }) {
    if (widget.embedded) return child;
    return MenuScopePublisher(
      data: MenuScopeData(
        // Show the song being edited rather than a generic "Edit Song".
        title: _isEditing
            ? (widget.song!.title.trim().isEmpty
                  ? 'Edit Song'
                  : widget.song!.title.trim())
            : 'Add Song',
        items: [
          AppMenuItem(
            icon: Icons.queue_music,
            label: 'Performance sheet',
            // rootNavigator: cover the whole shell so its persistent bottom
            // bar ("Edit Song") doesn't stack under this screen's own
            // song-name bar (the double-bar bug).
            onTap: () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(
                builder: (_) => PerformanceSheetScreen(
                  title: formData.title.trim().isEmpty
                      ? 'Song'
                      : formData.title.trim(),
                  sections: formData.sections,
                  songKey: formData.ourKey,
                  bpm: int.tryParse(formData.ourBpm),
                  timeTop: formData.accentBeats,
                ),
              ),
            ),
          ),
          AppMenuItem(
            icon: Icons.content_paste,
            label: 'Import lyrics & chords',
            onTap: _importLyrics,
          ),
        ],
        // Save rides in the shell bar (P1-8): one bar, never hidden.
        primaryAction: saveBar.shellAction(),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Watch form state for reactive updates
    final formState = ref.watch(songFormStateProvider);
    final formData = formState.formData;
    final error = formState.error;
    final isSaving = formState.isSaving;
    final saveBar = PrimaryActionBar(
      label: _isEditing ? 'Save Changes' : 'Save Song',
      onPressed: isSaving ? null : _saveSong,
      isLoading: isSaving,
    );

    // The shared demo account can't save (rules deny it): don't let it fill a
    // whole form first, e.g. from a deep link to /main/songs/add.
    if (!widget.embedded && ref.watch(isDemoUserProvider)) {
      return const RouteLoadError(
        title: 'Demo mode',
        message:
            'The demo account is read-only. Sign up to add and edit your '
            'own songs.',
      );
    }

    return PopScope(
      onPopInvokedWithResult: (didPop, result) async {
        if (!didPop) return;
        if (_titleController.text.trim().isEmpty) {
          // Left without a title: nothing to save, and nothing to keep.
          await _untitledSong?.drop();
        } else {
          await _autoSave();
        }
      },
      // Pushed branch child: title + actions are published for the shell's
      // bottom bar ([← Back] [title] [⋮ Menu]); there is no top app bar.
      // Embedded (Song Page Edit tab): the page owns the shell menu, so this
      // screen publishes nothing and renders bare.
      child: _wrapWithMenu(
        formData: formData,
        saveBar: saveBar,
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: !_formReady
                ? const SizedBox.shrink()
                : ListView(
                    padding: const EdgeInsets.fromLTRB(
                      MonoPulseSpacing.lg,
                      MonoPulseSpacing.lg,
                      MonoPulseSpacing.lg,
                      MonoPulseSpacing.massive + MonoPulseSpacing.lg,
                    ),
                    children: [
                      // Error banner
                      if (error != null) ...[
                        ErrorBanner(
                          message: error.message,
                          onRetry: () => ref
                              .read(songFormStateProvider.notifier)
                              .clearError(),
                        ),
                        const SizedBox(height: MonoPulseSpacing.lg),
                      ],
                      // Song form with autocomplete
                      SongForm(
                        formKey: _formKey,
                        titleController: _titleController,
                        artistController: _artistController,
                        originalBpmController: _originalBpmController,
                        ourBpmController: _ourBpmController,
                        notesController: _notesController,
                        links: formData.links,
                        selectedTags: formData.selectedTags,
                        availableTags: _availableTags,
                        originalKeyBase: formData.originalKeyBase,
                        originalKeyModifier: formData.originalKeyModifier,
                        ourKeyBase: formData.ourKeyBase,
                        ourKeyModifier: formData.ourKeyModifier,
                        onOriginalKeyChanged: (b, m) {
                          ref
                              .read(songFormStateProvider.notifier)
                              .updateOriginalKey(b, m);
                          ref
                              .read(songFormStateProvider.notifier)
                              .markAsChanged();
                        },
                        onOurKeyChanged: (b, m) {
                          ref
                              .read(songFormStateProvider.notifier)
                              .updateOurKey(b, m);
                          ref
                              .read(songFormStateProvider.notifier)
                              .markAsChanged();
                        },
                        capo: formData.capo,
                        onCapoChanged: ref
                            .read(songFormStateProvider.notifier)
                            .updateCapo,
                        onAddLink: (link) {
                          ref
                              .read(songFormStateProvider.notifier)
                              .addLink(link);
                          ref
                              .read(songFormStateProvider.notifier)
                              .markAsChanged();
                        },
                        onRemoveLink: (index) {
                          ref
                              .read(songFormStateProvider.notifier)
                              .removeLink(index);
                          ref
                              .read(songFormStateProvider.notifier)
                              .markAsChanged();
                        },
                        onTagChanged: (tag, selected) {
                          ref
                              .read(songFormStateProvider.notifier)
                              .toggleTag(tag, selected);
                          ref
                              .read(songFormStateProvider.notifier)
                              .markAsChanged();
                        },
                        sections: formData.sections,
                        onSectionsChanged: (newSections) {
                          ref
                              .read(songFormStateProvider.notifier)
                              .setSections(newSections);
                          ref
                              .read(songFormStateProvider.notifier)
                              .markAsChanged();
                        },
                        accentBeats: formData.accentBeats,
                        regularBeats: formData.regularBeats,
                        beatModes: formData.beatModes,
                        onAccentBeatsChanged: (value) {
                          final notifier = ref.read(
                            songFormStateProvider.notifier,
                          );
                          notifier.updateAccentBeats(value);
                          notifier.initializeBeatModes();
                          notifier.markAsChanged();
                        },
                        onRegularBeatsChanged: (value) {
                          final notifier = ref.read(
                            songFormStateProvider.notifier,
                          );
                          notifier.updateRegularBeats(value);
                          notifier.initializeBeatModes();
                          notifier.markAsChanged();
                        },
                        onBeatModeChanged: (beatIndex, subdivisionIndex, mode) {
                          final notifier = ref.read(
                            songFormStateProvider.notifier,
                          );
                          notifier.updateBeatMode(
                            beatIndex,
                            subdivisionIndex,
                            mode,
                          );
                          notifier.markAsChanged();
                        },
                        onSuggestionSelected: _handleSuggestionSelected,
                        onSearchWeb: searchOnWeb,
                        bandId: widget.bandId,
                      ),
                    ],
                  ),
          ),
          // Embedded in the Song Page, the page owns the shell bar: keep the
          // pinned bar there.
          bottomNavigationBar: widget.embedded
              ? saveBar
              : saveBar.unlessShownByShell(context),
        ),
      ),
    );
  }
}

/// Keeps on the device what was typed in a new song that has no title yet. It
/// can't be stored as a song, and Android may close the app in the background.
class _UntitledSong {
  _UntitledSong(String uid, String? bandId)
    : _key = 'songs.untitled.$uid.${bandId ?? ''}';

  final String _key;

  Future<void> keep(SongFormData formData) =>
      _prefs((prefs) => prefs.setString(_key, jsonEncode(formData.toJson())));

  Future<void> drop() => _prefs((prefs) => prefs.remove(_key));

  Future<SongFormData?> read() => _prefs((prefs) {
    final json = prefs.getString(_key);
    if (json == null) return null;
    return SongFormData.fromJson(jsonDecode(json) as Map<String, dynamic>);
  });

  /// Null when the device storage fails: the form works without it.
  Future<T?> _prefs<T>(FutureOr<T?> Function(SharedPreferences) use) async {
    try {
      return await use(await SharedPreferences.getInstance());
    } catch (e) {
      debugPrint('Text of an untitled song not kept: $e');
      return null;
    }
  }
}
