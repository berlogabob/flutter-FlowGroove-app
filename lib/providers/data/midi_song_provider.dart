import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;

import '../../models/midi_song.dart';
import '../../models/song_lab.dart';
import '../../services/audio/midi/midi_bytes_cache.dart';
import '../../services/audio/midi/smf_song_parser.dart';
import 'data_providers.dart';

/// Reuses the lab audio download helper and can be overridden in tests.
final midiSongBytesFetcherProvider =
    Provider<Future<Uint8List> Function(String)>((ref) {
      final network = ref.watch(audioBytesFetcherProvider);
      return (url) => cachedMidiBytes(url, network);
    });

// A non-autoDispose URL family is the in-memory cache, shared across entries
// and retained for replays until the provider container is disposed.
final _midiSongByUrlProvider = FutureProvider.family<MidiSongData, String>((
  ref,
  fileUrl,
) async {
  final fetch = ref.watch(midiSongBytesFetcherProvider);
  return parseSmfSong(await fetch(fileUrl));
});

// Every copy of an entry is its own key, so a copy nobody watches is dropped.
final midiSongProvider = FutureProvider.autoDispose
    .family<MidiSongData?, SongLabEntry>((ref, entry) async {
      final fileUrl = entry.midiSong?.fileUrl;
      if (fileUrl == null) return null;
      // `read(.future)` adds no listener: stay alive until the song is there.
      final link = ref.keepAlive();
      try {
        return await ref.watch(_midiSongByUrlProvider(fileUrl).future);
      } finally {
        link.close();
      }
    });

/// Reads the file of [entry] again after a failed load, with the
/// `invalidate` of a widget's or a provider's ref.
void retryMidiSong(
  void Function(ProviderOrFamily provider) invalidate,
  SongLabEntry entry,
) {
  if (entry.midiSong?.fileUrl case final url?) {
    invalidate(_midiSongByUrlProvider(url));
  }
  invalidate(midiSongProvider(entry));
}
