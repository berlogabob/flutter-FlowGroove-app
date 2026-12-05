import 'package:web/web.dart' as web;

import 'voice_backend.dart';
import 'web_audio_backend.dart';

/// [webContext] returns the AudioContext the app's other sounds share.
VoiceBackend createVoiceBackend({required Object? Function() webContext}) =>
    WebAudioBackend(() {
      final context = webContext();
      if (context == null) throw StateError('no AudioContext');
      return context as web.BaseAudioContext;
    });
