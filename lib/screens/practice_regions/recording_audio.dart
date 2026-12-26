import 'dart:io';
import 'dart:typed_data';

import '../../services/audio/audio_file_cache.dart';

/// The sound of one recording: its cached file, its bytes and its samples.
/// A load that failed is not kept, so the next call tries again.
class RecordingAudio {
  RecordingAudio({
    required this.url,
    required this.fetcher,
    required this.durationMs,
    required this.decode,
    required this.onSamples,
  });

  /// Where the recording is stored now; null once the page is closed.
  final String? Function() url;
  final Future<Uint8List> Function(String url) Function() fetcher;
  final int Function() durationMs;
  final Future<Int16List?> Function(
    Uint8List bytes, {
    required int sampleRate,
    required int durationMs,
  })
  decode;

  /// [samples] have just arrived.
  final void Function() onSamples;

  /// The cached file that the player loaded, if any.
  String? songPath;

  /// The recording at 22050 Hz, once a call to [ensureSamples] got it.
  Int16List? samples;
  Future<Int16List?>? _samplesLoad;
  Future<Uint8List>? _uncachedBytes;

  /// The zoom asks for the samples once: a file that cannot be decoded must
  /// not be tried again on every frame.
  bool zoomAsked = false;

  /// The recording is another file now.
  void reset() {
    samples = null;
    _samplesLoad = null;
    _uncachedBytes = null;
    zoomAsked = false;
  }

  /// If the recording never came down, the zoom wave asks for it again.
  void retryZoom() {
    if (songPath == null && _uncachedBytes == null) zoomAsked = false;
  }

  Future<File?> cachedFile() => audioFileCache(url()!, fetcher());

  Future<Uint8List> readBytes() async {
    try {
      final file = await cachedFile();
      if (file != null) return await file.readAsBytes();
    } catch (_) {}
    final load = _uncachedBytes ??= fetcher()(url()!);
    try {
      return await load;
    } catch (_) {
      if (identical(load, _uncachedBytes)) _uncachedBytes = null;
      rethrow;
    }
  }

  Future<Int16List?> ensureSamples() async {
    if (samples != null) return samples;
    final load = _samplesLoad ??= _loadSamples();
    final pcm = await load;
    if ((pcm == null || pcm.isEmpty) && identical(load, _samplesLoad)) {
      _samplesLoad = null;
    }
    return pcm;
  }

  Future<Int16List?> _loadSamples() async {
    final from = url();
    if (from == null) return null;
    final duration = durationMs();
    try {
      final path = songPath;
      Future<Int16List?> read() async {
        final bytes = await readBytes();
        if (url() != from) return null;
        return decode(bytes, sampleRate: 22050, durationMs: duration);
      }

      final pcm = await cachedPcm22k(path == null ? null : File(path), read);
      if (url() != from) return null;
      if (pcm != null && pcm.isNotEmpty) {
        samples = pcm;
        onSamples();
      }
      return pcm;
    } catch (_) {
      return null;
    }
  }
}
