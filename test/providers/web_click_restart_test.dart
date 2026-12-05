import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flutter_test/flutter_test.dart';

import 'web_click_grid_test.dart'
    show FakeHapticsClient, FakeWebAudioClient, config;

void main() {
  testWidgets('a stopped click offers no bar grid until the next start', (
    tester,
  ) async {
    var now = 12.5;
    final client = WebAudioLookaheadPlaybackClient(
      webAudioClient: FakeWebAudioClient(),
      hapticsClient: FakeHapticsClient(),
      clock: () => now,
    );
    addTearDown(client.dispose);
    double barLength() => client.barTimeSeconds(1) - client.barTimeSeconds(0);

    await client.start(config(), onTick: (_) {});
    final played = barLength();
    expect(played, greaterThan(0));

    // The transport sends its stop command in the same turn as this call, so
    // the grid it was playing on is still there until the stop has finished.
    final stopping = client.stop();
    expect(barLength(), played);
    await stopping;

    // Between sessions every bar is at the same instant: the backing engine
    // reads that as "no clock" and neither launches nor schedules anything.
    expect(barLength(), 0);

    now = 40;
    await client.start(config(), onTick: (_) {});
    expect(barLength(), closeTo(played, 1e-9));
    expect(client.barTimeSeconds(0), greaterThan(40));
    await client.stop();
  });
}
