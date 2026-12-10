/// The copy of a song the app keeps: one kind of file on every device, so
/// that each of them reads the same samples at the same times from it.
/// ADTS AAC-LC at 44.1 kHz, starting on the same sample as its original.
library;

import 'dart:math';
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

/// What import keeps of a picked song file: the copy [copyOf] makes of it,
/// as an `aac` file with its own length, or the file itself when there is no
/// copy to be had (an encoder this device lacks, a file it cannot read, a
/// failure half way). A file that is already a copy is kept as it is, and
/// called what it is whatever its name said.
Future<({Uint8List bytes, String ext, int? durationMs})> songImportOf(
  Uint8List bytes,
  String ext, {
  required Future<Uint8List?> Function(Uint8List source) copyOf,
}) async {
  if (isSongCopy(bytes)) return (bytes: bytes, ext: 'aac', durationMs: null);
  Uint8List? copy;
  try {
    copy = await copyOf(bytes);
  } catch (_) {
    // The original is still a song that plays: import goes on with it.
  }
  return copy == null
      ? (bytes: bytes, ext: ext, durationMs: null)
      : (bytes: copy, ext: 'aac', durationMs: adtsDurationMs(copy));
}

/// What a platform supplies for making copies.
abstract interface class SongEncoder {
  /// [source] (any file the platform reads) as ADTS AAC-LC at 44.1 kHz, its
  /// own one or two channels, with [padFrames] of silence put in front
  /// before encoding. Null when it cannot. [path] is where [source] already
  /// is in a file on this device, if it is: an encoder that reads files can
  /// read it there and need not write a master out a second time.
  Future<Uint8List?> encode(
    Uint8List source, {
    required int padFrames,
    String? path,
  });

  /// An ADTS file as mono PCM at 44.1 kHz, as every device's click engine
  /// reads it. Null when it cannot.
  Future<Int16List?> decode(Uint8List adts);
}

/// Makes the copy of a song that starts on the same sample as the song.
///
/// An AAC encoder starts its output late by a lead-in of its own (2112
/// samples for Apple's, 2048 for Android's), so a plain copy starts 23 to
/// 48 ms after the file it was made from, and everything saved against that
/// file (regions, the grid, markers) would be off by as much. Here the
/// lead-in is measured, the start is padded until it is whole frames, and
/// those frames are dropped. No number is taken on trust: the first copy is
/// made only after the whole rule has put a test sound where it belongs.
class SongCopier {
  SongCopier(this.encoder);

  final SongEncoder encoder;
  Future<int?>? _priming;
  Future<bool?>? _proven;

  /// Samples the encoder starts late by; measured once, then kept. Null when
  /// it cannot be measured.
  Future<int?> priming() => _priming ??= _measure();

  /// The copy of [source], or null when no copy can be vouched for (the
  /// caller then keeps the original). An ADTS file comes back as it is.
  Future<Uint8List?> copyOf(Uint8List source, {String? path}) async {
    if (isSongCopy(source)) return source;
    final proven = await (_proven ??= _prove());
    if (proven == null) {
      // The encoder gave nothing (no room for the test sound, say). That is
      // no verdict on it: the next song asks again.
      _proven = null;
      _priming = null;
    }
    return proven == true ? _copy(source, path: path) : null;
  }

  Future<Uint8List?> _copy(Uint8List source, {String? path}) async {
    final late = await priming();
    if (late == null) return null;
    final pad = leadPad(late);
    final encoded = await encoder.encode(source, padFrames: pad, path: path);
    final copy = encoded == null
        ? null
        : dropLeadFrames(encoded, (late + pad) ~/ aacFrame);
    // An encoder that stopped early would put part of a song in its place.
    // shortcut: only a 16-bit WAV says how long it is without being decoded;
    // nothing else is checked. Upgrade when the encoders report what they read.
    final whole = wavDurationMs(source);
    if (copy != null && whole != null) {
      if ((adtsDurationMs(copy) ?? 0) < whole - 100) return null;
    }
    return copy;
  }

  Future<int?> _measure() async {
    final (probe, at) = _probe(songCopyRate);
    final encoded = await encoder.encode(probe, padFrames: 0);
    final pcm = encoded == null ? null : await encoder.decode(encoded);
    final onset = pcm == null ? -1 : _onset(pcm);
    final late = onset - at;
    // More than four frames is no encoder's lead-in: the sound was not found.
    return onset < 0 || late < 0 || late >= 4 * aacFrame ? null : late;
  }

  // The whole rule on a file that also has to be resampled, and in stereo,
  // as most songs are: a resampler that is late, or a lead-in that differs
  // in stereo, moves a song as surely as a wrong number does. Null when the
  // encoder gave nothing to judge.
  Future<bool?> _prove() async {
    const rate = 48000;
    final (probe, at) = _probe(rate, channels: 2);
    final copy = await _copy(probe);
    final pcm = copy == null ? null : await encoder.decode(copy);
    if (pcm == null) return null;
    // Two samples: one for the rounding of the place to 44.1 kHz, one for
    // the rule that finds it.
    return (_onset(pcm) - at * songCopyRate / rate).abs() <= 2;
  }

  /// One second of 16-bit WAV at [rate], the same in each of [channels],
  /// silent but for a 20 ms 1 kHz burst from its middle, and where [_onset]
  /// finds that burst in it: the same rule reads the original and the copy,
  /// so its own lag cancels.
  static (Uint8List, int) _probe(int rate, {int channels = 1}) {
    final pcm = Int16List(rate);
    for (var i = 0; i < rate ~/ 50; i++) {
      pcm[rate ~/ 2 + i] = (20000 * sin(2 * pi * 1000 * i / rate)).round();
    }
    final bytes = rate * 2 * channels;
    final data = ByteData(44 + bytes);
    void tag(int offset, String text) {
      for (var i = 0; i < 4; i++) {
        data.setUint8(offset + i, text.codeUnitAt(i));
      }
    }

    tag(0, 'RIFF');
    data.setUint32(4, 36 + bytes, Endian.little);
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    data
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, channels, Endian.little)
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, bytes, Endian.little)
      ..setUint16(32, 2 * channels, Endian.little)
      ..setUint16(34, 16, Endian.little);
    tag(36, 'data');
    data.setUint32(40, bytes, Endian.little);
    for (var i = 0; i < rate * channels; i++) {
      data.setInt16(44 + i * 2, pcm[i ~/ channels], Endian.little);
    }
    return (data.buffer.asUint8List(), _onset(pcm));
  }

  /// Where a burst starts: the first sample above a fifth of the loudest.
  static int _onset(Int16List pcm) {
    var peak = 0;
    for (final sample in pcm) {
      peak = max(peak, sample.abs());
    }
    return peak == 0 ? -1 : pcm.indexWhere((sample) => sample.abs() * 5 > peak);
  }
}
