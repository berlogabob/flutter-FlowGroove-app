import 'package:firebase_core/firebase_core.dart';
// Firebase Core's installed test mocks; no production dependency is needed.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/services/analytics_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.firebase_analytics_platform_interface.FirebaseAnalyticsHostApi.logEvent',
    StandardMessageCodec(),
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final events = <Map<Object?, Object?>>[];

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });
  setUp(() {
    events.clear();
    AnalyticsService.enabled = true;
    messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
      events.add((message! as List).single as Map<Object?, Object?>);
      return <Object?>[null];
    });
  });
  tearDown(() {
    AnalyticsService.enabled = true;
    messenger.setMockDecodedMessageHandler<Object?>(channel, null);
  });

  Map<Object?, Object?> only(String name) {
    expect(events.single['eventName'], name);
    return events.single['parameters']! as Map<Object?, Object?>;
  }

  test('band_created carries an id and a count', () async {
    await AnalyticsService.logBandCreatedFromBand(
      Band(
        id: 'b1',
        name: 'Free text',
        createdBy: 'u1',
        createdAt: DateTime(2026),
      ),
    );
    expect(only('band_created'), {'band_id': 'b1', 'member_count': 0});
  });

  test('song_added carries ids, numbers and flags', () async {
    await AnalyticsService.logSongAddedFromSong(
      Song(
        id: 's1',
        title: 'Free text',
        artist: 'Free text',
        originalBPM: 120,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
    expect(only('song_added'), {
      'song_id': 's1',
      'has_lyrics': 0,
      'has_chords': 0,
      'bpm': 120,
      'time_signature': isA<String>(),
    });
  });

  test('setlist_created carries ids, counts and flags', () async {
    await AnalyticsService.logSetlistCreatedFromSetlist(
      Setlist(
        id: 'l1',
        bandId: 'b1',
        name: 'Free text',
        eventLocation: 'Free text',
        songIds: const ['s1', 's2'],
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
    expect(only('setlist_created'), {
      'setlist_id': 'l1',
      'band_id': 'b1',
      'song_count': 2,
      'has_event_date': 0,
      'has_location': 1,
    });
  });

  test('drum_play_started sends its flag as 1/0', () async {
    await AnalyticsService.logDrumPlayStarted(syncWithClick: true);
    expect(only('drum_play_started'), {'sync_with_click': 1});
  });

  test('drum_sync_toggled sends its flag as 1/0', () async {
    await AnalyticsService.logDrumSyncToggled(enabled: false);
    expect(only('drum_sync_toggled'), {'sync_with_click': 0});
  });

  test('menu_opened names only fixed screens', () async {
    await AnalyticsService.logMenuOpened(screen: 'Metronome');
    await AnalyticsService.logMenuOpened(screen: 'Free text');
    expect(
      [for (final e in events) (e['parameters']! as Map)['screen']],
      ['Metronome', 'other'],
    );
  });

  test('a parameter outside the allowed list is left out', () async {
    await AnalyticsService.logTunerEvent('tuner_preset_saved', {
      'scope': 'user',
      'label': 'Free text',
    });
    expect(only('tuner_preset_saved'), {'scope': 'user'});
  });

  test('consent off stops every kind of event', () async {
    AnalyticsService.enabled = false;
    await AnalyticsService.logLogin(loginMethod: 'email');
    await AnalyticsService.logSongDeleted(songId: 's1');
    await AnalyticsService.logDrumPatternSaved(hitCount: 1);
    await AnalyticsService.logTunerEvent('tuner_opened');
    expect(events, isEmpty);
  });
}
