import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/providers/wakelock_provider.dart';
import 'package:flowgroove/services/audio/wall_clock_scheduler.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_stopwatch.dart';
import '../helpers/metronome_test_runtime.dart';

/// Notes when each click is played.
class _TimedAudio extends FakeMetronomeAudioClient {
  _TimedAudio(this._micros);

  final int Function() _micros;
  final clicks = <int>[];

  @override
  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  }) async => clicks.add(_micros());
}

void main() {
  // Not Android, where the app first asks to show notifications.
  final phone = TargetPlatformVariant.only(TargetPlatform.iOS);

  // The metronome as the screen starts it, on the engine that is timed in
  // Dart, with a clock the test moves. The other engines are timed in
  // test/contract/click_contract_test.dart.
  Future<List<int>> play(WidgetTester tester, int bpm, Duration time) async {
    final from = tester.binding.clock.now();
    int micros() => tester.binding.clock.now().difference(from).inMicroseconds;
    final audio = _TimedAudio(micros);
    final haptics = FakeMetronomeHapticsClient();
    final playback = FlutterMetronomePlaybackClient(
      audioClient: audio,
      hapticsClient: haptics,
      scheduler: WallClockScheduler(stopwatch: FakeStopwatch(micros)),
    );
    final container = ProviderContainer(
      overrides: [
        metronomeAudioClientProvider.overrideWithValue(audio),
        metronomeHapticsProvider.overrideWithValue(haptics),
        metronomePlaybackClientProvider.overrideWithValue(playback),
        wakelockProvider.overrideWithValue(FakeWakelockController()),
      ],
    );
    addTearDown(container.dispose);
    final metronome = container.read(metronomeProvider.notifier)
      ..setBpm(bpm)
      ..start();
    await tester.pump(time);
    expect(container.read(metronomeProvider).isPlaying, isTrue);

    metronome.stop();
    final played = audio.clicks.length;
    await tester.pump(const Duration(seconds: 5));
    expect(audio.clicks, hasLength(played), reason: 'silent after stop');
    return audio.clicks;
  }

  testWidgets('tick intervals are accurate at 120 BPM over 10 seconds', (
    tester,
  ) async {
    final clicks = await play(tester, 120, const Duration(seconds: 10));

    // The first one at once, the last one at 10 s.
    expect(clicks, hasLength(21));
    for (var i = 1; i < clicks.length; i++) {
      expect(clicks[i] - clicks[i - 1], closeTo(500000, 1000));
    }
  }, variant: phone);

  testWidgets('no drift over 10 minutes at a tempo of uneven length', (
    tester,
  ) async {
    // 60 / 121 s is no whole number of microseconds.
    final clicks = await play(tester, 121, const Duration(minutes: 10));

    expect(clicks.length, closeTo(1210, 1));
    final last = clicks.last - clicks.first;
    expect(last, closeTo((clicks.length - 1) * 60000000 / 121, 1000));
  }, variant: phone);
}
