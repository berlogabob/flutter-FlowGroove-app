// FlowGroove Analytics Events Definition
// Centralized event definitions for Firebase Analytics
//
// This file defines all analytics events used in the FlowGroove app.
// Each event is strongly typed with required and optional parameters.

import '../models/band.dart';
import '../models/setlist.dart';
import '../models/song.dart';

/// Analytics event names - single source of truth
class AnalyticsEvents {
  // Authentication
  static const String login = 'login';
  static const String loginSuccess = 'login_success';
  static const String logout = 'logout';
  static const String signup = 'signup';

  // Band Management
  static const String bandCreated = 'band_created';
  static const String bandJoined = 'band_joined';
  static const String bandDeleted = 'band_deleted';
  static const String memberRemoved = 'member_removed';

  // Song Management
  static const String songAdded = 'song_added';
  static const String songEdited = 'song_edited';
  static const String songDeleted = 'song_deleted';
  static const String songShared = 'song_shared';

  // Setlist Management
  static const String setlistCreated = 'setlist_created';
  static const String setlistEdited = 'setlist_edited';
  static const String setlistDeleted = 'setlist_deleted';
  static const String setlistExported = 'setlist_exported';

  // Tools Usage
  static const String metronomeStarted = 'metronome_started';
  static const String tunerUsed = 'tuner_used';
  static const String tunerOpened = 'tuner_opened';
  static const String tunerPermissionPrompted = 'tuner_permission_prompted';
  static const String tunerPermissionGranted = 'tuner_permission_granted';
  static const String tunerPermissionDenied = 'tuner_permission_denied';
  static const String tunerListenStarted = 'tuner_listen_started';
  static const String tunerListenStopped = 'tuner_listen_stopped';
  static const String tunerToneStarted = 'tuner_tone_started';
  static const String tunerToneStopped = 'tuner_tone_stopped';
  static const String tunerInTuneReached = 'tuner_in_tune_reached';
  static const String tunerPresetSelected = 'tuner_preset_selected';
  static const String tunerPresetSaved = 'tuner_preset_saved';
  static const String tunerSongPresetLinked = 'tuner_song_preset_linked';

  // Drum Machine
  static const String drumPatternImported = 'drum_pattern_imported';
  static const String drumPatternSaved = 'drum_pattern_saved';
  static const String drumPlayStarted = 'drum_play_started';
  static const String drumSyncToggled = 'drum_sync_toggled';

  // Navigation

  // Features
  static const String pdfExported = 'pdf_exported';
  static const String csvExported = 'csv_exported';

  // Song Lab (#67)
  static const String labEntryAdded = 'lab_entry_added';

  // HEART framework (UX audit, 2026-07)
  static const String backUsed = 'back_used';
  static const String menuOpened = 'menu_opened';
  static const String undoShown = 'undo_shown';
  static const String undoUsed = 'undo_used';
  static const String filterZeroResults = 'filter_zero_results';
  static const String searchSongOpen = 'search_song_open';
  static const String songSearch = 'song_search';
  static const String inviteGenerated = 'invite_generated';
  static const String inviteLinkOpened = 'invite_link_opened';
  static const String bandOpened = 'band_opened';
  static const String toolOpened = 'tool_opened';
  static const String practiceSession = 'practice_session';
  static const String rehearsalCreated = 'rehearsal_created';
  static const String setlistSaved = 'setlist_saved';
  static const String consentChanged = 'consent_changed';
  static const String supportContacted = 'support_contacted';
  static const String bandContentViewed = 'band_content_viewed';

  // Perform (UX audit 2026-08-18, P2-2)
  static const String performanceSheetOpened = 'performance_sheet_opened';
  static const String stageModeEntered = 'stage_mode_entered';
  static const String concertModeStarted = 'concert_mode_started';
  static const String setlistPerformed = 'setlist_performed';
  static const String gigOverrideSet = 'gig_override_set';

  // Rehearsal funnel (P2-3)
  static const String availabilityVoted = 'availability_voted';
  static const String rehearsalConfirmed = 'rehearsal_confirmed';
  static const String rehearsalCalendarExport = 'rehearsal_calendar_export';

  // Event Sharing
  static const String eventShareCreated = 'event_share_created';
  static const String eventLinkOpened = 'event_link_opened';
  static const String eventSuggestionSubmitted = 'event_suggestion_submitted';
}

/// User property names
class AnalyticsUserProperties {
  static const String role = 'role';
  static const String bandCount = 'band_count';
  static const String songCount = 'song_count';
  static const String setlistCount = 'setlist_count';
  static const String accountAge = 'account_age_days';
  static const String hasBands = 'has_bands';
}

/// Event parameter keys for consistency
class AnalyticsParams {
  // Common
  static const String platform = 'platform';

  // Band
  static const String bandId = 'band_id';
  static const String bandName = 'band_name';
  static const String memberCount = 'member_count';
  static const String inviteCode = 'invite_code';
  static const String memberRole = 'member_role';

  // Song
  static const String songId = 'song_id';
  static const String songTitle = 'song_title';
  static const String artistName = 'artist_name';
  static const String hasLyrics = 'has_lyrics';
  static const String hasChords = 'has_chords';
  static const String bpm = 'bpm';
  static const String timeSignature = 'time_signature';
  static const String fieldsChanged = 'fields_changed';
  static const String isCopy = 'is_copy';
  static const String originalSongId = 'original_song_id';

  // Setlist
  static const String setlistId = 'setlist_id';
  static const String setlistName = 'setlist_name';
  static const String songCount = 'song_count';
  static const String exportFormat = 'export_format';
  static const String hasEventDate = 'has_event_date';
  static const String hasLocation = 'has_location';

  // Metronome
  static const String subdivision = 'subdivision';
  static const String soundType = 'sound_type';
  static const String volume = 'volume';

  // Tuner
  static const String mode = 'mode';
  static const String cents = 'cents';

  // Drum
  static const String syncWithClick = 'sync_with_click';
  static const String hitCount = 'hit_count';

  // Screen

  // Export
  static const String format = 'format';
  static const String itemCount = 'item_count';

  // User
  static const String userId = 'user_id';
  static const String email = 'email';
  static const String createdAt = 'created_at';
}

/// Type-safe analytics event data
abstract class AnalyticsEventData {
  const AnalyticsEventData({required this.eventName, required this.parameters});
  final String eventName;
  final Map<String, Object> parameters;

  Map<String, Object> toParameters() => parameters;
}

// Authentication Events
// Band Events
class BandCreatedEventData extends AnalyticsEventData {
  BandCreatedEventData({
    required String bandId,
    required String bandName,
    required int memberCount,
  }) : super(
         eventName: AnalyticsEvents.bandCreated,
         parameters: {
           AnalyticsParams.bandId: bandId,
           AnalyticsParams.bandName: bandName,
           AnalyticsParams.memberCount: memberCount,
         },
       );

  factory BandCreatedEventData.fromBand(Band band) {
    return BandCreatedEventData(
      bandId: band.id,
      bandName: band.name,
      memberCount: band.members.length,
    );
  }
}

// Song Events
class SongAddedEventData extends AnalyticsEventData {
  SongAddedEventData({
    required String songId,
    required String songTitle,
    required String artistName,
    required bool hasLyrics,
    required bool hasChords,
    int? bpm,
    String? timeSignature,
    String? bandId,
  }) : super(
         eventName: AnalyticsEvents.songAdded,
         parameters: {
           AnalyticsParams.songId: songId,
           AnalyticsParams.songTitle: songTitle,
           AnalyticsParams.artistName: artistName,
           AnalyticsParams.hasLyrics: hasLyrics,
           AnalyticsParams.hasChords: hasChords,
           AnalyticsParams.bpm: ?bpm,
           AnalyticsParams.timeSignature: ?timeSignature,
           AnalyticsParams.bandId: ?bandId,
         },
       );

  factory SongAddedEventData.fromSong(Song song) {
    return SongAddedEventData(
      songId: song.id,
      songTitle: song.title,
      artistName: song.artist,
      hasLyrics: false, // Would need to check actual content
      hasChords: false, // Would need to check actual content
      bpm: song.originalBPM ?? song.ourBPM,
      timeSignature: '${song.accentBeats}/${song.regularBeats}',
      bandId: song.bandId,
    );
  }
}

// Setlist Events
class SetlistCreatedEventData extends AnalyticsEventData {
  SetlistCreatedEventData({
    required String setlistId,
    required String setlistName,
    required String bandId,
    required int songCount,
    bool hasEventDate = false,
    bool hasLocation = false,
  }) : super(
         eventName: AnalyticsEvents.setlistCreated,
         parameters: {
           AnalyticsParams.setlistId: setlistId,
           AnalyticsParams.setlistName: setlistName,
           AnalyticsParams.bandId: bandId,
           AnalyticsParams.songCount: songCount,
           AnalyticsParams.hasEventDate: hasEventDate,
           AnalyticsParams.hasLocation: hasLocation,
         },
       );

  factory SetlistCreatedEventData.fromSetlist(Setlist setlist) {
    return SetlistCreatedEventData(
      setlistId: setlist.id,
      setlistName: setlist.name,
      bandId: setlist.bandId,
      songCount: setlist.songIds.length,
      hasEventDate: setlist.eventDateTime != null,
      hasLocation: setlist.eventLocation != null,
    );
  }
}

// Metronome Events
// Drum Events
class DrumPatternImportedEventData extends AnalyticsEventData {
  DrumPatternImportedEventData({required String filePath})
    : super(
        eventName: AnalyticsEvents.drumPatternImported,
        parameters: {'file_path': filePath},
      );
}

class DrumPatternSavedEventData extends AnalyticsEventData {
  DrumPatternSavedEventData({required String drumPatternId, int? hitCount})
    : super(
        eventName: AnalyticsEvents.drumPatternSaved,
        parameters: {
          'drum_pattern_id': drumPatternId,
          AnalyticsParams.hitCount: ?hitCount,
        },
      );
}

class DrumPlayStartedEventData extends AnalyticsEventData {
  DrumPlayStartedEventData({required int bpm, int? hitCount})
    : super(
        eventName: AnalyticsEvents.drumPlayStarted,
        parameters: {
          AnalyticsParams.bpm: bpm,
          AnalyticsParams.hitCount: ?hitCount,
        },
      );
}

class DrumSyncToggledEventData extends AnalyticsEventData {
  DrumSyncToggledEventData({required bool syncWithClick})
    : super(
        eventName: AnalyticsEvents.drumSyncToggled,
        parameters: {AnalyticsParams.syncWithClick: syncWithClick},
      );
}

// Tuner Events
// Screen View Events
