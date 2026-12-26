import 'dart:io';

import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flowgroove/widgets/practice/launchpad_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design_render/fonts.dart';
import '../design_render/png.dart';
import '../helpers/metronome_test_runtime.dart';

final now = DateTime(2024);
final songs = List.generate(
  3,
  (i) => Song(
    id: '$i',
    title: 'Song $i',
    artist: 'Artist',
    createdAt: now,
    updatedAt: now,
  ),
);
final setlist = Setlist(
  id: 'set',
  bandId: '',
  name: 'Set',
  songIds: songs.map((s) => s.id).toList(),
  createdAt: now,
  updatedAt: now,
);

class TestMetronome extends MetronomeNotifier {
  @override
  MetronomeState build() => super.build().copyWith(loadedSong: songs.first);
  void withSetlist() =>
      state = state.copyWith(loadedSetlist: setlist, loadedSetlistSongs: songs);
  void withoutSetlist() =>
      state = state.copyWith(loadedSetlist: null, loadedSetlistSongs: []);
}

class TestHost extends LiveHostController {
  @override
  String? build() => null;
  void goLive() => state = 'session';
}

void main() {
  setUpAll(() async {
    if (Platform.environment['RENDER_243'] == '1') await loadAppFonts();
  });

  testWidgets('live controls navigate and retain bar height', (tester) async {
    final metronome = TestMetronome();
    final host = TestHost();
    final container = ProviderContainer(
      overrides: [
        ...buildMetronomeTestOverrides(),
        metronomeProvider.overrideWith(() => metronome),
        liveHostControllerProvider.overrideWith(() => host),
      ],
    );
    addTearDown(container.dispose);
    const boundary = ValueKey('bar');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: RepaintBoundary(
                  key: boundary,
                  child: LiveHostBar(hasBacking: false),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> capture(String name) async {
      if (Platform.environment['RENDER_243'] == '1') {
        await tester.pump(const Duration(milliseconds: 400));
        Directory('build/design_review/243').createSync(recursive: true);
        await writePng(tester, boundary, 'build/design_review/243/$name.png');
      }
    }

    final height = tester.getSize(find.byType(LiveHostBar)).height;
    expect(find.text('Go live'), findsOneWidget);
    await capture('not_live');
    host.goLive();
    await tester.pump();
    expect(find.text('LIVE'), findsOneWidget);
    final link = find.widgetWithText(TextButton, 'Live link');
    expect(
      find.descendant(of: link, matching: find.byIcon(Icons.qr_code)),
      findsOneWidget,
    );
    expect(tester.getSize(link).height, greaterThanOrEqualTo(48));
    expect(find.byTooltip('Next song'), findsNothing);
    expect(tester.getSize(find.byType(LiveHostBar)).height, height);
    await capture('live_without_backing');
    metronome.withSetlist();
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip('Previous song'),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('Next song'));
    await tester.pump();
    expect(container.read(metronomeProvider).currentSetlistIndex, 1);
    expect(tester.getSize(find.byType(LiveHostBar)).height, height);
    await capture('live_setlist_middle');
    await tester.tap(find.byTooltip('Next song'));
    await tester.pump();
    expect(container.read(metronomeProvider).currentSetlistIndex, 2);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip('Next song'),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );
    expect(tester.getSize(find.byType(LiveHostBar)).height, height);
    await capture('live_setlist_last');
    await tester.tap(find.byTooltip('Previous song'));
    await tester.pump();
    expect(container.read(metronomeProvider).currentSetlistIndex, 1);
    metronome.withoutSetlist();
    await tester.pump();
    expect(find.byTooltip('Previous song'), findsNothing);
  });
}
