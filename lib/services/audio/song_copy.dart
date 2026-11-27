/// The copy of a song the app keeps: one kind of file on every device, so
/// that each of them reads the same samples at the same times from it.
/// ADTS AAC-LC at 44.1 kHz, starting on the same sample as its original.
library;

import 'dart:typed_data';

import 'audio_note_edit.dart';

/// The rate a copy is made at: the one the engine mixes at, and twice the
/// one the analysis reads at, so no device resamples a song it loads.
const songCopyRate = 44100;

/// Samples in a frame of AAC-LC.
const aacFrame = 1024;

/// What kind of audio file [bytes] is, by its first bytes, as the extension
/// the system's decoder has to see on it (it refuses a WAV named `.aac`), or
/// null for one it does not read (ogg) or that is not known.
String? audioTypeOf(Uint8List bytes) {
  bool at(int offset, String tag) {
    if (bytes.length < offset + tag.length) return false;
    for (var i = 0; i < tag.length; i++) {
      if (bytes[offset + i] != tag.codeUnitAt(i)) return false;
    }
    return true;
  }

  // ADTS AAC: the sync word with layer bits 00 (MPEG audio has 01 to 11).
  if (bytes.length >= 2 && bytes[0] == 0xFF && (bytes[1] & 0xF6) == 0xF0) {
    return 'aac';
  }
  if (at(0, 'RIFF') && at(8, 'WAVE')) return 'wav';
  if (at(0, 'fLaC')) return 'flac';
  if (at(4, 'ftyp')) return 'm4a';
  if (at(0, 'FORM') && (at(8, 'AIFF') || at(8, 'AIFC'))) return 'aiff';
  if (at(0, 'caff')) return 'caf';
  // An ID3 tag, or the sync bits of an MPEG audio frame.
  if (at(0, 'ID3') ||
      (bytes.length >= 2 && bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0)) {
    return 'mp3';
  }
  return null;
}

/// Whether [bytes] is already in the format the app keeps (ADTS AAC, at
/// whatever rate: every device's AAC decoder resamples it to the same place).
bool isSongCopy(Uint8List bytes) => audioTypeOf(bytes) == 'aac';

/// An AAC encoder starts its output late, by [priming] samples of its own
/// lead-in. This many samples of silence in front of the song make that a
/// whole number of frames, which can then be dropped ([dropLeadFrames]).
int leadPad(int priming) => (aacFrame - priming % aacFrame) % aacFrame;

/// [adts] without its first [count] frames. Null when it is no ADTS stream,
/// or when nothing would be left.
Uint8List? dropLeadFrames(Uint8List adts, int count) {
  final frames = parseAdtsFrames(adts);
  if (frames == null || count < 0 || count >= frames.length) return null;
  return Uint8List.sublistView(adts, frames[count].offset);
}
