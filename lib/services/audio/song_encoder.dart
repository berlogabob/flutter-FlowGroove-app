/// The platform's encoder for the copy of a song the app keeps (see
/// `SongCopier` in song_copy.dart), and the one copier of the app.
library;

export 'song_encoder_native.dart'
    if (dart.library.js_interop) 'song_encoder_web.dart';
