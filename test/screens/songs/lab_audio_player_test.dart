// Comes with just_audio; only the fake needs it.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:flowgroove/screens/songs/components/lab_recording_sheet.dart';
import 'package:flowgroove/services/audio/audio_file_cache.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:material_ui/material_ui.dart';

/// The player answers partly outside fake time, hence the step in real time.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('Play says when it cannot load, and loads once at a time', (
    tester,
  ) async {
    final previous = JustAudioPlatform.instance;
    final previousCache = audioFileCache;
    final audio = JustAudioPlatform.instance = _Audio();
    audioFileCache = (_, _) async => null;
    addTearDown(() {
      JustAudioPlatform.instance = previous;
      audioFileCache = previousCache;
    });
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: LabAudioPlayer(url: 'https://example.test/a.aac'),
          ),
        ),
      ),
    );
    final play = find.byType(IconButton);

    await tester.tap(play);
    await _settle(tester);
    await tester.tap(play);
    await _settle(tester);
    expect(audio.loads, 1);

    audio.gate.complete();
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.textContaining("Couldn't play"), findsOneWidget);

    await tester.tap(play);
    await _settle(tester);
    expect(audio.loads, 2);
  });
}

/// Every load waits for [gate], then fails.
class _Audio extends JustAudioPlatform {
  final gate = Completer<void>();
  int loads = 0;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      _AudioPlayer(request.id, this);

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async => DisposePlayerResponse();
}

class _AudioPlayer extends AudioPlayerPlatform {
  _AudioPlayer(super.id, this.audio);

  final _Audio audio;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      const Stream.empty();

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    audio.loads++;
    await audio.gate.future;
    throw PlatformException(code: '0', message: 'offline');
  }

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async =>
      DisposeResponse();

  // just_audio sets these on every load.
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async => SetAndroidAudioAttributesResponse();

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async => SetAutomaticallyWaitsToMinimizeStallingResponse();
}
