// What the three invite screens say: the rule of a code, a link that ended,
// and a check that only failed because of the connection.

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/screens/bands/band_invite_screen.dart';
import 'package:flowgroove/screens/bands/join_band_screen.dart';
import 'package:flowgroove/screens/bands/join_welcome_screen.dart';
import 'package:flowgroove/services/band_function_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Fails with [errorCode] while it is set.
class _Bands extends Fake implements BandFunctionService {
  _Bands(this.errorCode);

  String? errorCode;

  @override
  Future<BandInviteInfo> getBandInviteInfo(String code) async {
    // A real call takes a moment.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (errorCode case final code?) {
      throw FirebaseFunctionsException(message: 'no', code: code);
    }
    return const BandInviteInfo(bandId: 'b', name: 'The Owls', memberCount: 4);
  }
}

Future<void> _pump(WidgetTester tester, Widget screen, _Bands bands) =>
    tester.pumpWidget(
      ProviderScope(
        overrides: [
          bandFunctionServiceProvider.overrideWithValue(bands),
          currentUserProvider.overrideWithValue(const AsyncValue.data(null)),
          isDemoUserProvider.overrideWithValue(false),
        ],
        child: MaterialApp(home: screen),
      ),
    );

void main() {
  group('the welcome screen', () {
    const screen = JoinWelcomeScreen(code: 'ABC123');

    for (final code in ['unavailable', 'deadline-exceeded', 'internal']) {
      testWidgets('offers another try after $code', (tester) async {
        final bands = _Bands(code);
        await _pump(tester, screen, bands);
        await tester.pumpAndSettle();
        expect(find.textContaining('expired'), findsNothing);
        expect(find.textContaining('internet connection'), findsOneWidget);

        bands.errorCode = null;
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(find.text('The Owls'), findsOneWidget);
      });
    }

    testWidgets('says when the link itself has ended', (tester) async {
      await _pump(tester, screen, _Bands('not-found'));
      await tester.pumpAndSettle();
      expect(find.textContaining('invalid or has expired'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
    });

    testWidgets('says how long to wait after too many codes', (tester) async {
      await _pump(tester, screen, _Bands('resource-exhausted'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Wait 15 minutes'), findsOneWidget);
    });
  });

  group('the join screen', () {
    const screen = JoinBandScreen(inviteCode: 'ABC123');

    testWidgets('says it is loading only while it is', (tester) async {
      await _pump(tester, screen, _Bands('not-found'));
      expect(find.text('Loading band info...'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Loading band info...'), findsNothing);
      expect(find.text('Enter invite code'), findsOneWidget);
      expect(find.textContaining('wrong or has expired'), findsOneWidget);
    });

    testWidgets('says how long to wait after too many codes', (tester) async {
      await _pump(tester, screen, _Bands('resource-exhausted'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Wait 15 minutes'), findsOneWidget);
    });
  });

  testWidgets('the invite screen says who can join and for how long', (
    tester,
  ) async {
    final band = Band(
      id: 'b',
      name: 'The Owls',
      createdBy: 'u',
      inviteCode: 'ABC123',
      createdAt: DateTime(2026),
    );
    await _pump(tester, BandInviteScreen(band: band), _Bands(null));
    expect(find.textContaining('Anyone with this code can join'), findsOne);
    expect(find.textContaining('up to 7 days'), findsOne);
  });

  testWidgets('Find Band without a code says what is missing', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: JoinBandScreen())),
    );
    await tester.tap(find.text('Find Band'));
    await tester.pump();
    expect(find.text('Enter 6-char code'), findsOneWidget);
  });
}
