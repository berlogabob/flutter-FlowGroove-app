import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'song_copy.dart';
import 'song_peaks_web.dart';

// The browser's own audio encoder (WebCodecs). `package:web` has no types
// for it, so the few that are used are declared here.

@JS('AudioEncoder')
extension type _AudioEncoder._(JSObject _) implements JSObject {
  external factory _AudioEncoder(JSObject init);
  external static JSPromise<JSObject> isConfigSupported(JSObject config);
  external void configure(JSObject config);
  external void encode(_AudioData data);
  external JSPromise<JSAny?> flush();
  external void close();
}

@JS('AudioData')
extension type _AudioData._(JSObject _) implements JSObject {
  external factory _AudioData(JSObject init);
  external void close();
}

extension type _Chunk._(JSObject _) implements JSObject {
  external int get byteLength;
  external void copyTo(JSUint8Array destination);
}

JSObject _config(int channels) =>
    {
          'codec': 'mp4a.40.2',
          'sampleRate': songCopyRate,
          'numberOfChannels': channels,
          // What the app's recorder makes in mono; 160 kbps in stereo.
          'bitrate': channels == 2 ? 160000 : 128000,
          // Frames with their own headers, as the app keeps them.
          'aac': {'format': 'adts'},
        }.jsify()!
        as JSObject;

/// Whether this browser can make the copy of a song at all: Chrome and Edge
/// can; a browser that cannot uploads the original, and the next device
/// that can makes the copy.
Future<bool> canEncodeSongs() async {
  if (!globalContext.has('AudioEncoder')) return false;
  try {
    for (final channels in [1, 2]) {
      final answer = await _AudioEncoder.isConfigSupported(_config(channels))
          .toDart;
      if (answer.getProperty<JSBoolean?>('supported'.toJS)?.toDart != true) {
        return false;
      }
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// The browser's encoder for the copy of a song: the browser decodes the
/// file and resamples it to 44.1 kHz, and its AAC encoder writes ADTS.
class PlatformSongEncoder implements SongEncoder {
  const PlatformSongEncoder();

  @override
  Future<Uint8List?> encode(Uint8List source, {required int padFrames}) async {
    if (!await canEncodeSongs()) return null;
    _AudioEncoder? encoder;
    try {
      final context = web.OfflineAudioContext(1.toJS, 1, songCopyRate);
      final audio = await context
          .decodeAudioData(Uint8List.fromList(source).buffer.toJS)
          .toDart;
      final channels = audio.numberOfChannels < 2 ? 1 : 2;
      final frames = audio.length + padFrames;
      // Planar: all of the left channel, then all of the right, the silence
      // of the pad in front of each.
      final pcm = Float32List(frames * channels);
      for (var channel = 0; channel < channels; channel++) {
        pcm.setAll(
          channel * frames + padFrames,
          audio.getChannelData(channel).toDart,
        );
      }

      final out = BytesBuilder(copy: false);
      final failed = Completer<Object>();
      encoder = _AudioEncoder(
        {
              'output': (_Chunk chunk) {
                final bytes = Uint8List(chunk.byteLength);
                chunk.copyTo(bytes.toJS);
                out.add(bytes);
              }.toJS,
              'error': (JSAny? error) {
                if (!failed.isCompleted) failed.complete(error ?? 'encoder');
              }.toJS,
            }.jsify()!
            as JSObject,
      )..configure(_config(channels));
      // A second at a time: one block of the whole song would double what
      // is held in memory.
      for (var at = 0; at < frames; at += songCopyRate) {
        final count = at + songCopyRate > frames ? frames - at : songCopyRate;
        final block = Float32List(count * channels);
        for (var channel = 0; channel < channels; channel++) {
          block.setRange(
            channel * count,
            (channel + 1) * count,
            pcm,
            channel * frames + at,
          );
        }
        final data = _AudioData(
          {
                'format': 'f32-planar',
                'sampleRate': songCopyRate,
                'numberOfFrames': count,
                'numberOfChannels': channels,
                'timestamp': at * 1000000 ~/ songCopyRate,
                'data': block.toJS,
              }.jsify()!
              as JSObject,
        );
        encoder.encode(data);
        data.close();
      }
      await Future.any<Object?>([encoder.flush().toDart, failed.future]);
      if (failed.isCompleted || out.isEmpty) return null;
      return out.takeBytes();
    } catch (_) {
      return null;
    } finally {
      try {
        encoder?.close();
      } catch (_) {
        // Closed already, by its own error.
      }
    }
  }

  @override
  Future<Int16List?> decode(Uint8List adts) =>
      decodeSongPcm(adts, sampleRate: songCopyRate, durationMs: 0);
}

/// The app's copier: it measures this browser's encoder once and keeps what
/// it found.
final songCopier = SongCopier(const PlatformSongEncoder());
