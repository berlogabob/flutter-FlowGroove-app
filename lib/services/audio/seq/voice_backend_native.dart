import 'soloud_backend.dart';
import 'voice_backend.dart';

/// [webContext] is for the browser's backend and not used here.
VoiceBackend createVoiceBackend({required Object? Function() webContext}) =>
    SoLoudBackend();
