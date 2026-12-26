import 'dart:math' as math;
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/screens/practice_regions/song_map/song_map_timeline.dart';
import 'package:flowgroove/screens/practice_regions_screen.dart';
import 'package:flowgroove/services/connectivity_service.dart';
import 'package:flowgroove/services/save_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_lab_firestore.dart';
import '../../helpers/two_phones.dart' show signedIn;
import '../practice_regions_screen_test.dart' show PracticeRegionsScreenFixture;

/// 48 s: hits at 120 BPM, a low sound for 16 s, a high one, a low one.
Int16List _song() {
  const rate = 22050;
  final pcm = Int16List(rate * 48);
  for (var i = 0; i < pcm.length; i++) {
    final frequency = (i ~/ (rate * 16)).isEven ? 110 : 1760;
    pcm[i] = (4000 * math.sin(2 * math.pi * frequency * i / rate)).round();
  }
  var beat = 0;
  for (var t = rate * 3 ~/ 10; t + 220 < pcm.length; t += rate ~/ 2) {
    final value = beat++ % 4 == 0 ? 30000 : 12000;
    for (var b = 0; b < 220; b++) {
      pcm[t + b] = b.isEven ? value : -value;
    }
  }
  return pcm;
}

void main() {
  final fixture = PracticeRegionsScreenFixture(
    duration: const Duration(seconds: 48),
  );
  late FakeLabFirestore db;
  late SongLabEntry entry;

  Future<void> open(WidgetTester tester) async {
    entry = PracticeRegionsScreenFixture.entry().copyWith(
      title: 'Take',
      peaks: List.filled(200, 9),
      peaksRms: true,
    );
    db = FakeLabFirestore(entry);
    await fixture.pump(
      tester,
      entry,
      pushRoute: true,
      repository: FirestoreLabRepository(firestore: db, auth: signedIn()),
      overrides: [
        offlineProvider.overrideWithValue(false),
        currentUserProvider.overrideWithValue(
          AsyncValue<User?>.data(signedIn().currentUser),
        ),
      ],
    );
  }

  Saves saves(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(Navigator)))
          .read(savesProvider.notifier);
  SavesState state(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(Navigator)))
          .read(savesProvider);

  Future<void> typeTitle(WidgetTester tester, String title) async {
    await tester.tap(find.byKey(const ValueKey('recording-title')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), title);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  List<(String, int, int)> shape(List<AudioRegion> regions) => [
    for (final r in regions) (r.name, r.startMs, r.endMs),
  ];

  Future<void> findMap(WidgetTester tester) async {
    final previous = PracticeRegionsScreen.decodePcm;
    final pcm = _song();
    PracticeRegionsScreen.decodePcm = (
      _, {
      required sampleRate,
      required durationMs,
    }) async => pcm;
    addTearDown(() => PracticeRegionsScreen.decodePcm = previous);
    await open(tester);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Analyze song'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Analyze'));
    for (var i = 0; i < 40; i++) {
      await fixture.settleAudio(tester);
      if (find.text('Done').evaluate().isNotEmpty) break;
    }
    expect(find.text('Done'), findsOneWidget);
  }

  testWidgets('a refused edit is marked not saved until Try again saves it', (
    tester,
  ) async {
    await open(tester);
    db.writesRefused = true;
    await typeTitle(tester, 'Best take');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Best take'), findsOneWidget);
    expect(find.text('Not saved: Recording "Best take"'), findsOneWidget);

    db.writesRefused = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(db.stored.title, 'Best take');
    expect(find.textContaining('Not saved'), findsNothing);
  });

  testWidgets('an edit refused after the page closed can be tried again', (
    tester,
  ) async {
    await open(tester);
    db.writesRefused = true;
    await typeTitle(tester, 'Best take');
    await leave(tester);
    expect(find.byType(PracticeRegionsScreen), findsNothing);
    final kept = state(tester).unsaved.single;
    expect(kept.text, startsWith('Best take\n'));

    db.writesRefused = false;
    await saves(tester).retry(kept);
    await tester.pumpAndSettle();
    expect(db.stored.title, 'Best take');
    expect(state(tester).unsaved, isEmpty);
  });

  testWidgets('offline, a found map is used and the page can be left', (
    tester,
  ) async {
    await findMap(tester);
    final before = shape(entry.regions);
    db.offline = true;
    await leave(tester);
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.byType(PracticeRegionsScreen), findsNothing);
    expect(shape(db.stored.regions), before);

    db.reconnect();
    await tester.pumpAndSettle();
    expect(shape(db.stored.regions), isNot(before));
    expect(db.stored.grid, isNotNull);
  });

  testWidgets('a refused map stays in use, marked not saved', (tester) async {
    await findMap(tester);
    final before = shape(entry.regions);
    db.writesRefused = true;
    await tester.tap(find.text('Done'));
    await fixture.settleAudio(tester);
    expect(find.text('Done'), findsNothing);
    final used = shape(
      tester.widget<SongMapTimeline>(find.byType(SongMapTimeline)).view.regions,
    );
    expect(used, isNot(before));
    expect(find.text('Not saved: Recording "Take"'), findsOneWidget);

    db.writesRefused = false;
    await tester.tap(find.text('Try again'));
    await fixture.settleAudio(tester);
    expect(shape(db.stored.regions), used);
  });

  testWidgets('the mark fits a small phone', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(tester);
    db.writesRefused = true;
    await typeTitle(tester, 'Best take');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Try again').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('play')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
