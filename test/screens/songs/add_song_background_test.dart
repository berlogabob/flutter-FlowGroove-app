import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/add_song_app.dart';
import '../../helpers/fake_song_repository.dart';
import '../../helpers/field_finders.dart';

void main() {
  late FakeSongRepository repo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = FakeSongRepository();
  });

  Future<void> type(WidgetTester tester, String label, String text) async {
    await tester.enterText(fieldLabelled(TextFormField, label), text);
    await tester.pump();
  }

  /// The states Android goes through on the way out.
  Future<void> toBackground(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.idle();
  }

  Future<void> toFront(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
  }

  void leave(WidgetTester tester) =>
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();

  testWidgets('a new song is saved when the app goes to the background', (
    tester,
  ) async {
    await openAddSong(tester, repo);
    await type(tester, 'Title *', 'New song');
    repo.gate = Completer();
    await toBackground(tester);

    // The write has started, once, without waiting for the return.
    expect(repo.writes.single.title, 'New song');
    repo.gate!.complete();
    await toFront(tester);
    expect(repo.writes, hasLength(1));
  });

  testWidgets('text typed during a slow save is stored on leaving', (
    tester,
  ) async {
    await openAddSong(tester, repo);
    await type(tester, 'Title *', 'New song');
    repo.gate = Completer();
    await toBackground(tester);
    await toFront(tester);
    await type(tester, 'Artist', 'Typed later');
    leave(tester);
    await tester.pumpAndSettle();
    repo.gate!.complete();
    await tester.pumpAndSettle();

    expect(repo.writes.last.artist, 'Typed later');
    expect(repo.writes.map((s) => s.id).toSet(), hasLength(1));
  });

  testWidgets('without a title nothing is created and the text is kept', (
    tester,
  ) async {
    await openAddSong(tester, repo);
    await type(tester, 'Artist', 'Only an artist');
    await toBackground(tester);
    expect(repo.writes, isEmpty);

    // Android closed the app; the user starts it again.
    await toFront(tester);
    await openAddSong(tester, repo);
    expect(find.text('Only an artist'), findsOneWidget);

    // It is a normal form again: a title makes it a song, and only once.
    await type(tester, 'Title *', 'Now a song');
    await toBackground(tester);
    await toFront(tester);
    expect(repo.writes.single.artist, 'Only an artist');
    await openAddSong(tester, repo);
    expect(find.text('Only an artist'), findsNothing);
  });

  testWidgets('kept text is only for the person who typed it', (tester) async {
    await openAddSong(tester, repo);
    await type(tester, 'Artist', 'Only an artist');
    await toBackground(tester);
    await toFront(tester);
    await openAddSong(tester, repo, uid: 'u2');
    expect(find.text('Only an artist'), findsNothing);
  });

  testWidgets('text without a title is dropped when the user leaves', (
    tester,
  ) async {
    await openAddSong(tester, repo);
    await type(tester, 'Artist', 'Only an artist');
    await toBackground(tester);
    await toFront(tester);
    leave(tester);
    await tester.pumpAndSettle();
    await openForm(tester);
    expect(find.text('Only an artist'), findsNothing);
  });
}
