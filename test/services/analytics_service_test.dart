// Analytics Service Unit Tests
// Tests for the centralized analytics service

import 'package:firebase_core/firebase_core.dart';
// Firebase Core's installed test mocks; no production dependency is needed.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/services/analytics_events.dart';
import 'package:flowgroove/services/analytics_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('event sharing transport', () {
    const channel = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.firebase_analytics_platform_interface.FirebaseAnalyticsHostApi.logEvent',
      StandardMessageCodec(),
    );
    final events = <Object?>[];
    var fail = false;

    setUpAll(() async {
      setupFirebaseCoreMocks();
      await Firebase.initializeApp();
    });
    setUp(() {
      events.clear();
      fail = false;
      AnalyticsService.enabled = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(channel, (message) async {
            events.add(message);
            return fail
                ? <Object?>['unavailable', 'SDK failure', null]
                : <Object?>[null];
          });
    });
    tearDown(() {
      AnalyticsService.enabled = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(channel, null);
    });

    test('share creation sends only its event name', () async {
      await AnalyticsService.logEventShareCreated();
      expect(events, [
        [
          {'eventName': 'event_share_created', 'parameters': null},
        ],
      ]);
    });
    test('link opening sends only its event name', () async {
      await AnalyticsService.logEventLinkOpened();
      expect(events, [
        [
          {'eventName': 'event_link_opened', 'parameters': null},
        ],
      ]);
    });
    test('suggestion submission sends only its event name', () async {
      await AnalyticsService.logEventSuggestionSubmitted();
      expect(events, [
        [
          {'eventName': 'event_suggestion_submitted', 'parameters': null},
        ],
      ]);
    });
    test('band_joined never sends the invite code or band name', () async {
      await AnalyticsService.logBandJoined(bandId: 'b1', source: 'link');
      expect(events, [
        [
          {
            'eventName': 'band_joined',
            'parameters': {'band_id': 'b1', 'source': 'link'},
          },
        ],
      ]);
    });
    test('bool parameters are sent as 1/0', () async {
      await AnalyticsService.logConsentChanged(enabled: true);
      expect(events, [
        [
          {
            'eventName': 'consent_changed',
            'parameters': {'enabled': 1},
          },
        ],
      ]);
    });
    test('song_search sends only its event name', () async {
      await AnalyticsService.logSongSearch();
      expect(events, [
        [
          {'eventName': 'song_search', 'parameters': null},
        ],
      ]);
    });
    test('availability_voted carries the band id', () async {
      await AnalyticsService.logAvailabilityVoted(answer: 'yes', bandId: 'b1');
      expect(events, [
        [
          {
            'eventName': 'availability_voted',
            'parameters': {'answer': 'yes', 'band_id': 'b1'},
          },
        ],
      ]);
    });
    test('setlist_saved sends band_id only for band setlists', () async {
      await AnalyticsService.logSetlistSaved(isBand: true, bandId: 'b1');
      await AnalyticsService.logSetlistSaved(isBand: false);
      expect(events, [
        [
          {
            'eventName': 'setlist_saved',
            'parameters': {'is_band': 1, 'band_id': 'b1'},
          },
        ],
        [
          {
            'eventName': 'setlist_saved',
            'parameters': {'is_band': 0},
          },
        ],
      ]);
    });
    for (final logEvent in <Future<void> Function()>[
      AnalyticsService.logEventShareCreated,
      AnalyticsService.logEventLinkOpened,
      AnalyticsService.logEventSuggestionSubmitted,
      AnalyticsService.logSongSearch,
      () => AnalyticsService.logBandJoined(bandId: 'b1', source: 'code'),
    ].indexed) {
      test('consent off suppresses event ${logEvent.$1}', () async {
        AnalyticsService.enabled = false;
        await logEvent.$2();
        expect(events, isEmpty);
      });
      test('SDK failure is nonfatal for event ${logEvent.$1}', () async {
        fail = true;
        await expectLater(logEvent.$2(), completes);
        expect(events, hasLength(1));
      });
    }
  });

  group('AnalyticsService', () {
    // The HEART events (added for the UX audit) route through the private
    // `_log` choke point, which is the only place `AnalyticsService.enabled`
    // is checked. `debugLogAttempts` is a @visibleForTesting seam that counts
    // every event that passed the guard and reached (or attempted to reach)
    // FirebaseAnalytics — Firebase isn't initialized in the unit test
    // environment, so this stands in for mocking `FirebaseAnalytics.instance`.
    group('consent guard (enabled flag)', () {
      setUp(() {
        AnalyticsService.debugLogAttempts = 0;
      });
      tearDown(() {
        AnalyticsService.enabled = true;
      });

      test(
        'enabled=false: a HEART event never reaches FirebaseAnalytics',
        () async {
          AnalyticsService.enabled = false;
          await AnalyticsService.logMenuOpened(screen: 'Songs');
          expect(AnalyticsService.debugLogAttempts, 0);
        },
      );

      test(
        'enabled=true: a HEART event passes the guard and is attempted',
        () async {
          AnalyticsService.enabled = true;
          await AnalyticsService.logMenuOpened(screen: 'Songs');
          expect(AnalyticsService.debugLogAttempts, 1);
        },
      );
    });
    group('Event Data Classes', () {
      test('BandCreatedEventData creates correct event', () {
        final band = Band(
          id: 'test-band',
          name: 'Test Band',
          createdBy: 'user-123',
          createdAt: DateTime.now(),
          members: [
            BandMember(
              uid: 'user-123',
              role: BandMember.roleAdmin,
              displayName: 'Test User',
            ),
          ],
        );

        final eventData = BandCreatedEventData.fromBand(band);

        expect(eventData.eventName, AnalyticsEvents.bandCreated);
        expect(eventData.parameters['band_id'], equals('test-band'));
        expect(eventData.parameters['band_name'], equals('Test Band'));
        expect(eventData.parameters['member_count'], equals(1));
      });

      test('SongAddedEventData creates correct event', () {
        final song = Song(
          id: 'test-song',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          originalBPM: 120,
        );

        final eventData = SongAddedEventData.fromSong(song);

        expect(eventData.eventName, AnalyticsEvents.songAdded);
        expect(eventData.parameters['song_id'], equals('test-song'));
        expect(eventData.parameters['song_title'], equals('Test Song'));
        expect(eventData.parameters['artist_name'], equals('Test Artist'));
      });

      test('Drum events register with the correct event names', () {
        expect(
          AnalyticsEvents.drumPatternImported,
          equals('drum_pattern_imported'),
        );
        expect(AnalyticsEvents.drumPatternSaved, equals('drum_pattern_saved'));
        expect(AnalyticsEvents.drumPlayStarted, equals('drum_play_started'));
        expect(AnalyticsEvents.drumSyncToggled, equals('drum_sync_toggled'));
      });

      test('DrumParams register the new parameter names', () {
        expect(AnalyticsParams.syncWithClick, equals('sync_with_click'));
        expect(AnalyticsParams.hitCount, equals('hit_count'));
      });

      test('DrumPatternImportedEventData creates correct event', () {
        final eventData = DrumPatternImportedEventData(filePath: 'pat.dmx');

        expect(eventData.eventName, AnalyticsEvents.drumPatternImported);
        expect(eventData.parameters['file_path'], equals('pat.dmx'));
      });

      test('DrumPatternSavedEventData creates correct event', () {
        final eventData = DrumPatternSavedEventData(
          drumPatternId: 'p1',
          hitCount: 42,
        );

        expect(eventData.eventName, AnalyticsEvents.drumPatternSaved);
        expect(eventData.parameters['drum_pattern_id'], equals('p1'));
        expect(eventData.parameters['hit_count'], equals(42));
      });

      test('DrumPlayStartedEventData creates correct event', () {
        final eventData = DrumPlayStartedEventData(bpm: 120);

        expect(eventData.eventName, AnalyticsEvents.drumPlayStarted);
        expect(eventData.parameters['bpm'], equals(120));
      });

      test('DrumSyncToggledEventData creates correct event', () {
        final eventData = DrumSyncToggledEventData(syncWithClick: true);

        expect(eventData.eventName, AnalyticsEvents.drumSyncToggled);
        expect(eventData.parameters['sync_with_click'], isTrue);
      });

      test('SetlistCreatedEventData creates correct event', () {
        final setlist = Setlist(
          id: 'test-setlist',
          bandId: 'test-band',
          name: 'Test Setlist',
          songIds: ['song1', 'song2', 'song3'],
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );

        final eventData = SetlistCreatedEventData.fromSetlist(setlist);

        expect(eventData.eventName, AnalyticsEvents.setlistCreated);
        expect(eventData.parameters['setlist_id'], equals('test-setlist'));
        expect(eventData.parameters['setlist_name'], equals('Test Setlist'));
        expect(eventData.parameters['band_id'], equals('test-band'));
        expect(eventData.parameters['song_count'], equals(3));
        expect(eventData.parameters['has_event_date'], isFalse);
      });
    });

    group('Drum service methods', () {
      // These route straight through `_analytics.logEvent` (like the legacy
      // methods), so the calls are swallowed by the try/catch in the unit test
      // environment where Firebase isn't initialized. We only assert they don't
      // throw.
      test('logDrumPatternImported logs without throwing', () async {
        await AnalyticsService.logDrumPatternImported(hitCount: 42);
      });

      test('logDrumPatternSaved logs without throwing', () async {
        await AnalyticsService.logDrumPatternSaved(hitCount: 42);
      });

      test('logDrumPlayStarted logs without throwing', () async {
        await AnalyticsService.logDrumPlayStarted(syncWithClick: true);
      });

      test('logDrumSyncToggled logs without throwing', () async {
        await AnalyticsService.logDrumSyncToggled(enabled: true);
      });
    });

    group('Analytics Constants', () {
      test('AnalyticsEvents has all required event names', () {
        // Authentication
        expect(AnalyticsEvents.login, equals('login'));
        expect(AnalyticsEvents.loginSuccess, equals('login_success'));
        expect(AnalyticsEvents.logout, equals('logout'));

        // Band management
        expect(AnalyticsEvents.bandCreated, equals('band_created'));
        expect(AnalyticsEvents.bandJoined, equals('band_joined'));
        expect(AnalyticsEvents.bandDeleted, equals('band_deleted'));

        // Song management
        expect(AnalyticsEvents.songAdded, equals('song_added'));
        expect(AnalyticsEvents.songEdited, equals('song_edited'));
        expect(AnalyticsEvents.songDeleted, equals('song_deleted'));

        // Setlist management
        expect(AnalyticsEvents.setlistCreated, equals('setlist_created'));
        expect(AnalyticsEvents.setlistExported, equals('setlist_exported'));

        // Tools
        expect(AnalyticsEvents.metronomeStarted, equals('metronome_started'));
        expect(AnalyticsEvents.tunerUsed, equals('tuner_used'));
      });

      test('AnalyticsUserProperties has all required properties', () {
        expect(AnalyticsUserProperties.role, equals('role'));
        expect(AnalyticsUserProperties.bandCount, equals('band_count'));
        expect(AnalyticsUserProperties.songCount, equals('song_count'));
        expect(AnalyticsUserProperties.setlistCount, equals('setlist_count'));
        expect(AnalyticsUserProperties.accountAge, equals('account_age_days'));
      });

      test('AnalyticsParams has all required parameter names', () {
        expect(AnalyticsParams.bandId, equals('band_id'));
        expect(AnalyticsParams.bandName, equals('band_name'));
        expect(AnalyticsParams.songId, equals('song_id'));
        expect(AnalyticsParams.songTitle, equals('song_title'));
        expect(AnalyticsParams.setlistId, equals('setlist_id'));
        expect(AnalyticsParams.bpm, equals('bpm'));
        expect(AnalyticsParams.timeSignature, equals('time_signature'));
      });
    });
  });
}
