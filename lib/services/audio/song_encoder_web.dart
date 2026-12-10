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
  external int get encodeQueueSize;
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
  Future<Uint8List?> encode(
    Uint8List source, {
    required int padFrames,
    String? path,
  }) async {
    if (!await canEncodeSongs()) return null;
    _AudioEncoder? encoder;
    try {
      final context = web.OfflineAudioContext(1.toJS, 1, songCopyRate);
      final audio = await context
          .decodeAudioData(Uint8List.fromList(source).buffer.toJS)
          .toDart;
      final channels = audio.numberOfChannels < 2 ? 1 : 2;
      final frames = audio.length + padFrames;
      // The decoded song as the browser holds it: read in place, not copied.
      final pcm = [
        for (var channel = 0; channel < channels; channel++)
          audio.getChannelData(channel).toDart,
      ];

      final out = BytesBuilder(copy: false);
      final failed = Completer<Object>();
      encoder = _AudioEncoder(
        {
              'output': (_Chunk chunk) {
                // Filled on the browser's side and then read: a list handed
                // over from here can be a copy, which would stay empty.
                final bytes = JSUint8Array.withLength(chunk.byteLength);
                chunk.copyTo(bytes);
                out.add(bytes.toDart);
              }.toJS,
              'error': (JSAny? error) {
                if (!failed.isCompleted) failed.complete(error ?? 'encoder');
              }.toJS,
            }.jsify()!
            as JSObject,
      )..configure(_config(channels));
      // A second at a time, planar (all of the left, then all of the
      // right), the silence of the pad in front. The encoder works between
      // the blocks, so it is given time: without that every block of a long
      // song waits in memory beside the song itself.
      for (var at = 0; at < frames; at += songCopyRate) {
        while (encoder.encodeQueueSize > 4 && !failed.isCompleted) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        if (failed.isCompleted) return null;
        final count = at + songCopyRate > frames ? frames - at : songCopyRate;
        final block = Float32List(count * channels);
        // The part of this block that is song, in the song's own frames.
        final from = at < padFrames ? 0 : at - padFrames;
        final to = at + count - padFrames;
        if (to > from) {
          for (var channel = 0; channel < channels; channel++) {
            block.setRange(
              channel * count + (from + padFrames - at),
              (channel + 1) * count,
              pcm[channel],
              from,
            );
          }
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
