import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flowgroove/models/song_suggestion.dart';
import 'package:flowgroove/providers/song_form_provider.dart';
import 'package:flowgroove/screens/songs/components/song_form.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/add_song_app.dart';
import '../../helpers/fake_song_repository.dart';
import '../../helpers/field_finders.dart';

const _functions = BasicMessageChannel<Object?>(
  'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
  StandardMessageCodec(),
);

SongSuggestion _song(String name) => SongSuggestion(
  id: name,
  title: 'Song $name',
  artist: 'Artist $name',
  source: SuggestionSource.canonical,
  type: SuggestionType.exact,
  canonicalSongId: name,
  album: 'Old album $name',
);

void main() {
  /// The lookups still waiting for an answer, by song title.
  final lookups = <String, Completer<void>>{};
  late ProviderContainer container;

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  Future<void> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    lookups.clear();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(_functions, (
      message,
    ) async {
      final call = (message! as List).single as Map;
      final title = (call['parameters']! as Map)['title']! as String;
      await (lookups[title] = Completer<void>()).future;
      return <Object?>[
        <Object?, Object?>{
          'found': true,
          'album': 'Album of $title',
          'bpm': 100,
          'sections': [
            {'name': 'Verse', 'chart': 'Words of $title'},
          ],
        },
      ];
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(_functions, null),
    );
    container = await openAddSong(tester, FakeSongRepository());
  }

  Future<void> pick(WidgetTester tester, String name) async {
    tester.widget<SongForm>(find.byType(SongForm)).onSuggestionSelected!(
      _song(name),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use This Song'));
    await tester.pumpAndSettle();
  }

  Future<void> answer(WidgetTester tester, String title) async {
    lookups[title]!.complete();
    await tester.pumpAndSettle();
  }

  SongFormState form() => container.read(songFormStateProvider);

  testWidgets('a late answer for the first pick does not touch the second', (
    tester,
  ) async {
    await open(tester);
    await pick(tester, 'A');
    await pick(tester, 'B');
    await answer(tester, 'Song A');
    expect(form().selectedSuggestion!.album, 'Old album B');
    expect(form().formData.originalBpm, '');
    expect(form().formData.sections, isEmpty);

    await answer(tester, 'Song B');
    expect(form().selectedSuggestion!.album, 'Album of Song B');
    expect(form().formData.originalBpm, '100');
    expect(form().formData.sections.single.chordChart, 'Words of Song B');
  });

  testWidgets('a late answer does not fill a song typed since', (tester) async {
    await open(tester);
    await pick(tester, 'A');
    await tester.enterText(
      fieldLabelled(TextFormField, 'Title *'),
      'Something else',
    );
    await answer(tester, 'Song A');
    expect(form().formData.originalBpm, '');
    expect(form().formData.sections, isEmpty);
  });
}
