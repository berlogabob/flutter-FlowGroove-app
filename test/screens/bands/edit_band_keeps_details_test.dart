// Renaming a band from Edit band must not touch what the form does not show.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/screens/bands/create_band_screen.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../../helpers/mocks.mocks.dart';

void main() {
  final band = Band(
    id: 'b1',
    name: 'Old name',
    description: 'We play',
    createdBy: 'u1',
    createdAt: DateTime(2026),
    members: [BandMember(uid: 'u1', role: BandMember.roleAdmin)],
    tags: const ['rock', 'funk'],
    photoURL: 'https://example.com/band.jpg',
    inviteCode: 'ABC123',
  );

  Future<Band> saveWith(
    WidgetTester tester, {
    required int field,
    required String text,
  }) async {
    final user = MockUser();
    when(user.uid).thenReturn('u1');
    final firestore = MockFirestoreService();
    when(firestore.saveBandBatch(any, uid: anyNamed('uid')))
        .thenAnswer((_) async {});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user)),
          firestoreProvider.overrideWithValue(firestore),
          isDemoUserProvider.overrideWithValue(false),
          canEditProvider.overrideWithValue(true),
        ],
        child: MaterialApp(home: CreateBandScreen(band: band)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(field), text);
    await tester.pump();
    tester.widget<PrimaryActionBar>(find.byType(PrimaryActionBar)).onPressed!();
    await tester.pumpAndSettle();
    return verify(firestore.saveBandBatch(captureAny, uid: 'u1'))
            .captured
            .single
        as Band;
  }

  testWidgets('a rename keeps the tags and the picture', (tester) async {
    final saved = await saveWith(tester, field: 0, text: 'New name');
    expect(saved.name, 'New name');
    expect(saved.description, 'We play');
    expect(saved.tags, ['rock', 'funk']);
    expect(saved.photoURL, 'https://example.com/band.jpg');
    expect(saved.inviteCode, 'ABC123');
    expect(saved.memberUids, ['u1']);
  });

  testWidgets('an emptied description is really cleared', (tester) async {
    final saved = await saveWith(tester, field: 1, text: '');
    expect(saved.description, isNull);
    expect(saved.tags, ['rock', 'funk']);
  });
}
