// FlowGroove Analytics Service
// Centralized service for all Firebase Analytics tracking
//
// This service provides a type-safe, centralized interface for logging
// analytics events throughout the FlowGroove application.
//
// Usage:
//   await AnalyticsService.logBandCreated(bandId: 'id', memberCount: 1);
//   await AnalyticsService.setUserProperties(user: user);

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';

import '../models/band.dart';
import '../models/setlist.dart';
import '../models/song.dart';
import '../models/user.dart';
import 'analytics_events.dart';

/// Centralized analytics service for FlowGroove
///
/// Provides type-safe methods for logging all analytics events.
/// All events are logged to Firebase Analytics with consistent parameter naming.
///
/// Every event goes through [_log]. It sends only the parameters listed in
/// [AnalyticsParams.allowed]: ids, counts, fixed words and 0 or 1. Text a user
/// typed is never a parameter.
class AnalyticsService {
  static final FirebaseAnalytics _analytics = FirebaseAnalytics.instance;
  static const bool _debugMode = kDebugMode;

  /// Whether analytics events are allowed to leave the device. Wired from
  /// `analyticsConsentProvider` at startup and on toggle (mirrors how
  /// `keepScreenOnProvider` drives the wakelock). Defaults to true so
  /// behavior is unchanged until the provider's async load resolves.
  ///
  /// This flag is only the in-Dart half. The consent provider also calls
  /// [setAnalyticsCollectionEnabled], which is what actually stops Firebase's
  /// automatic events (session_start, user_engagement) that no Dart-side flag
  /// can reach.
  static bool enabled = true;

  /// A guest of an event link, without an account: nothing is collected,
  /// whatever the switch says. The link open is counted by the server.
  static bool get isGuestVisit => _guestVisit;
  static bool _guestVisit = false;

  /// Whether collection was ever switched on in this run. On the web, any call
  /// into the SDK starts Google Analytics, so a guest must not make one.
  static bool _sdkStarted = false;

  /// Tells the service where the app is: a signed-out visitor who reaches the
  /// event link page is a guest until someone signs in.
  static Future<void> onLocation(String path, {required bool signedIn}) async {
    final guest =
        !signedIn && (_guestVisit || path == '/event' || path == '/event/');
    if (guest == _guestVisit) return;
    _guestVisit = guest;
    await setAnalyticsCollectionEnabled(enabled);
  }

  /// Test seam: counts every event that passed the [enabled] guard and
  /// reached (or attempted to reach) `FirebaseAnalytics`, regardless of
  /// whether the SDK call itself succeeds. Firebase isn't initialized in the
  /// unit test environment, so tests assert on this counter instead of
  /// mocking `FirebaseAnalytics.instance`.
  @visibleForTesting
  static int debugLogAttempts = 0;

  /// Test seam: the last value passed to [setAnalyticsCollectionEnabled].
  /// Firebase isn't initialized under unit test, so the SDK call itself is a
  /// no-op — tests assert on this instead.
  @visibleForTesting
  static bool? debugCollectionEnabled;

  /// Initialize analytics service
  static Future<void> initialize() async {
    try {
      // Honour stored consent, don't hard-enable. The consent provider's async
      // load races this; both paths write the same stored value, so whichever
      // lands last is still correct.
      await setAnalyticsCollectionEnabled(enabled);

      // Set session timeout for better session tracking
      // Note: setSessionTimeoutDuration is not supported on Web
      if (!kIsWeb) {
        await _analytics.setSessionTimeoutDuration(const Duration(minutes: 30));
      }

      if (_debugMode) {
        debugPrint('✅ Analytics Service initialized');
        if (!kIsWeb) {
          final appId = await _analytics.appInstanceId;
          debugPrint('📱 App Instance ID: $appId');
        } else {
          debugPrint('🌐 Web platform detected - using Google Analytics 4');
        }
      }
    } catch (e) {
      debugPrint('❌ Analytics Service initialization failed: $e');
      if (kDebugMode) rethrow;
    }
  }

  // ============================================================
  // AUTHENTICATION EVENTS
  // ============================================================

  /// Log user login
  static Future<void> logLogin({required String loginMethod}) =>
      _log(AnalyticsEvents.login, {'method': loginMethod});

  /// Log successful login
  static Future<void> logLoginSuccess({required String loginMethod}) =>
      _log(AnalyticsEvents.loginSuccess, {'method': loginMethod});

  /// Log successful demo login. One event per login: the method says it was
  /// the demo account.
  static Future<void> logDemoLogin() => logLogin(loginMethod: 'demo');

  /// Log user logout
  static Future<void> logLogout() => _log(AnalyticsEvents.logout);

  /// Log user signup
  static Future<void> logSignup({required String signupMethod}) =>
      _log(AnalyticsEvents.signup, {'method': signupMethod});

  // ============================================================
  // BAND MANAGEMENT EVENTS
  // ============================================================

  /// Log band creation
  static Future<void> logBandCreated({
    required String bandId,
    required int memberCount,
  }) => _log(AnalyticsEvents.bandCreated, {
    AnalyticsParams.bandId: bandId,
    AnalyticsParams.memberCount: memberCount,
  });

  /// Log band creation from Band object
  static Future<void> logBandCreatedFromBand(Band band) =>
      logBandCreated(bandId: band.id, memberCount: band.members.length);

  /// A: a user joined a band. [source] is 'link' when the join screen was
  /// opened from an invite link/App Link with the code filled in, 'code' when
  /// the code was typed. The invite code and band name are never sent: a code
  /// is a join credential, and a band name is user-written text.
  static Future<void> logBandJoined({
    required String bandId,
    required String source,
  }) => _log(AnalyticsEvents.bandJoined, {
    AnalyticsParams.bandId: bandId,
    'source': source,
  });

  /// Log member removed
  static Future<void> logMemberRemoved({
    required String bandId,
    required String memberRole,
  }) => _log(AnalyticsEvents.memberRemoved, {
    AnalyticsParams.bandId: bandId,
    AnalyticsParams.memberRole: memberRole,
  });

  // ============================================================
  // SONG MANAGEMENT EVENTS
  // ============================================================

  /// Log song added
  static Future<void> logSongAdded({
    required String songId,
    required bool hasLyrics,
    required bool hasChords,
    int? bpm,
    String? timeSignature,
    String? bandId,
  }) => _log(AnalyticsEvents.songAdded, {
    AnalyticsParams.songId: songId,
    AnalyticsParams.hasLyrics: hasLyrics,
    AnalyticsParams.hasChords: hasChords,
    AnalyticsParams.bpm: ?bpm,
    AnalyticsParams.timeSignature: ?timeSignature,
    AnalyticsParams.bandId: ?bandId,
  });

  /// Log song added from Song object
  static Future<void> logSongAddedFromSong(Song song) => logSongAdded(
    songId: song.id,
    hasLyrics: false, // Would need actual content check
    hasChords: false, // Would need actual content check
    bpm: song.originalBPM ?? song.ourBPM,
    timeSignature: '${song.accentBeats}/${song.regularBeats}',
    bandId: song.bandId,
  );

  /// Log song edited
  static Future<void> logSongEdited({
    required String songId,
    required List<String> fieldsChanged,
  }) => _log(AnalyticsEvents.songEdited, {
    AnalyticsParams.songId: songId,
    AnalyticsParams.fieldsChanged: fieldsChanged.join(','),
  });

  /// Log song deleted
  /// Logged from the repository choke point, so only the id is available.
  static Future<void> logSongDeleted({required String songId}) =>
      _log(AnalyticsEvents.songDeleted, {AnalyticsParams.songId: songId});

  /// Log song shared
  static Future<void> logSongShared({
    required String songId,
    required String shareMethod,
  }) => _log(AnalyticsEvents.songShared, {
    AnalyticsParams.songId: songId,
    'share_method': shareMethod,
  });

  // ============================================================
  // SETLIST MANAGEMENT EVENTS
  // ============================================================

  /// Log setlist created
  static Future<void> logSetlistCreated({
    required String setlistId,
    required String bandId,
    required int songCount,
    bool hasEventDate = false,
    bool hasLocation = false,
  }) => _log(AnalyticsEvents.setlistCreated, {
    AnalyticsParams.setlistId: setlistId,
    AnalyticsParams.bandId: bandId,
    AnalyticsParams.songCount: songCount,
    AnalyticsParams.hasEventDate: hasEventDate,
    AnalyticsParams.hasLocation: hasLocation,
  });

  /// Log setlist created from Setlist object
  static Future<void> logSetlistCreatedFromSetlist(Setlist setlist) =>
      logSetlistCreated(
        setlistId: setlist.id,
        bandId: setlist.bandId,
        songCount: setlist.songIds.length,
        hasEventDate: setlist.eventDateTime != null,
        hasLocation: setlist.eventLocation != null,
      );

  /// Log setlist deleted
  static Future<void> logSetlistDeleted({required String setlistId}) => _log(
    AnalyticsEvents.setlistDeleted,
    {AnalyticsParams.setlistId: setlistId},
  );

  /// Log setlist exported
  static Future<void> logSetlistExported({
    required String setlistId,
    required String format,
    required int songCount,
  }) => _log(AnalyticsEvents.setlistExported, {
    AnalyticsParams.setlistId: setlistId,
    AnalyticsParams.exportFormat: format,
    AnalyticsParams.songCount: songCount,
  });

  // ============================================================
  // TOOLS USAGE EVENTS
  // ============================================================

  /// Log metronome started
  static Future<void> logMetronomeStarted({
    required int bpm,
    required String timeSignature,
    int subdivision = 1,
    String soundType = 'digital',
  }) => _log(AnalyticsEvents.metronomeStarted, {
    AnalyticsParams.bpm: bpm,
    AnalyticsParams.timeSignature: timeSignature,
    AnalyticsParams.subdivision: subdivision,
    AnalyticsParams.soundType: soundType,
  });

  /// Log a tuner lifecycle event. Parameters must never contain audio data.
  static Future<void> logTunerEvent(
    String name, [
    Map<String, Object>? parameters,
  ]) async {
    const allowedEvents = <String>{
      AnalyticsEvents.tunerOpened,
      AnalyticsEvents.tunerPermissionPrompted,
      AnalyticsEvents.tunerPermissionGranted,
      AnalyticsEvents.tunerPermissionDenied,
      AnalyticsEvents.tunerListenStarted,
      AnalyticsEvents.tunerListenStopped,
      AnalyticsEvents.tunerToneStarted,
      AnalyticsEvents.tunerToneStopped,
      AnalyticsEvents.tunerInTuneReached,
      AnalyticsEvents.tunerPresetSelected,
      AnalyticsEvents.tunerPresetSaved,
      AnalyticsEvents.tunerSongPresetLinked,
    };
    if (!allowedEvents.contains(name)) {
      throw ArgumentError.value(name, 'name', 'Unknown tuner event');
    }
    await _log(name, parameters);
  }

  // ============================================================
  // DRUM MACHINE EVENTS
  // ============================================================

  /// Log an imported drum pattern.
  static Future<void> logDrumPatternImported({required int hitCount}) => _log(
    AnalyticsEvents.drumPatternImported,
    {AnalyticsParams.hitCount: hitCount},
  );

  /// Log a saved drum pattern.
  static Future<void> logDrumPatternSaved({required int hitCount}) => _log(
    AnalyticsEvents.drumPatternSaved,
    {AnalyticsParams.hitCount: hitCount},
  );

  /// Log drum play started.
  static Future<void> logDrumPlayStarted({required bool syncWithClick}) => _log(
    AnalyticsEvents.drumPlayStarted,
    {AnalyticsParams.syncWithClick: syncWithClick},
  );

  /// Log drum sync toggled.
  static Future<void> logDrumSyncToggled({required bool enabled}) => _log(
    AnalyticsEvents.drumSyncToggled,
    {AnalyticsParams.syncWithClick: enabled},
  );

  // Navigation: `screen_view` comes from the router's FirebaseAnalyticsObserver
  // (see createAppRouter), not from anything in this file.

  // ============================================================
  // EXPORT EVENTS
  // ============================================================

  /// Log PDF export
  static Future<void> logPdfExported({
    required String itemType,
    required int itemCount,
  }) => _log(AnalyticsEvents.pdfExported, {
    'item_type': itemType,
    AnalyticsParams.itemCount: itemCount,
  });

  /// Log CSV export
  static Future<void> logCsvExported({
    required String itemType,
    required int itemCount,
  }) => _log(AnalyticsEvents.csvExported, {
    'item_type': itemType,
    AnalyticsParams.itemCount: itemCount,
  });

  // ============================================================
  // USER PROPERTIES
  // ============================================================

  /// Set user properties for segmentation.
  ///
  /// song_count / setlist_count were dropped: the caller only has the user
  /// doc, which carries no such totals, so both were always reported as 0.
  /// Counting them would cost two aggregate reads per sign-in for properties
  /// nothing segments on today.
  static Future<void> setUserProperties({
    required AppUser user,
    int? bandCount,
  }) async {
    try {
      // Set user properties
      await _analytics.setUserProperty(
        name: AnalyticsUserProperties.role,
        value: 'musician',
      );

      if (bandCount != null) {
        await _analytics.setUserProperty(
          name: AnalyticsUserProperties.bandCount,
          value: bandCount.toString(),
        );
      }

      // Account age in days
      final accountAgeDays = DateTime.now().difference(user.createdAt).inDays;
      await _analytics.setUserProperty(
        name: AnalyticsUserProperties.accountAge,
        value: accountAgeDays.toString(),
      );

      // Has bands
      await _analytics.setUserProperty(
        name: AnalyticsUserProperties.hasBands,
        value: user.bandIds.isNotEmpty.toString(),
      );

      if (_debugMode) {
        debugPrint('📊 User Properties: bands=$bandCount');
      }
    } catch (e) {
      _logError('setUserProperties', e);
    }
  }

  // ============================================================
  // HEART FRAMEWORK EVENTS (UX audit, 2026-07)
  // ============================================================

  /// Central choke point for every event.
  static Future<void> _log(
    String name, [
    Map<String, Object>? parameters,
  ]) async {
    if (!enabled || _guestVisit) return;
    debugLogAttempts++;
    try {
      // GA4 takes only string and number values. A bool trips the plugin's
      // debug assert (the event is lost in debug builds and DebugView) and is
      // not a valid value in release either, so send flags as 1/0.
      final sent = parameters == null
          ? null
          : <String, Object>{
              for (final MapEntry(:key, :value) in parameters.entries)
                if (AnalyticsParams.allowed.contains(key))
                  key: value is bool ? (value ? 1 : 0) : value,
            };
      await _analytics.logEvent(name: name, parameters: sent);
      if (_debugMode) {
        debugPrint('📊 Event: $name${sent != null ? ' $sent' : ''}');
      }
    } catch (e) {
      _logError(name, e);
    }
  }

  /// A share link was created; never send its token or recipient details.
  static Future<void> logEventShareCreated() =>
      _log(AnalyticsEvents.eventShareCreated);

  /// An event link was opened; never send its URL or token.
  static Future<void> logEventLinkOpened() =>
      _log(AnalyticsEvents.eventLinkOpened);

  /// A suggestion was submitted; never send its text or author details.
  static Future<void> logEventSuggestionSubmitted() =>
      _log(AnalyticsEvents.eventSuggestionSubmitted);

  /// E: a Song Lab entry was created (#67). [type] is the LabEntryType name.
  static Future<void> logLabEntryAdded({required String type}) =>
      _log(AnalyticsEvents.labEntryAdded, {'type': type});

  /// T: back navigation used — the in-app Back button ('ui') or a system
  /// back gesture/button intercepted by a `PopScope` ('system').
  static Future<void> logBackUsed({required String source}) =>
      _log(AnalyticsEvents.backUsed, {'source': source});

  /// T: the app-wide `⋮` menu sheet was opened. [screen] is the sheet's title,
  /// which on many screens is a name the user typed, so only the fixed titles
  /// are sent.
  static Future<void> logMenuOpened({required String screen}) =>
      _log(AnalyticsEvents.menuOpened, {
        'screen': AnalyticsParams.fixedScreens.contains(screen)
            ? screen
            : 'other',
      });

  /// T: an undo-capable snackbar was shown for [action].
  static Future<void> logUndoShown({required String action}) =>
      _log(AnalyticsEvents.undoShown, {'action': action});

  /// T: the user tapped Undo on a snackbar shown for [action].
  static Future<void> logUndoUsed({required String action}) =>
      _log(AnalyticsEvents.undoUsed, {'action': action});

  /// T: a key or BPM filter on the songs list produced zero results.
  static Future<void> logFilterZeroResults({
    required String filterType,
    required String value,
  }) => _log(AnalyticsEvents.filterZeroResults, {
    'filter_type': filterType,
    'value': value,
  });

  /// T: a song card was opened while a search query was active.
  static Future<void> logSearchSongOpen() =>
      _log(AnalyticsEvents.searchSongOpen);

  /// T: a search began on the songs list (the query went from empty to
  /// non-empty). The denominator for `search_song_open`; the query text is
  /// never sent.
  static Future<void> logSongSearch() => _log(AnalyticsEvents.songSearch);

  /// A: a band invite (QR/code/link) was generated or shared.
  static Future<void> logInviteGenerated({required String bandId}) =>
      _log(AnalyticsEvents.inviteGenerated, {AnalyticsParams.bandId: bandId});

  /// A: an external invite link/App Link was opened (before join completes).
  static Future<void> logInviteLinkOpened() =>
      _log(AnalyticsEvents.inviteLinkOpened);

  /// A: a band screen was opened. Ponytail version of the audit's
  /// "first open after join" (`joined_band_opened`) — cheaply attributing
  /// "first" isn't available at this call site, so this fires on every open
  /// of `TheBandScreen`; see the report for detail.
  static Future<void> logBandOpened({required String bandId}) =>
      _log(AnalyticsEvents.bandOpened, {AnalyticsParams.bandId: bandId});

  /// E: a tool screen (metronome/tuner/practice) was opened.
  static Future<void> logToolOpened({required String tool}) =>
      _log(AnalyticsEvents.toolOpened, {'tool': tool});

  /// E: a metronome practice segment ran from start to stop/navigate.
  static Future<void> logPracticeSession({required int lengthMs}) =>
      _log(AnalyticsEvents.practiceSession, {'length_ms': lengthMs});

  /// R: a rehearsal proposal was created (not edits).
  static Future<void> logRehearsalCreated({required String bandId}) =>
      _log(AnalyticsEvents.rehearsalCreated, {AnalyticsParams.bandId: bandId});

  /// R: a setlist save completed. [isBand]: shared band setlist vs. personal.
  /// Its own event name: it used to share `setlist_edited` with a different
  /// parameter shape.
  /// [bandId] is sent for band setlists so saves can be counted per band
  /// (a second member editing a shared setlist is a collaboration signal).
  static Future<void> logSetlistSaved({required bool isBand, String? bandId}) =>
      _log(AnalyticsEvents.setlistSaved, {
        'is_band': isBand,
        if (isBand) AnalyticsParams.bandId: ?bandId,
      });

  /// H: the analytics switch in Settings changed. Logged while collection is
  /// still on: before turning it off, after turning it on.
  static Future<void> logConsentChanged({required bool enabled}) =>
      _log(AnalyticsEvents.consentChanged, {'enabled': enabled});

  /// H: someone opened a support channel from the app.
  static Future<void> logSupportContacted({required String channel}) =>
      _log(AnalyticsEvents.supportContacted, {'channel': channel});

  /// A: a band member opened band content (a band song).
  static Future<void> logBandContentViewed({
    required String bandId,
    required String type,
  }) => _log(AnalyticsEvents.bandContentViewed, {
    AnalyticsParams.bandId: bandId,
    'type': type,
  });

  /// E: a song's Sheet tab was shown.
  static Future<void> logPerformanceSheetOpened() =>
      _log(AnalyticsEvents.performanceSheetOpened);

  /// E: full-screen stage mode opened for a song.
  static Future<void> logStageModeEntered() =>
      _log(AnalyticsEvents.stageModeEntered);

  /// E: concert mode opened.
  static Future<void> logConcertModeStarted({required bool hasSetlist}) =>
      _log(AnalyticsEvents.concertModeStarted, {'has_setlist': hasSetlist});

  /// E: a setlist was loaded to perform (Perform button or Menu).
  static Future<void> logSetlistPerformed({
    required bool isBand,
    required int songCount,
  }) => _log(AnalyticsEvents.setlistPerformed, {
    'is_band': isBand,
    AnalyticsParams.songCount: songCount,
  });

  /// E: a setlist song got (or lost) its own key/BPM for this gig (P1-4).
  static Future<void> logGigOverrideSet({
    required bool isBand,
    required bool hasKey,
    required bool hasBpm,
  }) => _log(AnalyticsEvents.gigOverrideSet, {
    'is_band': isBand,
    'has_key': hasKey,
    'has_bpm': hasBpm,
  });

  /// R: a member answered a rehearsal time slot. [bandId] lets a band count
  /// how many of its members vote (members active together).
  static Future<void> logAvailabilityVoted({
    required String answer,
    required String bandId,
  }) => _log(AnalyticsEvents.availabilityVoted, {
    'answer': answer,
    AnalyticsParams.bandId: bandId,
  });

  /// R: a rehearsal time was confirmed.
  static Future<void> logRehearsalConfirmed({required String bandId}) => _log(
    AnalyticsEvents.rehearsalConfirmed,
    {AnalyticsParams.bandId: bandId},
  );

  /// R: a confirmed rehearsal was exported to a calendar file.
  static Future<void> logRehearsalCalendarExport() =>
      _log(AnalyticsEvents.rehearsalCalendarExport);

  // ============================================================
  // UTILITY METHODS
  // ============================================================

  /// Enable analytics collection
  static Future<void> setAnalyticsCollectionEnabled(bool enabled) async {
    final on = enabled && !_guestVisit;
    debugCollectionEnabled = on;
    if (kIsWeb && !on && !_sdkStarted) return;
    _sdkStarted = true;
    try {
      await _analytics.setAnalyticsCollectionEnabled(on);
      if (_debugMode) {
        debugPrint('📊 Analytics collection ${on ? 'enabled' : 'disabled'}');
      }
    } catch (e) {
      _logError('setAnalyticsCollectionEnabled', e);
    }
  }

  /// Log error helper
  static void _logError(String method, dynamic error) {
    debugPrint('❌ Analytics Error in $method: $error');
  }
}
