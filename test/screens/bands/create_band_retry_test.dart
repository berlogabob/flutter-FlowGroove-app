// Creating a band without a connection and pressing the button again.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/repositories/firestore_timeout.dart';
import 'package:flowgroove/screens/bands/create_band_screen.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../../helpers/mocks.mocks.dart';

void main() {
  testWidgets('a second try saves the same band, not another one', (
    tester,
  ) async {
    final user = MockUser();
    when(user.uid).thenReturn('u1');
    when(user.displayName).thenReturn('Me');
    when(user.email).thenReturn(null);
    final firestore = MockFirestoreService();
    when(firestore.saveBandBatch(any, uid: anyNamed('uid')))
        .thenAnswer((_) async => throw WriteStillWaiting(Future<void>.value()));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user)),
          firestoreProvider.overrideWithValue(firestore),
          isDemoUserProvider.overrideWithValue(false),
          canEditProvider.overrideWithValue(true),
        ],
        child: const MaterialApp(home: CreateBandScreen()),
      ),
    );
    await tester.pumpAndSettle();
    for (final name in ['First', 'Second']) {
      await tester.enterText(find.byType(TextFormField).first, name);
      await tester.pump();
      tester
          .widget<PrimaryActionBar>(find.byType(PrimaryActionBar))
          .onPressed!();
      await tester.pumpAndSettle();
    }
    final saved = verify(firestore.saveBandBatch(captureAny, uid: 'u1'))
        .captured
        .cast<Band>();
    expect(saved, hasLength(2));
    expect(saved[1].id, saved[0].id);
    expect(saved[1].inviteCode, saved[0].inviteCode);
    expect(saved[1].name, 'Second');
  });
}
