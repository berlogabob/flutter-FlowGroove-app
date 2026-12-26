import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/song_form_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_song_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.firebase_analytics_platform_interface.FirebaseAnalyticsHostApi.logEvent',
    StandardMessageCodec(),
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final events = <Map<Object?, Object?>>[];
  Completer<void>? answer;

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });
  setUp(() {
    events.clear();
    answer = null;
    messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
      events.add((message! as List).single as Map<Object?, Object?>);
      await answer?.future;
      return <Object?>[null];
    });
  });
  tearDown(
    () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
  );

  final existing = Song(
    id: 's1',
    title: 'Title',
    artist: 'Artist',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  Future<bool> edit(void Function(SongFormStateNotifier form) change) {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(songFormStateProvider.notifier)
      ..initFromSong(existing)
      ..initializeBeatModes(); // As the screen does.
    change(notifier);
    return notifier.saveSong(
      songRepo: FakeSongRepository(),
      uid: 'u1',
      isEditing: true,
      existingSong: existing,
    );
  }

  Object? fields() => (events.single['parameters']! as Map)['fields_changed'];

  test('an edit reports the fields that changed', () async {
    await edit(
      (form) => form
        ..updateNotes('new')
        ..updateOurBpm('120'),
    );
    await pumpEventQueue();
    expect(events.single['eventName'], 'song_edited');
    expect(fields(), 'ourBPM,notes');
  });

  test('a save without a change reports no field', () async {
    await edit((_) {});
    await pumpEventQueue();
    expect(fields(), '');
  });

  test('a save does not wait for the analytics', () async {
    answer = Completer();
    expect(
      await edit((form) => form.updateNotes('new'))
          .timeout(const Duration(seconds: 2)),
      isTrue,
    );
    answer!.complete();
  });
}
