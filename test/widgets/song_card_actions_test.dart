import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/widgets/unified_item/song_card_actions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../helpers/mocks.mocks.dart' show MockUser;
import '../helpers/routed_test_harness.dart';
import '../providers/data_providers_test.mocks.dart' as repositories;

Song _song(String id, {String? originalSongId, String? spotifyUrl}) => Song(
  id: id,
  title: 'Song $id',
  artist: '',
  originalSongId: originalSongId,
  spotifyUrl: spotifyUrl,
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

Band _band(String id) => Band(
  id: id,
  name: 'Band $id',
  createdBy: 'u1',
  createdAt: DateTime(2024),
  members: [BandMember(uid: 'u1', role: BandMember.roleAdmin)],
);

class _Host extends ConsumerStatefulWidget {
  const _Host({required this.run, this.bandId});

  final String? bandId;
  final void Function(_HostState) run;

  @override
  ConsumerState<_Host> createState() => _HostState();
}

class _HostState extends ConsumerState<_Host> with SongCardActions {
  @override
  String? get songActionsBandId => widget.bandId;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TextButton(
      onPressed: () => widget.run(this),
      child: const Text('go'),
    ),
  );
}

void main() {
  late repositories.MockSongRepository repo;

  setUp(() {
    repo = repositories.MockSongRepository();
    when(
      repo.addSongToBand(
        song: anyNamed('song'),
        bandId: anyNamed('bandId'),
        contributorId: anyNamed('contributorId'),
        contributorName: anyNamed('contributorName'),
      ),
    ).thenAnswer((_) async {});
  });

  Future<void> go(
    WidgetTester tester,
    void Function(_HostState) run, {
    String? bandId,
    List<Song> inBand = const [],
  }) async {
    final user = MockUser();
    when(user.uid).thenReturn('u1');
    when(user.displayName).thenReturn('T');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUserProvider.overrideWith(
            () => TestAppUserNotifier(
              AppUser(uid: 'u1', displayName: 'T', createdAt: DateTime(2024)),
            ),
          ),
          currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user)),
          songRepositoryProvider.overrideWithValue(repo),
          bandSongsProvider.overrideWith((ref, id) => Stream.value(inBand)),
        ],
        child: MaterialApp(
          home: _Host(bandId: bandId, run: run),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  void verifyAdds(int count) {
    Future<void> add() => repo.addSongToBand(
      song: anyNamed('song'),
      bandId: anyNamed('bandId'),
      contributorId: anyNamed('contributorId'),
      contributorName: anyNamed('contributorName'),
    );
    count == 0 ? verifyNever(add()) : verify(add()).called(count);
  }

  testWidgets('the band the song is in cannot be picked', (tester) async {
    await go(
      tester,
      (s) => s.pickBandAndAdd(_song('a'), [_band('1')]),
      bandId: '1',
    );
    await tester.tap(find.text('Band 1'));
    await tester.pumpAndSettle();
    verifyAdds(0);
  });

  testWidgets('adding a song twice asks first', (tester) async {
    Future<void> add() async {
      await go(
        tester,
        (s) => s.pickBandAndAdd(_song('a'), [_band('1')]),
        inBand: [_song('copy', originalSongId: 'a')],
      );
      await tester.tap(find.text('Band 1'));
      await tester.pumpAndSettle();
      expect(find.text('Already in the band'), findsOneWidget);
    }

    await add();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    verifyAdds(0);

    await add();
    await tester.tap(find.text('Add again'));
    await tester.pumpAndSettle();
    verifyAdds(1);
  });

  testWidgets('a batch can skip the songs already in the band', (tester) async {
    await go(
      tester,
      (s) => s.pickBandAndAddAll([_song('a'), _song('b')], [_band('1')]),
      inBand: [_song('copy', originalSongId: 'a')],
    );
    await tester.tap(find.text('Band 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    verifyAdds(1);
    expect(find.text('Added 1 of 2 songs to the band'), findsOneWidget);
  });

  Future<List<String>> spotify(
    WidgetTester tester,
    String url, {
    required bool opens,
  }) async {
    final calls = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      // Android 11 and later: canLaunch is false for an undeclared query.
      return call.method == 'launch' && opens;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await go(tester, (s) => s.openSpotify(_song('a', spotifyUrl: url)));
    return calls;
  }

  testWidgets('Play on Spotify opens without asking canLaunch', (tester) async {
    final calls = await spotify(
      tester,
      'https://open.spotify.com/track/1',
      opens: true,
    );
    expect(calls, ['launch']);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('Play on Spotify says when nothing opens', (tester) async {
    await spotify(tester, 'https://open.spotify.com/track/1', opens: false);
    expect(find.text("Couldn't open Spotify"), findsOneWidget);
  });

  testWidgets('a broken Spotify link says so too', (tester) async {
    await spotify(tester, 'http://[broken', opens: true);
    expect(find.text("Couldn't open Spotify"), findsOneWidget);
  });
}
