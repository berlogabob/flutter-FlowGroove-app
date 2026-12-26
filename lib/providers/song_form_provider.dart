import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/api_error.dart';
import '../models/beat_mode.dart';
import '../models/link.dart';
import '../models/section.dart';
import '../models/song.dart';
import '../models/song_suggestion.dart';
import '../repositories/song_repository.dart';
import '../screens/songs/models/song_form_data.dart';
import '../services/analytics_service.dart';
import '../services/matching/fuzzy_matcher.dart';
import '../theme/mono_pulse_theme.dart';
import '../utils/song_tags.dart';
import 'data/data_providers.dart';

/// What an auto-save attempt actually did. `queued` = the write is in
/// Firestore's persistent offline queue (network timeout) and will sync;
/// only `failed` means the user's changes were rejected.
enum AutoSaveOutcome { saved, queued, noOp, failed }

/// Provider for managing song form state.
///
/// This provider encapsulates all form state and operations
/// for the add/edit song screen, eliminating the need for
/// setState in the screen.
final songFormStateProvider =
    NotifierProvider<SongFormStateNotifier, SongFormState>(
      SongFormStateNotifier.new,
    );

/// State class for song form management.
class SongFormState {
  const SongFormState({
    required this.formData,
    this.error,
    this.hasUnsavedChanges = false,
    this.isAutoSaving = false,
    this.isSaving = false,
    this.isLoading = false,
    this.selectedSuggestion,
  });

  factory SongFormState.initial() => SongFormState(formData: SongFormData());

  factory SongFormState.fromSong(Song song) =>
      SongFormState(formData: SongFormData.fromSong(song));
  final SongFormData formData;
  final ApiError? error;
  final bool hasUnsavedChanges;
  final bool isAutoSaving;
  final bool isSaving;
  final bool isLoading;

  // Autocomplete fields
  final SongSuggestion? selectedSuggestion;

  /// The picked match while the form is still about that song. Typing another
  /// title or artist lets go of it; correcting a slip brings it back.
  SongSuggestion? get activeSuggestion {
    final picked = selectedSuggestion;
    return picked != null && isAbout(picked) ? picked : null;
  }

  /// Whether the form names [song]: the same title and artist, whatever the
  /// capitals and the spaces around them.
  bool isAbout(SongSuggestion song) {
    String plain(String text) => text.trim().toLowerCase();
    return plain(song.title) == plain(formData.title) &&
        plain(song.artist) == plain(formData.artist);
  }

  SongFormState copyWith({
    SongFormData? formData,
    ApiError? error,
    bool? hasUnsavedChanges,
    bool? isAutoSaving,
    bool? isSaving,
    bool? isLoading,
    SongSuggestion? selectedSuggestion,
  }) {
    return SongFormState(
      formData: formData ?? this.formData,
      error: error,
      hasUnsavedChanges: hasUnsavedChanges ?? this.hasUnsavedChanges,
      isAutoSaving: isAutoSaving ?? this.isAutoSaving,
      isSaving: isSaving ?? this.isSaving,
      isLoading: isLoading ?? this.isLoading,
      selectedSuggestion: selectedSuggestion ?? this.selectedSuggestion,
    );
  }
}

/// Notifier for managing song form state.
class SongFormStateNotifier extends Notifier<SongFormState> {
  /// Stable id for the new song being drafted. Reused by every autosave and
  /// the manual save so repeated saves overwrite one Firestore doc instead of
  /// minting a new copy each time (#78).
  String? _draftId;

  String _newSongId(bool isEditing, Song? existingSong) {
    if (isEditing && existingSong != null) return existingSong.id;
    return _draftId ??= const Uuid().v4();
  }

  @override
  SongFormState build() {
    return SongFormState.initial();
  }

  /// Initialize form with existing song data.
  void initFromSong(Song song) {
    _startFrom(song);
    state = SongFormState.fromSong(song);
  }

  void initFromFormData(SongFormData formData) {
    _startFrom(null);
    state = SongFormState(formData: formData);
  }

  /// Mark form as having unsaved changes.
  void markAsChanged() {
    if (!state.hasUnsavedChanges) {
      state = state.copyWith(hasUnsavedChanges: true);
    }
  }

  /// Update form field: title.
  // The text setters no-op on an identical value: app-resume re-syncs every
  // controller through them, and unconditional marking made every resume look
  // dirty — which retried failed auto-saves (and their alerts) forever.
  void updateTitle(String value) {
    if (state.formData.title == value) return;
    state = state.copyWith(formData: state.formData.copyWith(title: value));
    markAsChanged();
  }

  /// Update form field: artist.
  void updateArtist(String value) {
    if (state.formData.artist == value) return;
    state = state.copyWith(formData: state.formData.copyWith(artist: value));
    markAsChanged();
  }

  /// Update form field: original BPM.
  void updateOriginalBpm(String value) {
    if (state.formData.originalBpm == value) return;
    state = state.copyWith(
      formData: state.formData.copyWith(originalBpm: value),
    );
    markAsChanged();
  }

  /// Update form field: our BPM.
  void updateOurBpm(String value) {
    if (state.formData.ourBpm == value) return;
    state = state.copyWith(formData: state.formData.copyWith(ourBpm: value));
    markAsChanged();
  }

  /// Update form field: notes.
  void updateNotes(String value) {
    if (state.formData.notes == value) return;
    state = state.copyWith(formData: state.formData.copyWith(notes: value));
    markAsChanged();
  }

  /// Update form field: accent beats.
  void updateAccentBeats(int value) {
    state = state.copyWith(
      formData: state.formData.copyWith(accentBeats: value),
    );
    markAsChanged();
  }

  /// Update form field: regular beats.
  void updateRegularBeats(int value) {
    state = state.copyWith(
      formData: state.formData.copyWith(regularBeats: value),
    );
    markAsChanged();
  }

  /// Update form field: beat mode.
  void updateBeatMode(int beatIndex, int subdivisionIndex, BeatMode mode) {
    state = state.copyWith(
      formData: state.formData.copyWith(
        beatModes: state.formData.beatModes.map((beat) {
          return beat.map((m) => m).toList();
        }).toList(),
      ),
    );
    state.formData.updateBeatMode(beatIndex, subdivisionIndex, mode);
    markAsChanged();
  }

  /// Set sections.
  void setSections(List<Section> sections) {
    state = state.copyWith(
      formData: state.formData.copyWith(sections: sections),
    );
    markAsChanged();
  }

  /// Clear unsaved changes flag.
  void clearUnsavedChanges() {
    state = state.copyWith(hasUnsavedChanges: false);
  }

  /// Set auto-saving state.
  void setAutoSaving(bool value) {
    state = state.copyWith(isAutoSaving: value);
  }

  /// Set saving state.
  void setSaving(bool value) {
    state = state.copyWith(isSaving: value);
  }

  /// Set error state.
  void setError(ApiError? error) {
    state = state.copyWith(error: error);
  }

  /// Clear error state.
  void clearError() {
    state = state.copyWith();
  }

  /// Update original key.
  void updateOriginalKey(String base, String modifier) {
    state = state.copyWith(
      formData: state.formData.copyWith(
        originalKeyBase: base,
        originalKeyModifier: modifier,
      ),
    );
    markAsChanged();
  }

  /// Update our key.
  void updateOurKey(String base, String modifier) {
    state = state.copyWith(
      formData: state.formData.copyWith(
        ourKeyBase: base,
        ourKeyModifier: modifier,
      ),
    );
    markAsChanged();
  }

  /// Add link.
  void addLink(Link link) {
    final newLinks = List<Link>.from(state.formData.links)..add(link);
    state = state.copyWith(formData: state.formData.copyWith(links: newLinks));
    markAsChanged();
  }

  /// Remove link at index.
  void removeLink(int index) {
    final newLinks = List<Link>.from(state.formData.links)..removeAt(index);
    state = state.copyWith(formData: state.formData.copyWith(links: newLinks));
    markAsChanged();
  }

  /// Toggle tag. Tags are normalised (trimmed, lowercase) before storage so
  /// custom and predefined tags stay consistent and de-duplicated.
  void toggleTag(String tag, bool selected) {
    final normalized = SongTags.normalize(tag);
    if (normalized.isEmpty) return;

    final current = List<String>.from(state.formData.selectedTags);
    if (selected) {
      if (current.contains(normalized)) return;
      current.add(normalized);
    } else {
      current.remove(normalized);
    }
    state = state.copyWith(
      formData: state.formData.copyWith(selectedTags: current),
    );
    markAsChanged();
  }

  /// Initialize beat modes.
  void initializeBeatModes() {
    state.formData.initializeBeatModes();
  }

  /// The last successful [saveSong] had no answer from the server: the song
  /// waits in Firestore's queue on the device and is sent later.
  bool savedOffline = false;

  /// Save song to repository.
  Future<bool> saveSong({
    required SongRepository songRepo,
    required String uid,
    String? bandId,
    bool isEditing = false,
    Song? existingSong,
  }) async {
    if (state.formData.title.trim().isEmpty) {
      setError(ApiError.validation(message: 'Title is required'));
      return false;
    }

    state = state.copyWith(isSaving: true);

    try {
      final form = state.formData.toSong(
        id: _newSongId(isEditing, existingSong),
        createdAt: isEditing && existingSong != null
            ? existingSong.createdAt
            : DateTime.now(),
        bandId: bandId,
      );
      final startedFrom = _base;
      // Before the write: that moves what the form is compared with.
      final changed = _changedFields(form);
      final song = _keepOthersEdits(form, existingSong);

      final suggestion = state.activeSuggestion;
      final canonicalSongId =
          await _canonicalSongIdFor(suggestion) ??
          existingSong?.canonicalSongId;

      final songWithMetadata = _preserveExistingMetadata(
        song.copyWith(
          canonicalSongId: canonicalSongId,
          musicbrainzId: suggestion?.musicBrainzId,
          durationMs: suggestion?.durationMs,
          album: suggestion?.album,
          isFromMusicBrainz: suggestion?.source == SuggestionSource.musicbrainz,
        ),
        existingSong,
      );

      savedOffline = await _write(
        songWithMetadata,
        form: form,
        startedFrom: startedFrom,
        existing: existingSong,
        songRepo: songRepo,
        uid: uid,
        bandId: bandId,
        isEditing: isEditing,
      );

      // Not awaited: the song is saved whether or not the event gets through,
      // and the user should not wait for it.
      unawaited(
        isEditing
            ? AnalyticsService.logSongEdited(
                songId: song.id,
                fieldsChanged: changed,
              )
            : AnalyticsService.logSongAddedFromSong(song),
      );

      clearUnsavedChanges();
      state = state.copyWith(isSaving: false);
      return true;
    } on ApiError catch (e) {
      state = state.copyWith(error: e, isSaving: false);
      return false;
    } catch (e, stackTrace) {
      state = state.copyWith(
        error: ApiError.fromException(e, stackTrace: stackTrace),
        isSaving: false,
      );
      return false;
    }
  }

  /// Auto-save song. Returns what actually happened so the screen can be
  /// honest: only [AutoSaveOutcome.failed] deserves an error to the user —
  /// a network timeout on a plain Firestore write means the write is QUEUED
  /// locally (persistence is on) and will sync, not that it was lost.
  Future<AutoSaveOutcome> autoSave({
    required SongRepository songRepo,
    required String uid,
    String? bandId,
    bool isEditing = false,
    Song? existingSong,
  }) async {
    if (!state.hasUnsavedChanges || state.formData.title.trim().isEmpty) {
      return AutoSaveOutcome.noOp;
    }

    setAutoSaving(true);

    try {
      final form = state.formData.toSong(
        id: _newSongId(isEditing, existingSong),
        createdAt: isEditing && existingSong != null
            ? existingSong.createdAt
            : DateTime.now(),
        bandId: bandId,
      );
      final startedFrom = _base;
      final song = _keepOthersEdits(form, existingSong);
      final songWithMetadata = _preserveExistingMetadata(song, existingSong);

      final queued = await _write(
        songWithMetadata,
        form: form,
        startedFrom: startedFrom,
        existing: existingSong,
        songRepo: songRepo,
        uid: uid,
        bandId: bandId,
        isEditing: isEditing,
      );

      // Queued: the form data is safe, so don't keep it "dirty" (that would
      // retry and alert again on every resume).
      clearUnsavedChanges();
      setAutoSaving(false);
      return queued ? AutoSaveOutcome.queued : AutoSaveOutcome.saved;
    } catch (e, stackTrace) {
      final error = e is ApiError
          ? e
          : ApiError.fromException(e, stackTrace: stackTrace);
      // Real failure (permission, validation, conversion): surface it on the
      // still-mounted form too.
      state = state.copyWith(error: error, isAutoSaving: false);
      return AutoSaveOutcome.failed;
    }
  }

  /// Reset form to initial state.
  void reset() {
    _startFrom(null);
    state = SongFormState.initial();
  }

  /// Reset form from song.
  void resetFromSong(Song song) {
    _startFrom(song);
    state = SongFormState.fromSong(song);
  }

  // ============================================================
  // AUTOCOMPLETE INTEGRATION
  // ============================================================

  /// Handle selection of a song suggestion from autocomplete.
  void selectSuggestion(SongSuggestion suggestion) {
    state = state.copyWith(
      selectedSuggestion: suggestion,
      formData: state.formData.copyWith(
        title: suggestion.title,
        artist: suggestion.artist,
      ),
    );
    markAsChanged();
  }

  /// Replace the selected suggestion's external metadata with better values,
  /// leaving title/artist and every form field untouched.
  ///
  /// saveSong reads `album`/`durationMs`/`musicBrainzId` straight off the
  /// selected suggestion. For a MusicBrainz suggestion those come from
  /// `releases.first`, which MusicBrainz returns in arbitrary order — that is how
  /// "Apocalypse Now" ended up stored as the album for Light My Fire. The
  /// server-side resolver picks the release properly (measured: correct on 6/6 of
  /// a hard sample where MusicBrainz was wrong), so once it answers, its values
  /// replace the suggestion's.
  ///
  /// Deliberately not selectSuggestion(): that also rewrites title and artist,
  /// which the user may have edited since choosing the match.
  void refineSuggestionMetadata({
    String? album,
    int? releaseYear,
    int? durationMs,
    String? musicBrainzId,
    String? spotifyId,
  }) {
    final current = state.selectedSuggestion;
    if (current == null) return;
    state = state.copyWith(
      selectedSuggestion: current.copyWith(
        album: album ?? current.album,
        releaseYear: releaseYear ?? current.releaseYear,
        durationMs: durationMs ?? current.durationMs,
        musicBrainzId: musicBrainzId ?? current.musicBrainzId,
        spotifyId: spotifyId ?? current.spotifyId,
      ),
    );
  }

  /// Fill in the title and artist only: a new song, linked to nothing, also
  /// when a match was picked before.
  void applySuggestionToForm(SongSuggestion suggestion) {
    state = SongFormState(
      formData: state.formData.copyWith(
        title: suggestion.title,
        artist: suggestion.artist,
      ),
      isAutoSaving: state.isAutoSaving,
      isSaving: state.isSaving,
    );
    markAsChanged();
  }

  /// Merge provenance links into the form, skipping any URL already present so
  /// re-accepting a suggestion (or existing links) never duplicates.
  void addLinks(List<Link> links) {
    final existing = state.formData.links.map((l) => l.url).toSet();
    final toAdd = links.where((l) => existing.add(l.url)).toList();
    if (toAdd.isEmpty) return;
    state = state.copyWith(
      formData: state.formData.copyWith(
        links: [...state.formData.links, ...toAdd],
      ),
    );
    markAsChanged();
  }

  Song _preserveExistingMetadata(Song song, Song? existingSong) {
    if (existingSong == null) return song;

    final sameCanonical =
        existingSong.canonicalSongId != null &&
        existingSong.canonicalSongId == song.canonicalSongId;
    final preserveExternalMetadata =
        song.canonicalSongId == null || sameCanonical;

    return song.copyWith(
      canonicalSongId: song.canonicalSongId ?? existingSong.canonicalSongId,
      libraryBaseRevision: sameCanonical
          ? existingSong.libraryBaseRevision
          : null,
      latestCommitId: sameCanonical ? existingSong.latestCommitId : null,
      originalOwnerId: existingSong.originalOwnerId,
      originalSongId: existingSong.originalSongId,
      contributedBy: existingSong.contributedBy,
      isCopy: existingSong.isCopy,
      contributedAt: existingSong.contributedAt,
      defaultTuningPresetId: existingSong.defaultTuningPresetId,
      spotifyId: preserveExternalMetadata ? existingSong.spotifyId : null,
      musicbrainzId: preserveExternalMetadata
          ? existingSong.musicbrainzId
          : null,
      isrc: preserveExternalMetadata ? existingSong.isrc : null,
      deezerId: preserveExternalMetadata ? existingSong.deezerId : null,
      normalizedTitle: preserveExternalMetadata
          ? existingSong.normalizedTitle
          : null,
      normalizedArtist: preserveExternalMetadata
          ? existingSong.normalizedArtist
          : null,
      titleSoundex: preserveExternalMetadata ? existingSong.titleSoundex : null,
      artistSoundex: preserveExternalMetadata
          ? existingSong.artistSoundex
          : null,
      durationMs: preserveExternalMetadata ? existingSong.durationMs : null,
      album: preserveExternalMetadata ? existingSong.album : null,
      variantType: preserveExternalMetadata ? existingSong.variantType : null,
      variantOf: preserveExternalMetadata ? existingSong.variantOf : null,
      isFromMusicBrainz:
          song.isFromMusicBrainz || existingSong.isFromMusicBrainz,
    );
  }

  /// Check for potential duplicates before save.
  /// Returns the duplicate song if found (for warning dialog).
  Future<Song?> checkForDuplicates({
    required SongRepository songRepo,
    required String uid,
    String? bandId,
  }) async {
    final title = state.formData.title.trim();
    final artist = state.formData.artist.trim();

    if (title.isEmpty || artist.isEmpty) {
      return null;
    }

    // Get songs for comparison
    List<Song> songsToCheck;
    if (bandId != null) {
      // Get band's songs from repository
      songsToCheck = await songRepo.getBandSongs(bandId);
    } else {
      // Get user's personal songs
      songsToCheck = await songRepo.getSongs(uid);
    }

    // Check each song for similarity
    for (final song in songsToCheck) {
      // The auto-save may have stored this very song already.
      if (song.id == _draftId) continue;

      // Skip if this is the same song (editing)
      if (state.activeSuggestion?.id == song.id) {
        continue;
      }

      final matchResult = FuzzyMatcher.calculateMatchScore(
        inputTitle: title,
        inputArtist: artist,
        targetTitle: song.title,
        targetArtist: song.artist,
        targetAlbum: song.album,
      );

      // High confidence duplicate - show warning
      if (matchResult.overall >= 0.90) {
        return song;
      }
    }

    return null;
  }

  /// Save song after duplicate check
  /// Shows warning if duplicate found, allows user to proceed or cancel
  Future<bool> saveWithDuplicateCheck({
    required SongRepository songRepo,
    required String uid,
    required BuildContext context,
    String? bandId,
    bool isEditing = false,
    Song? existingSong,
  }) async {
    // A second press while the first one is still checking or saving.
    if (state.isSaving) return false;

    // Duplicate detection only applies when adding a new song. When editing an
    // existing song it would match the song against itself and falsely block
    // the save with a "Similar Song Exists" warning.
    if (!isEditing) {
      Song? duplicate;
      setSaving(true);
      try {
        duplicate = await checkForDuplicates(
          songRepo: songRepo,
          uid: uid,
          bandId: bandId,
        );
      } catch (e) {
        // Saved without the check is better than not saved.
        debugPrint('Duplicate check skipped: $e');
      }
      setSaving(false);
      // The user left meanwhile: leaving saves the song.
      if (!context.mounted) return false;
      if (duplicate != null) {
        final proceed = await _showDuplicateWarning(context, duplicate);
        if (!proceed || !context.mounted) return false;
      }
    }

    // Proceed with save
    return saveSong(
      songRepo: songRepo,
      uid: uid,
      bandId: bandId,
      isEditing: isEditing,
      existingSong: existingSong,
    );
  }

  /// Show duplicate warning dialog
  Future<bool> _showDuplicateWarning(
    BuildContext context,
    Song duplicate,
  ) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(
          Icons.warning_amber_rounded,
          color: MonoPulseColors.warning,
        ),
        title: const Text('Similar Song Exists'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '"${duplicate.title}" by ${duplicate.artist}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: MonoPulseSpacing.lg),
            const Text(
              'A similar song already exists in your library. '
              'Do you want to:',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false), // Cancel
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true), // Proceed anyway
            child: const Text('Save Anyway'),
          ),
        ],
      ),
    );

    return result ?? false;
  }

  Future<String?> _canonicalSongIdFor(SongSuggestion? suggestion) async {
    if (suggestion == null) return null;

    final canonicalSongId = suggestion.canonicalSongId;
    if (canonicalSongId != null && canonicalSongId.isNotEmpty) {
      return canonicalSongId;
    }

    if (suggestion.source == SuggestionSource.musicbrainz) {
      final service = ref.read(canonicalSongFunctionServiceProvider);
      final result = await service.ensureFromSuggestion(suggestion);
      return result.canonicalSongId;
    }

    return null;
  }

  /// Whether [song] is linked to the catalog.
  ///
  /// A linked song is saved after a read from the server, and updated in a
  /// transaction. Neither works from the offline queue, so a network error
  /// there means the edit is not stored anywhere: a failure, not "queued".
  bool _isLinked(Song song) => (song.canonicalSongId ?? '').isNotEmpty;

  /// The song form's own fields, as `Song.toJson` names them.
  static const _formFields = [
    'title',
    'artist',
    'originalKey',
    'originalBPM',
    'ourKey',
    'ourBPM',
    'links',
    'notes',
    'tags',
    'spotifyUrl',
    'accentBeats',
    'regularBeats',
    'beatModes',
    'sections',
  ];

  /// Form fields (JSON-encoded) as they were when loaded or last saved; what
  /// differs from this is the user's own edit. Null for a new song.
  Map<String, String>? _base;

  /// The stored copy handed to the last save, and what that save wrote. Until
  /// the library stream emits a newer copy, [_written] is the newest one.
  Song? _lastExisting;
  Song? _written;

  void _startFrom(Song? song) {
    _draftId = null;
    _base = song == null ? null : _encodeFields(_throughForm(song));
    _lastExisting = null;
    _written = null;
  }

  static Map<String, String> _encodeFields(Song song) {
    final json = song.toJson();
    return {for (final f in _formFields) f: jsonEncode(json[f])};
  }

  /// The form fields the user changed since the song was opened or last saved.
  List<String> _changedFields(Song form) {
    final base = _base;
    if (base == null) return const [];
    final ours = _encodeFields(form);
    return [
      for (final f in _formFields)
        if (ours[f] != base[f]) f,
    ];
  }

  /// [song] as an untouched form would write it back, so the form's own clean
  /// up (trimming, the default beat grid) does not look like an edit.
  static Song _throughForm(Song song) {
    final data = SongFormData.fromSong(song);
    if (data.beatModes.isEmpty) data.initializeBeatModes();
    return data.toSong(id: song.id, createdAt: song.createdAt);
  }

  /// [form] with every field the user did not touch taken from [existing], the
  /// newest stored copy, so saving does not undo a bandmate's change. When both
  /// changed the same field the save is refused instead of picking a loser.
  Song _keepOthersEdits(Song form, Song? existing) {
    final base = _base;
    if (base == null || existing == null) return form;
    final latest = identical(existing, _lastExisting)
        ? _written ?? existing
        : existing;
    final ours = _encodeFields(form);
    final theirs = _encodeFields(_throughForm(latest));
    final latestJson = latest.toJson();
    final merged = form.toJson();
    for (final f in _formFields) {
      if (ours[f] == base[f]) {
        merged[f] = latestJson[f];
      } else if (theirs[f] != base[f] && theirs[f] != ours[f]) {
        throw ApiError.validation(
          message: 'This song changed in another session. Reload it before saving again.',
        );
      }
    }
    return Song.fromJson(merged);
  }

  /// Writes [song] and remembers what is now stored. [startedFrom] is [_base]
  /// when the save began: another song may have been opened in the form since.
  /// True when the server did not answer and the write waits in the queue.
  Future<bool> _write(
    Song song, {
    required Song form,
    required Map<String, String>? startedFrom,
    required Song? existing,
    required SongRepository songRepo,
    required String uid,
    required String? bandId,
    required bool isEditing,
  }) async {
    var queued = false;
    try {
      if (bandId != null) {
        if (isEditing) {
          await songRepo.updateBandSong(song, bandId);
        } else {
          await songRepo.saveBandSong(song, bandId);
        }
      } else {
        if (isEditing) {
          await songRepo.updateSong(song, uid: uid);
        } else {
          await songRepo.saveSong(song, uid: uid);
        }
      }
    } catch (e, stackTrace) {
      final error = e is ApiError
          ? e
          : ApiError.fromException(e, stackTrace: stackTrace);
      if (!error.isNetwork || _isLinked(song)) rethrow;
      queued = true;
    }
    if (startedFrom == null || !identical(_base, startedFrom)) return queued;
    _base = _encodeFields(form);
    _lastExisting = existing;
    _written = song;
    return queued;
  }
}
