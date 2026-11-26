import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../models/audio_region.dart' show pcmChannels;
import 'audio_note_edit.dart';

/// Waveform peaks for an imported song file, decoded by the browser, which
/// handles every format it can play (mp3, m4a/aac, wav, ogg, flac).
Future<List<int>?> decodeSongPeaks(Uint8List bytes) async {
  final context = web.OfflineAudioContext(1.toJS, 1, 44100);
  try {
    // decodeAudioData detaches the buffer it is given, so hand it a copy.
    final buffer = await context
        .decodeAudioData(Uint8List.fromList(bytes).buffer.toJS)
        .toDart;
    final peaks = peaksFromFloats(buffer.getChannelData(0).toDart);
    return peaks.isEmpty ? null : peaks;
  } catch (_) {
    return null;
  }
}

/// The whole song as mono 16-bit PCM at [sampleRate], for playing it inside
/// the click engine. The browser decodes and resamples to the context rate.
Future<Int16List?> decodeSongPcm(
  Uint8List bytes, {
  required int sampleRate,
  required int durationMs,
}) async {
  final context = web.OfflineAudioContext(1.toJS, 1, sampleRate);
  try {
    final buffer = await context
        .decodeAudioData(Uint8List.fromList(bytes).buffer.toJS)
        .toDart;
    // The decoded buffer keeps the file's channels. All of them go into the
    // mono mix: the left one alone loses whatever is panned right.
    final channels = buffer.numberOfChannels;
    final samples = buffer.getChannelData(0).toDart;
    for (var channel = 1; channel < channels; channel++) {
      final more = buffer.getChannelData(channel).toDart;
      for (var i = 0; i < samples.length; i++) {
        samples[i] += more[i];
      }
    }
    if (channels > 1) {
      for (var i = 0; i < samples.length; i++) {
        samples[i] /= channels;
      }
    }
    return samples.isEmpty ? null : pcm16FromFloats(samples);
  } catch (_) {
    return null;
  }
}

/// The whole song as interleaved stereo 16-bit PCM at [sampleRate], marked
/// with [pcmChannels]; a song with one channel comes back as it is, mono.
Future<Int16List?> decodeSongStereo(
  Uint8List bytes, {
  required int sampleRate,
}) async {
  final context = web.OfflineAudioContext(1.toJS, 1, sampleRate);
  try {
    final buffer = await context
        .decodeAudioData(Uint8List.fromList(bytes).buffer.toJS)
        .toDart;
    final left = buffer.getChannelData(0).toDart;
    if (left.isEmpty) return null;
    if (buffer.numberOfChannels < 2) return pcm16FromFloats(left);
    final right = buffer.getChannelData(1).toDart;
    final pcm = Int16List(left.length * 2);
    for (var i = 0; i < left.length; i++) {
      pcm[i * 2] = (left[i].clamp(-1.0, 1.0) * 32767).round();
      pcm[i * 2 + 1] = (right[i].clamp(-1.0, 1.0) * 32767).round();
    }
    pcmChannels[pcm] = 2;
    return pcm;
  } catch (_) {
    return null;
  }
}

/// Native only: the browser uploads the original file.
Future<({Uint8List bytes, List<int> peaks, int durationMs, int primingMs})?>
transcodeToAac(String path) async => null;

/// Web loops use the player's clip; see the native version.
Future<String?> loopWav(String audioPath, int startMs, int endMs) async => null;

Future<Object> songWav(String audioPath) async => throw UnsupportedError('web');
