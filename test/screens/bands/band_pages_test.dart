// The band pages: one member list, changes that reach the chosen person, and
// failures that are said out loud.

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/router/app_router.dart';
import 'package:flowgroove/screens/bands/band_about_screen.dart';
import 'package:flowgroove/screens/bands/band_members_screen.dart';
import 'package:flowgroove/screens/bands/band_songs_screen.dart';
import 'package:flowgroove/screens/bands/create_band_screen.dart';
import 'package:flowgroove/screens/bands/my_bands_screen.dart';
import 'package:flowgroove/screens/bands/the_band_screen.dart';
import 'package:flowgroove/services/band_function_service.dart';
import 'package:flowgroove/widgets/custom_text_field.dart';
import 'package:flowgroove/widgets/menu_items_scope.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flowgroove/widgets/role_picker_widget.dart';
import 'package:flowgroove/widgets/unified_item/unified_item_list.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/mocks.dart';
import '../../helpers/mocks.mocks.dart';
import '../../helpers/routed_test_harness.dart';
import '../../helpers/test_helpers.dart';

class _Functions extends Fake implements BandFunctionService {
  final calls = <String>[];

  @override
  Future<void> setMemberRole({
    required String bandId,
    required String targetUid,
    required String role,
  }) async => calls.add('$targetUid $role');
}

void main() {
  const at = '/main/bands/b1';
  BandMember person(String uid, [String role = BandMember.roleViewer]) =>
      BandMember(uid: uid, displayName: uid, role: role);
  final band = Band(
    id: 'b1',
    name: 'The Band',
    createdBy: 'me',
    createdAt: DateTime(2026),
    members: [person('me', BandMember.roleAdmin), person('bob'), person('eve')],
    tags: const ['shoegaze'],
    inviteCode: 'ABC123',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MenuScopeRegistry.reset();
  });

  MockUser user() {
    final user = MockUser();
    when(user.uid).thenReturn('me');
    return user;
  }

  MockFirestoreService firestore() => MockFirestoreService();

  List<dynamic> overrides({
    Stream<List<Band>>? bands,
    MockFirestoreService? service,
    _Functions? functions,
  }) => [
    currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user())),
    appUserProvider.overrideWith(
      () => TestAppUserNotifier(MockDataHelper.createMockAppUser(uid: 'me')),
    ),
    bandsProvider.overrideWith((ref) => bands ?? Stream.value([band])),
    bandSongsProvider.overrideWith(
      (ref, id) => Stream.value([
        MockDataHelper.createMockSong(id: 's1', title: 'Tune', bandId: 'b1'),
      ]),
    ),
    bandSetlistsProvider.overrideWith((ref, id) => Stream.value(const [])),
    if (service != null) firestoreProvider.overrideWithValue(service),
    if (functions != null)
      bandFunctionServiceProvider.overrideWithValue(functions),
  ];

  void tall(WidgetTester tester) {
    tester.view
      ..physicalSize = const Size(1000, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> routed(
    WidgetTester tester,
    Widget Function(Band) builder,
    List<dynamic> scope,
  ) async {
    tall(tester);
    await pumpRoutedTestApp(
      tester,
      initialLocation: at,
      routes: [
        GoRoute(
          path: '/main/bands/:id',
          builder: (_, _) =>
              BandRouteResolver(bandId: 'b1', extra: band, builder: builder),
        ),
      ],
      overrides: scope,
    );
    await tester.pumpAndSettle();
  }

  Future<void> about(WidgetTester tester, List<dynamic> scope) =>
      routed(tester, (b) => BandAboutScreen(band: b), scope);

  List<String> menu() => [
    for (final i in MenuScopeRegistry.forLocation(at)!.items) i.label,
  ];

  Future<void> tapMenu(WidgetTester tester, String label) async {
    MenuScopeRegistry.forLocation(at)!.items
        .firstWhere((i) => i.label == label)
        .onTap!();
    await tester.pumpAndSettle();
  }

  testWidgets('a role change reaches the chosen person after the list moved', (
    tester,
  ) async {
    final bands = StreamController<List<Band>>();
    addTearDown(bands.close);
    bands.add([band]);
    final functions = _Functions();
    await about(tester, overrides(bands: bands.stream, functions: functions));
    await tester.tap(find.text('eve'));
    await tester.pumpAndSettle();

    bands.add([
      band.copyWith(members: [band.members[0], band.members[2]]),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editor role'));
    await tester.pumpAndSettle();

    expect(functions.calls, ['eve editor']);
  });

  testWidgets('Save shows only while editing, own tags can be taken off', (
    tester,
  ) async {
    await about(tester, overrides());
    expect(menu(), isNot(contains('Save')));
    await tapMenu(tester, 'Edit');
    expect(menu(), contains('Save'));
    expect(find.widgetWithText(FilterChip, 'shoegaze'), findsOneWidget);
  });

  testWidgets('one member is one member', (tester) async {
    final alone = band.copyWith(members: [band.members.first]);
    await about(tester, overrides(bands: Stream.value([alone])));
    expect(find.text('1 member'), findsOneWidget);
  });

  testWidgets('Save without an answer says it is on this phone', (
    tester,
  ) async {
    final service = firestore();
    when(
      service.saveBandEdit(
        any,
        original: anyNamed('original'),
        uid: anyNamed('uid'),
      ),
    ).thenAnswer((_) => Completer<void>().future);
    await about(tester, overrides(service: service));
    await tapMenu(tester, 'Edit');
    await tester.enterText(find.byType(TextField).first, 'Loud');
    await tapMenu(tester, 'Save');
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('is saved on this phone'), findsOneWidget);
    expect(menu(), isNot(contains('Save')));
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('Share says where its sheet starts', (tester) async {
    Map<Object?, Object?>? sent;
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      sent = call.arguments as Map<Object?, Object?>;
      return 'ok';
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await about(tester, overrides());
    await tapMenu(tester, 'Share Band');

    expect(sent!['originWidth'], greaterThan(0));
    expect(sent!['originHeight'], greaterThan(0));
  });

  testWidgets('the members page shows the roles the database goes by', (
    tester,
  ) async {
    // members[].role says admin; the uid arrays say editor.
    final drifted = band.copyWith(
      members: [person('bob', BandMember.roleAdmin)],
      adminUids: const [],
      editorUids: const ['bob'],
    );
    await pumpAppWidget(tester, BandMembersScreen(band: drifted));
    expect(find.text('Editor'), findsOneWidget);
    expect(find.text('Admin'), findsNothing);
  });

  testWidgets('a song that cannot be removed stays, with a reason', (
    tester,
  ) async {
    final service = firestore();
    when(service.deleteBandSong(any, any)).thenAnswer(
      (_) async => throw ApiError.permission(message: 'You may not.'),
    );
    tall(tester);
    await pumpAppWidget(
      tester,
      BandSongsScreen(band: band),
      overrides: [
        ...overrides(service: service),
        canEditBandProvider('b1').overrideWithValue(true),
        isBandAdminProvider('b1').overrideWithValue(true),
      ],
    );
    await tester.pumpAndSettle();
    final list = tester.widget<UnifiedItemList<dynamic>>(
      find.byWidgetPredicate((w) => w is UnifiedItemList),
    );
    unawaited(Future.sync(() => list.onDelete!(0)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Could not remove the song.'), findsOneWidget);
    expect(find.text('Tune'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a save that fails after leaving is still shown', (tester) async {
    final service = firestore();
    final write = Completer<void>();
    when(
      service.saveBandEdit(
        any,
        original: anyNamed('original'),
        uid: anyNamed('uid'),
      ),
    ).thenAnswer((_) => write.future);
    tall(tester);
    await pumpAppWidget(
      tester,
      const Scaffold(body: Text('list')),
      overrides: [
        ...overrides(service: service),
        isDemoUserProvider.overrideWithValue(false),
        canEditProvider.overrideWithValue(true),
      ],
    );
    final navigator = Navigator.of(tester.element(find.text('list')));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => CreateBandScreen(band: band)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'New name');
    await tester.pump();
    tester.widget<PrimaryActionBar>(find.byType(PrimaryActionBar)).onPressed!();
    await tester.pump();
    navigator.pop();
    await tester.pumpAndSettle();
    write.completeError(ApiError.permission(message: 'You may not.'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('The band is not saved.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('bands that cannot load show why, with Retry', (tester) async {
    await pumpAppWidget(
      tester,
      const MyBandsScreen(),
      overrides: overrides(
        bands: Stream.error(ApiError.network(message: 'No connection.')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Could not load your bands.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('the manual order of bands is still there next time', (
    tester,
  ) async {
    final two = [
      band.copyWith(id: 'b1', name: 'First'),
      band.copyWith(id: 'b2', name: 'Second'),
    ];
    Future<void> open() async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/bands',
        overrides: overrides(bands: Stream.value(two)),
      );
      await tester.pumpAndSettle();
    }

    double y(String name) => tester.getTopLeft(find.text(name)).dy;

    tall(tester);
    await open();
    tester
        .widget<UnifiedItemList<dynamic>>(
          find.byWidgetPredicate((w) => w is UnifiedItemList),
        )
        .onReorder!(0, 1);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await open();

    expect(y('Second'), lessThan(y('First')));
  });

  testWidgets('a slow rename closes the dialog at once and says where it is', (
    tester,
  ) async {
    final service = firestore();
    when(
      service.saveBandEdit(
        any,
        original: anyNamed('original'),
        uid: anyNamed('uid'),
      ),
    ).thenAnswer((_) => Completer<void>().future);
    await routed(
      tester,
      (b) => TheBandScreen(band: b),
      overrides(service: service),
    );
    await tapMenu(tester, 'Edit Band Name');
    await tester.enterText(find.byType(TextField), 'Renamed');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('is saved on this phone'), findsOneWidget);
    expect(find.byType(TheBandScreen), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  group('role picker', () {
    late List<String>? result;

    Future<void> open(WidgetTester tester) async {
      tall(tester);
      result = null;
      await pumpAppWidget(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showRolePicker(
              context: context,
              currentRoles: const [],
            ),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
    }

    Future<void> done(WidgetTester tester) async {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    testWidgets('Done on a search adds no role', (tester) async {
      await open(tester);
      await type(tester, 'gui');
      await done(tester);
      await save(tester);
      expect(result, isEmpty);
    });

    testWidgets('a typed built-in name is that role', (tester) async {
      await open(tester);
      await type(tester, 'Drummer');
      await done(tester);
      await save(tester);
      expect(result, ['drummer']);
    });

    testWidgets('a new role is added with Add, and Save drops none', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'Theremin');
      await save(tester);
      expect(find.byType(RolePickerDialog), findsOneWidget);
      expect(
        tester.widget<CustomTextField>(find.byType(CustomTextField)).errorText,
        'Tap Add to keep this role, or clear it.',
      );

      await tester.tap(find.text('Add "Theremin"'));
      await tester.pump();
      await save(tester);
      expect(result, ['Theremin']);
    });
  });
}
