import 'package:shared_preferences/shared_preferences.dart';

enum AudioRoute { speaker, wired, bluetooth }

/// Where the sound comes out. The name tells two headphones apart; it is empty
/// for the speaker, and wherever the system gives none.
typedef AudioOutput = ({AudioRoute route, String name});

const phoneSpeaker = (route: AudioRoute.speaker, name: '');

/// How late each output sounds, kept on this device only.
class LatencyCalibration {
  LatencyCalibration({required this._prefs}) {
    _userOffsetMs = _prefs.getInt(_key) ?? 0;
  }

  static const _key = 'metronome_latency_offset_ms';
  static const _routeKey = 'metronome_output_route';
  static const maxDelayMs = 500;

  final SharedPreferences _prefs;
  int _userOffsetMs = 0;

  static String _delayKey(AudioOutput output) =>
      'metronome_delay_ms.${output.route.name}.${output.name}';

  /// How late [output] sounds beyond what the engine knows of itself.
  int delayMs(AudioOutput output) => _prefs.getInt(_delayKey(output)) ?? 0;

  Future<void> setDelayMs(AudioOutput output, int ms) =>
      _prefs.setInt(_delayKey(output), ms);

  /// The output a person picked in a browser, which cannot tell them apart.
  AudioRoute get pickedRoute =>
      AudioRoute.values.asNameMap()[_prefs.getString(_routeKey)] ??
      AudioRoute.speaker;

  Future<void> pickRoute(AudioRoute route) =>
      _prefs.setString(_routeKey, route.name);

  /// One offset for every output: what the iPad and Mac engine reads.
  int get userOffsetMs => _userOffsetMs;

  void setUserOffsetMs(int ms) {
    _userOffsetMs = ms;
    _prefs.setInt(_key, ms);
  }

  /// For the engines that keep a delay per output.
  Future<void> dropUserOffset() {
    _userOffsetMs = 0;
    return _prefs.remove(_key);
  }

  int defaultForRoute(AudioRoute r) {
    switch (r) {
      case AudioRoute.speaker:
        return 0;
      case AudioRoute.wired:
        return 20;
      case AudioRoute.bluetooth:
        return 150;
    }
  }

  int effectiveOffsetMs(AudioRoute r) => _userOffsetMs + defaultForRoute(r);

  int effectiveOffsetFrames(AudioRoute r, int sampleRate) =>
      (effectiveOffsetMs(r) / 1000 * sampleRate).round();
}

/// The delay that [taps] show against [clicks], the moments the engine said a
/// click was heard; both in ms on one clock, the clicks a second apart. Null
/// when there are too few taps, or they do not agree.
int? measuredDelayMs({required List<int> clicks, required List<int> taps}) {
  final late = [
    for (final tap in taps)
      for (final click in clicks)
        // People tap a little early, headphones sound late: the second around
        // a click is not split in the middle.
        if (tap - click >= -250 && tap - click < 750) tap - click,
  ]..sort();
  if (late.length < 10) return null;
  final middle = late[late.length ~/ 2];
  final close = late.where((ms) => (ms - middle).abs() <= 60).length;
  if (close < late.length * 0.6) return null;
  return middle.clamp(0, LatencyCalibration.maxDelayMs);
}
