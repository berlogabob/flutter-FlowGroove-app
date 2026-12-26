import '../../../models/midi_song.dart';

/// Detects a track's role using zero-based MIDI channels and programs.
MidiRole detectRole({
  required String name,
  required int channel,
  required int program,
  required int maxPitch,
}) {
  if (channel == 9) return MidiRole.drums;

  // Whole words only ("Rising pad" is not "sing"): letters split at capitals
  // and at anything that is not a letter.
  final words = name
      .replaceAllMapped(RegExp('([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .toLowerCase()
      .split(RegExp('[^a-z]+'))
      .toSet();
  const hints = [
    (MidiRole.drums, ['drum', 'drumkit', 'drumset', 'perc', 'percussion']),
    (MidiRole.bass, ['bass']),
    (MidiRole.guitar, ['guitar', 'gtr']),
    (MidiRole.vocal, ['vocal', 'vox', 'voice', 'choir', 'sing', 'singer']),
    (MidiRole.keys, ['piano', 'keys', 'organ']),
    (MidiRole.strings, ['string', 'violin', 'cello']),
    (MidiRole.lead, ['lead', 'melody', 'solo']),
  ];
  for (final (role, keywords) in hints) {
    if (keywords.any((k) => words.contains(k) || words.contains('${k}s'))) {
      return role;
    }
  }

  if (program == 0 && maxPitch <= 55) return MidiRole.bass;
  return switch (program) {
    >= 0 && <= 23 => MidiRole.keys,
    >= 24 && <= 31 => MidiRole.guitar,
    >= 32 && <= 39 => MidiRole.bass,
    >= 52 && <= 54 => MidiRole.vocal,
    >= 40 && <= 55 => MidiRole.strings,
    >= 56 && <= 79 => MidiRole.lead,
    >= 80 && <= 103 => MidiRole.synth,
    _ => MidiRole.other,
  };
}
