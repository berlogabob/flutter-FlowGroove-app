import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/screens/update_required_screen.dart';
import 'package:flowgroove/services/connectivity_service.dart';
import 'package:flowgroove/services/min_version.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/utils/app_version.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/fake_firestore.dart';
import '../helpers/two_phones.dart' show signedIn;

class _Offline extends Notifier<bool> {
  @override
  bool build() => false;

  // ignore: use_setters_to_change_properties
  void set(bool value) => state = value;
}

final _offline = NotifierProvider<_Offline, bool>(_Offline.new);

void main() {
  late FakeFirestore db;
  late ProviderContainer container;

  setUp(() => db = FakeFirestore());

  void minimum(Object? value) =>
      db.docs[minVersionDocument] = <String, dynamic>{'minBuild': value};

  /// The app of build [build], opened by [uid].
  Future<void> open(
    WidgetTester tester, {
    int? build = 100,
    String? uid = 'u1',
    FirebaseFirestore? firestore,
  }) async {
    container = ProviderContainer(
      overrides: [
        runningBuildProvider.overrideWith((ref) async => build),
        firebaseFirestoreProvider.overrideWithValue(firestore ?? db),
        offlineProvider.overrideWith((ref) => ref.watch(_offline)),
        currentUserProvider.overrideWithValue(
          AsyncValue<User?>.data(
            uid == null ? null : signedIn(uid).currentUser,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: Consumer(
            builder: (context, ref, _) => ref.watch(updateRequiredProvider)
                ? const UpdateRequiredScreen()
                : const Text('the app'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectBlocked() {
    expect(find.text('Please update FlowGroove'), findsOneWidget);
    expect(find.text('the app'), findsNothing);
  }

  void expectOpen() => expect(find.text('the app'), findsOneWidget);

  testWidgets('a build below the minimum is blocked', (tester) async {
    minimum(101);
    await open(tester);
    expectBlocked();
  });

  testWidgets('the minimum itself and newer builds work', (tester) async {
    minimum(100);
    await open(tester);
    expectOpen();
  });

  testWidgets('no minimum set blocks nobody', (tester) async {
    await open(tester);
    expectOpen();
  });

  for (final value in <Object?>[null, '101', true, double.nan]) {
    testWidgets('a minimum that is not a number ($value) blocks nobody', (
      tester,
    ) async {
      minimum(value);
      await open(tester);
      expectOpen();
    });
  }

  testWidgets('a minimum that cannot be read blocks nobody', (tester) async {
    db.offline = true;
    await open(tester);
    expectOpen();
  });

  testWidgets('an answer that never comes blocks nobody', (tester) async {
    minimum(101);
    await open(tester, firestore: _Silent());
    await tester.pump(const Duration(minutes: 1));
    expectOpen();
  });

  testWidgets('an unknown own build blocks nobody', (tester) async {
    minimum(101);
    await open(tester, build: null);
    expectOpen();
  });

  testWidgets('nobody is blocked before signing in', (tester) async {
    minimum(101);
    await open(tester, uid: null);
    expectOpen();
  });

  testWidgets('without network the app opens again', (tester) async {
    minimum(101);
    await open(tester);
    expectBlocked();
    container.read(_offline.notifier).set(true);
    await tester.pumpAndSettle();
    expectOpen();
  });

  testWidgets('coming back to an open app does not close it', (tester) async {
    await open(tester);
    expectOpen();
    minimum(101);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expectOpen();
  });

  testWidgets('the page can check again and let the user in', (tester) async {
    minimum(101);
    await open(tester);
    expect(find.text('Get the new version'), findsOneWidget);
    minimum(100);
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expectOpen();
  });

  testWidgets('the gate keeps the app as it was under the page', (
    tester,
  ) async {
    await open(tester);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const UpdateGate(child: Material(child: TextField())),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'typed');
    minimum(101);
    container.invalidate(minVersionProvider);
    await tester.pumpAndSettle();
    expect(find.text('Please update FlowGroove'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    minimum(100);
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('typed'), findsOneWidget);
  });

  for (final size in const [Size(320, 480), Size(740, 320)]) {
    testWidgets('the page fits ${size.width}x${size.height}', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      minimum(101);
      await open(tester);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Check again'));
    });
  }

  for (final (number, expected) in [('2389', 2389), ('1', null), ('', null)]) {
    test('build number "$number" is read as $expected', () async {
      PackageInfo.setMockInitialValues(
        appName: 'FlowGroove',
        packageName: 'app',
        version: '1.2.3',
        buildNumber: number,
        buildSignature: '',
      );
      expect(await loadAppBuildNumber(), expected);
      expect(
        await loadAppVersionString(),
        expected == null ? '1.2.3' : '1.2.3+$number',
      );
    });
  }
}

/// A server that does not answer.
class _Silent extends FakeFirestore {
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _SilentCollection();
}

// ignore: subtype_of_sealed_class
class _SilentCollection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _SilentDoc();
}

// ignore: subtype_of_sealed_class
class _SilentDoc extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) =>
      Completer<DocumentSnapshot<Map<String, dynamic>>>().future;
}
