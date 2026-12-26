import 'package:flowgroove/services/audio/engine/audio_route_monitor.dart';
import 'package:flowgroove/services/audio/engine/latency_calibration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('maps native route strings to AudioRoute', () {
    expect(AudioRouteMonitor.parse('bluetooth'), AudioRoute.bluetooth);
    expect(AudioRouteMonitor.parse('wired'), AudioRoute.wired);
    expect(AudioRouteMonitor.parse('speaker'), AudioRoute.speaker);
    expect(
      AudioRouteMonitor.parse('garbage'),
      AudioRoute.speaker,
    ); // safe default
  });

  test('reads the name of an output, and the plain route of before', () {
    expect(
      AudioRouteMonitor.parseOutput({'route': 'bluetooth', 'name': 'Buds'}),
      (route: AudioRoute.bluetooth, name: 'Buds'),
    );
    expect(AudioRouteMonitor.parseOutput('wired'), (
      route: AudioRoute.wired,
      name: '',
    ));
  });
}
