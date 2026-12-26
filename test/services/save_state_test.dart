import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/repositories/doc_patch.dart' show savePatch;
import 'package:flowgroove/repositories/firestore_timeout.dart';
import 'package:flowgroove/repositories/waiting_edits.dart';
import 'package:flowgroove/services/connectivity_service.dart';
import 'package:flowgroove/services/save_state.dart';
import 'package:flowgroove/utils/snackbar.dart';
import 'package:flowgroove/widgets/offline_indicator.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/two_phones.dart';

final _denied = ApiError.permission(message: 'You may not change this.');

void main() {
  late ProviderContainer container;
  late Saves saves;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// A page of the app, freshly started by [uid].
  Future<void> start(
    WidgetTester tester, {
    String uid = 'u1',
    FakePhone? phone,
  }) async {
    await tester.pumpWidget(const SizedBox.shrink());
    SharedPreferences.resetStatic();
    container = ProviderContainer(
      overrides: [
        offlineProvider.overrideWithValue(false),
        if (phone != null) firebaseFirestoreProvider.overrideWithValue(phone),
        currentUserProvider.overrideWithValue(
          AsyncValue<User?>.data(signedIn(uid).currentUser),
        ),
      ],
    );
    addTearDown(container.dispose);
    saves = container.read(savesProvider.notifier);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          home: const Scaffold(body: OfflineIndicator.banner()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<SaveResult> save(
    Future<void> Function() write, {
    String id = 'form-1',
    String text = 'All my words',
  }) => saves.save(
    account: 'u1',
    id: id,
    what: 'Song "Blue"',
    text: text,
    write: write,
  );

  List<String> kept() => [
    for (final item in container.read(savesProvider).unsaved) item.text,
  ];

  testWidgets('an answer says synced', (tester) async {
    await start(tester);
    final result = await save(() async {});
    expect(result.state, SaveState.synced);
    expect(result.message, 'Song "Blue" is synced');
    expect(kept(), isEmpty);
  });

  testWidgets('a hanging save says saved on this phone, then synced', (
    tester,
  ) async {
    await start(tester);
    final server = Completer<void>();
    final result = save(() => server.future);
    await tester.pump(const Duration(seconds: 10));
    expect((await result).state, SaveState.onThisPhone);
    expect((await result).message, contains('saved on this phone'));
    await tester.pump();
    expect(find.textContaining('Saved on this phone'), findsOneWidget);

    server.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved on this phone'), findsNothing);
    expect(find.text('Song "Blue" is synced'), findsOneWidget);
  });

  testWidgets('a refusal says not saved and survives a restart', (
    tester,
  ) async {
    await start(tester);
    final result = await save(() async => throw _denied);
    expect(result.state, SaveState.notSaved);
    expect(
      result.message,
      'Song "Blue" is not saved. You may not change this.',
    );

    await start(tester);
    expect(kept(), ['All my words']);
    expect(find.text('Not saved: Song "Blue"'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('a refusal long after the repository gave up is noticed', (
    tester,
  ) async {
    await start(tester);
    final server = [Completer<void>(), Completer<void>()];
    final result = save(
      () => allWrites([
        for (final answer in server)
          withFirestoreTimeout('test', () => answer.future),
      ]),
    );
    await tester.pump(const Duration(seconds: 10));
    expect((await result).state, SaveState.onThisPhone);
    await tester.pump(const Duration(hours: 1));

    server.first.complete();
    server.last.completeError(_denied);
    await tester.pumpAndSettle();
    expect(kept(), ['All my words']);
    expect(find.textContaining('is not saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an edit refused after a restart is shown to its author only', (
    tester,
  ) async {
    deviceNetwork('wifi');
    const path = 'bands/b1/setlists/l1';
    final server = FakeServer()
      ..checksRevision = true
      ..put(path, {'name': 'Gig', 'description': 'Old', 'rev': 1});
    var phone = FakePhone(server)..online = false;
    unawaited(
      savePatch(
        doc: phone.doc(path),
        account: 'u1',
        changes: (_) => {'description': 'Mine'},
      ),
    );
    await tester.pumpAndSettle();
    phone = phone.restarted();
    WaitingEdit.restart();
    server.docs[path]!.addAll({'description': 'His', 'rev': 2});
    phone.reconnect();

    await start(tester, uid: 'u2', phone: phone);
    expect(kept(), isEmpty);

    // Connected, but the server cannot be reached yet.
    phone.online = false;
    await start(tester, phone: phone);
    expect(kept(), isEmpty);
    phone.online = true;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(kept(), ['description: Mine']);
    expect(find.text('Not saved: Setlist "Gig"'), findsOneWidget);
    expect(server.docs[path]!['description'], 'His');

    await start(tester, phone: phone);
    expect(kept(), ['description: Mine']);
  });

  testWidgets('Try again sends it and clears it', (tester) async {
    await start(tester);
    var refuse = true;
    await save(() async => refuse ? throw _denied : null);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(kept(), ['All my words']);

    refuse = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not saved'), findsNothing);
    await start(tester);
    expect(kept(), isEmpty);
  });

  testWidgets('Delete can be undone', (tester) async {
    await start(tester);
    await save(() async => throw _denied);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(kept(), isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(kept(), ['All my words']);
  });

  testWidgets('another form is kept apart, the same form is replaced', (
    tester,
  ) async {
    await start(tester);
    await save(() async => throw _denied, text: 'first try');
    await save(() async => throw _denied, text: 'second try');
    await save(() async => throw _denied, id: 'form-2', text: 'other');
    await tester.pump();
    expect(kept(), ['second try', 'other']);
    await save(() async {});
    await tester.pump();
    expect(kept(), ['other']);
  });

  testWidgets('an older answer does not undo a newer save', (tester) async {
    await start(tester);
    final old = Completer<void>();
    final first = save(() => old.future);
    await tester.pump(const Duration(seconds: 10));
    await first;
    await save(() async {}, text: 'newer');
    old.completeError(_denied);
    await tester.pumpAndSettle();
    expect(kept(), isEmpty);
  });

  testWidgets('another account on this phone does not see the text', (
    tester,
  ) async {
    await start(tester);
    await save(() async => throw _denied);
    await start(tester, uid: 'u2');
    expect(kept(), isEmpty);
    expect(find.textContaining('Not saved'), findsNothing);
    await start(tester);
    expect(kept(), ['All my words']);
  });

  testWidgets('the message fits a narrow phone with large text', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await start(tester);
    final server = Completer<void>();
    final result = save(() => server.future);
    await tester.pump(const Duration(seconds: 10));
    await result;
    await tester.pump();
    expect(tester.takeException(), isNull);
    server.completeError(_denied);
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
