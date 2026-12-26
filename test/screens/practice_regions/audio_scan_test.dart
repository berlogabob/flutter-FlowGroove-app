import 'dart:async';
import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/screens/practice_regions/auto_slice_sheet.dart';
import 'package:flowgroove/screens/practice_regions_screen.dart';
import 'package:flowgroove/services/audio/audio_scan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../practice_regions_screen_test.dart' show PracticeRegionsScreenFixture;

/// 30 s of hits at 120 BPM over a hum, the "one" of each bar louder and a
/// soft hit between the beats.
Int16List _song() {
  final pcm = Int16List(22050 * 30);
  for (var i = 0; i < pcm.length; i++) {
    pcm[i] = i.isEven ? 1500 : -1500;
  }
  var half = 0;
  for (var t = 6615; t + 220 < pcm.length; t += 11025 ~/ 2) {
    final value = half.isOdd
        ? 3000
        : half % 8 == 0
        ? 30000
        : 12000;
    half++;
    for (var b = 0; b < 220; b++) {
      pcm[t + b] = b.isEven ? value : -value;
    }
  }
  return pcm;
}

class _SlowScan extends AudioScan {
  int scans = 0;
  Completer<void>? gate;

  @override
  Future<R> run<M, R>(Iterable<R?> Function(M) steps, M message) async {
    scans++;
    await gate?.future;
    return steps(message).last as R;
  }
}

void main() {
  late _SlowScan scan;
  setUp(() {
    final previous = audioScan;
    audioScan = scan = _SlowScan();
    addTearDown(() => audioScan = previous);
  });

  Future<void> openSheet(
    WidgetTester tester,
    Int16List pcm, {
    AudioGrid? grid,
  }) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAutoSliceSheet(
                context,
                grid: grid,
                ensurePcm: () async => pcm,
                songBpm: () => null,
                durationMs: () => 30000,
                snap: () => false,
                time: (ms) => '$ms',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('ten slider moves need one scan', (tester) async {
    await openSheet(tester, _song());
    await tester.pumpAndSettle();
    expect(find.textContaining('120 BPM'), findsOneWidget);
    await tester.tap(find.text('Chop by transients'));
    await tester.pumpAndSettle();
    final counts = <String>{};
    for (var i = 0; i < 10; i++) {
      tester.widget<Slider>(find.byType(Slider)).onChanged!(i.isEven ? 0.5 : 3);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      counts.add(tester.widget<Text>(find.textContaining(' slices')).data!);
    }
    expect(counts, hasLength(2));
    expect(scan.scans, 1);
  });

  for (final grid in [null, const AudioGrid(bpm: 120, offsetMs: 300)]) {
    testWidgets('a slow scan leaves the sheet moving, grid: ${grid != null}', (
      tester,
    ) async {
      scan.gate = Completer();
      await openSheet(tester, _song(), grid: grid);
      final spinner = find.byType(CircularProgressIndicator);
      expect(spinner, findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue);

      await tester.tap(find.text('Find sections'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(spinner, findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue);

      scan.gate!.complete();
      await tester.pumpAndSettle();
      expect(spinner, findsNothing);
      expect(scan.scans, 2);
    });
  }

  testWidgets('the next opening uses the scan of the first', (tester) async {
    final pcm = _song();
    await openSheet(tester, pcm);
    await openSheet(tester, pcm);
    expect(scan.scans, 1);
    await openSheet(tester, _song());
    expect(scan.scans, 2);
  });

  final fixture = PracticeRegionsScreenFixture(
    duration: const Duration(seconds: 30),
  );
  testWidgets('manual setup listens without stopping the page', (tester) async {
    final previous = PracticeRegionsScreen.decodePcm;
    addTearDown(() => PracticeRegionsScreen.decodePcm = previous);
    Int16List? pcm;
    PracticeRegionsScreen.decodePcm = (
      _, {
      required sampleRate,
      required durationMs,
    }) async => pcm;
    await fixture.pump(
      tester,
      PracticeRegionsScreenFixture.entry(regions: const []),
    );
    await tester.tap(find.text('Analyze song'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Analyze'));
    await fixture.settleAudio(tester);
    pcm = _song();
    scan.gate = Completer();
    await tester.tap(find.text('Manual setup'));
    await fixture.settleAudio(tester);
    expect(find.text('Listening…'), findsOneWidget);
    expect(tester.hasRunningAnimations, isTrue);
    scan.gate!.complete();
    await fixture.settleAudio(tester);
    expect(find.text('We hear 120.0 BPM'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await fixture.settleAudio(tester);
    final scans = scan.scans;
    expect(scans, greaterThan(1));
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await fixture.settleAudio(tester);
    expect(scan.scans, scans);
  });

  test('in a browser a scan pauses, with the same result', () async {
    Iterable<int?> steps() sync* {
      for (var i = 0; i < 10; i++) {
        final work = Stopwatch()..start();
        while (work.elapsedMilliseconds < 10) {}
        yield null;
      }
      yield 7;
    }

    var frames = 0;
    final screen = Timer.periodic(Duration.zero, (_) => frames++);
    addTearDown(screen.cancel);
    expect(await runInPauses(steps()), 7);
    expect(frames, greaterThan(5));
  });

  test('a scan that failed is made again', () async {
    final pcm = _song();
    scan.gate = Completer()..completeError(StateError('stopped'));
    await expectLater(audioScan.tempo(pcm), throwsStateError);
    scan.gate = null;
    expect((await audioScan.tempo(pcm)).tempo!.bpm, closeTo(120, 0.5));
  });
}
