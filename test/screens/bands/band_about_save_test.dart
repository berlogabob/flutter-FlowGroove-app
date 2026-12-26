import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/screens/bands/band_about_screen.dart';
import 'package:flowgroove/services/firestore_service.dart';
import 'package:flowgroove/widgets/menu_items_scope.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../../helpers/mocks.dart';
import '../../helpers/mocks.mocks.dart';
import '../../helpers/routed_test_harness.dart';

class _RecordingFirestore implements FirestoreService {
  final calls = <String>[];

  @override
  Future<void> saveBandEdit(
    Band edited, {
    required Band original,
    String? uid,
  }) async => calls.add(
    'edit:${edited.id}:${original.description}>${edited.description}',
  );

  @override
  Future<void> saveBand(Band band, {String? uid}) async =>
      calls.add('user:${band.id}');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  testWidgets('About Save writes the shared band, not a personal copy', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    MenuScopeRegistry.reset();

    final band = MockDataHelper.createMockBand(
      id: 'band-123',
      name: 'Band 123',
      members: [BandMember(uid: 'test-user-id', role: BandMember.roleAdmin)],
    ).copyWith(adminUids: const ['test-user-id']);
    final firebaseUser = MockUser();
    when(firebaseUser.uid).thenReturn('test-user-id');
    final fs = _RecordingFirestore();

    await pumpRoutedTestApp(
      tester,
      initialLocation: '/main/bands/band-123/about',
      routes: [
        GoRoute(
          path: '/main/bands/:id/about',
          builder: (context, state) => BandAboutScreen(band: band),
        ),
      ],
      overrides: [
        firestoreProvider.overrideWithValue(fs),
        bandsProvider.overrideWith((ref) => Stream<List<Band>>.value([band])),
        currentUserProvider.overrideWithValue(
          AsyncValue<User?>.data(firebaseUser),
        ),
        appUserProvider.overrideWith(
          () => TestAppUserNotifier(MockDataHelper.createMockAppUser()),
        ),
      ],
    );
    await tester.pumpAndSettle();

    final menu = MenuScopeRegistry.forLocation('/main/bands/band-123/about')!;
    menu.items.firstWhere((i) => i.label == 'Edit').onTap!();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'We play loud');
    MenuScopeRegistry.forLocation('/main/bands/band-123/about')!.items
        .firstWhere((i) => i.label == 'Save')
        .onTap!();
    await tester.pumpAndSettle();

    expect(fs.calls, ['edit:band-123:${band.description}>We play loud']);
  });
}
