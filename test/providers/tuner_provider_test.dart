import 'dart:async';
import 'dart:typed_data';

import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/instrument.dart';
import 'package:flowgroove/models/tuner_preset.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/repositories/tuner_preset_repository.dart';
import 'package:flowgroove/services/audio/pitch_analysis.dart';
import 'package:flowgroove/services/audio/pitch_detector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mocks.mocks.dart';

class _Identity extends AppUserNotifier {
  _Identity(this.initial);
  final AsyncValue<AppUser?> initial;
  @override
  AsyncValue<AppUser?> build() => initial;
  void change(AsyncValue<AppUser?> value) => state = value;
}

class _Presets extends TunerPresetRepository {
  final saved = <TunerPreset>[];
  final deleted = <TunerPreset>[];
  List<TunerPreset> loaded = [];
  bool fail = false;
  Completer<void>? pending;
  Completer<void>? loading;
  Set<TunerPresetScope> failed = {};
  @override
  Future<List<TunerPreset>> loadLocal() async => [];
  @override
  Future<List<TunerPreset>> loadSynced({
    String? bandId,
    String? songId,
    void Function(TunerPresetScope scope)? onFailed,
  }) async {
    final result = loaded;
    await loading?.future;
    failed.forEach((scope) => onFailed?.call(scope));
    return result;
  }

  @override
  Future<void> save(TunerPreset preset) async {
    if (fail) throw StateError('offline');
    saved.add(preset);
    await pending?.future;
  }

  @override
  Future<void> delete(TunerPreset preset) async {
    if (fail) throw StateError('offline');
    deleted.add(preset);
    await pending?.future;
  }
}

class _Microphone implements AudioInput {
  TunerPermissionState permission = TunerPermissionState.denied;
  Completer<TunerPermissionState> question = Completer();
  bool failStatus = false;
  int startCount = 0;
  StreamController<Uint8List> stream = StreamController();

  @override
  bool isRecording = false;
  @override
  int get sampleRate => 44100;
  @override
  Future<TunerPermissionState> permissionStatus() async {
    if (failStatus) throw StateError('plugin');
    return permission;
  }

  @override
  Future<TunerPermissionState> requestPermission() async =>
      permission = await question.future;
  @override
  Future<Stream<Uint8List>> start() async {
    startCount++;
    isRecording = true;
    stream = StreamController();
    return stream.stream;
  }

  @override
  Future<void> stop() async => isRecording = false;
  @override
  Future<void> dispose() => stop();
}

/// Waits until the notifier has its instruments, however slow the machine is.
Future<void> _loaded(ProviderContainer container) async {
  while (container.read(tunerProvider).instruments.isEmpty) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  await pumpEventQueue();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('haptic feedback and stage mode survive a restart', () async {
    SharedPreferences.setMockInitialValues({});
    Future<TunerState> restart({bool toggle = false}) async {
      final container = ProviderContainer();
      final notifier = container.read(tunerProvider.notifier);
      await pumpEventQueue();
      if (toggle) {
        notifier
          ..toggleHapticFeedback()
          ..toggleStageModeEnabled();
        await pumpEventQueue();
      }
      final state = container.read(tunerProvider);
      container.dispose();
      return state;
    }

    final first = await restart();
    expect((first.hapticEnabled, first.stageModeEnabled), (true, false));
    await restart(toggle: true);
    final restored = await restart();
    expect((restored.hapticEnabled, restored.stageModeEnabled), (false, true));
    expect(restored.stageModeActive, isFalse);
  });

  // Expected values from the equal-temperament table, not from the app's code.
  for (final (frequency, note, cents) in [
    (445.0, 'A4', 20),
    (430.0, 'A4', -40),
    (82.0, 'E2', -9),
    (270.0, 'C#4', -45),
    (1000.0, 'B5', 21),
  ]) {
    test('$frequency Hz is $note, $cents cents', () async {
      SharedPreferences.setMockInitialValues({});
      final detector = PitchDetector(
        audioInput: _Microphone()..permission = TunerPermissionState.granted,
      );
      final container = ProviderContainer(
        overrides: [
          tunerProvider.overrideWith(
            () => TunerNotifier(pitchDetector: detector),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(tunerProvider.notifier);
      expect(notifier.frequencyToNote(frequency).displayName, note);
      expect(notifier.calculateCents(frequency), cents);

      await notifier.startListening();
      for (var i = 0; i < 2; i++) {
        detector.onSample!(
          PitchSample(
            signalState: TunerSignalState.detected,
            frequencyHz: frequency,
            confidence: 1,
            rmsDb: -20,
          ),
        );
      }
      final state = container.read(tunerProvider);
      expect(state.note, note);
      expect(state.cents, cents);
    });
  }

  group('Microphone', () {
    late _Microphone microphone;
    late ProviderContainer container;
    late TunerNotifier notifier;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      microphone = _Microphone();
      container = ProviderContainer(
        overrides: [
          tunerProvider.overrideWith(
            () => TunerNotifier(
              pitchDetector: PitchDetector(audioInput: microphone),
              presetRepository: _Presets(),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      notifier = container.read(tunerProvider.notifier);
    });

    for (final (name, leave) in [
      ('leaving', (TunerNotifier tuner) => tuner.stopAll()),
      (
        'switching to Tone',
        (TunerNotifier tuner) => tuner.setMode(TunerMode.generate),
      ),
    ]) {
      test('$name during the permission question keeps it off', () async {
        final start = notifier.startListening();
        await pumpEventQueue();
        expect(container.read(tunerProvider).isStarting, isTrue);

        await leave(notifier);
        expect(container.read(tunerProvider).isStarting, isFalse);
        microphone.question.complete(TunerPermissionState.granted);
        await start;

        expect(microphone.startCount, 0);
        expect(microphone.isRecording, isFalse);
        expect(container.read(tunerProvider).isListening, isFalse);
        expect(container.read(tunerProvider).isStarting, isFalse);
      });
    }

    test('the question making the app inactive does not cancel it', () async {
      final start = notifier.startListening();
      await pumpEventQueue();
      await notifier.stopUnlessStarting();
      microphone.question.complete(TunerPermissionState.granted);
      await start;
      expect(microphone.isRecording, isTrue);
      expect(container.read(tunerProvider).isListening, isTrue);

      await notifier.stopUnlessStarting();
      expect(microphone.isRecording, isFalse);
      expect(container.read(tunerProvider).isListening, isFalse);
    });

    test(
      'a microphone that stops by itself is not shown as listening',
      () async {
        microphone.permission = TunerPermissionState.granted;
        await notifier.startListening();
        expect(container.read(tunerProvider).isListening, isTrue);

        await microphone.stream.close();
        await pumpEventQueue();

        expect(container.read(tunerProvider).isListening, isFalse);
        expect(container.read(tunerProvider).errorMessage, isNotNull);
        expect(microphone.isRecording, isFalse);
        await notifier.startListening();
        expect(container.read(tunerProvider).isListening, isTrue);
      },
    );

    test('a failed permission check does not lock the tuner', () async {
      microphone.failStatus = true;
      await notifier.startListening();
      expect(container.read(tunerProvider).isStarting, isFalse);
      expect(container.read(tunerProvider).errorMessage, isNotNull);

      microphone.failStatus = false;
      final start = notifier.startListening();
      await pumpEventQueue();
      microphone.question.completeError(StateError('browser'));
      await start;
      expect(container.read(tunerProvider).isStarting, isFalse);

      microphone.permission = TunerPermissionState.granted;
      await notifier.startListening();
      expect(container.read(tunerProvider).isListening, isTrue);
      expect(container.read(tunerProvider).errorMessage, isNull);
    });
  });

  test(
    'synced account save rejects demo before repository transport',
    () async {
      SharedPreferences.setMockInitialValues({});
      final repository = _Presets();
      final auth = MockFirebaseAuth();
      final user = MockUser();
      when(user.uid).thenReturn('u1');
      when(auth.currentUser).thenReturn(user);
      final identity = _Identity(
        AsyncValue.data(
          AppUser(uid: 'u1', accessRole: 'demo', createdAt: DateTime(2026)),
        ),
      );
      final container = ProviderContainer(
        overrides: [
          firebaseAuthProvider.overrideWithValue(auth),
          appUserProvider.overrideWith(() => identity),
          tunerProvider.overrideWith(
            () => TunerNotifier(presetRepository: repository),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(tunerProvider.notifier);
      await _loaded(container);
      await expectLater(
        notifier.addCustomTuning(
          const Tuning(id: 'test', name: 'Test', notes: ['E2']),
          scope: TunerPresetScope.account,
        ),
        throwsStateError,
      );
      expect(repository.saved, isEmpty);
      expect(container.read(tunerProvider).customTunings, isEmpty);
    },
  );

  test('synced delete rejects revoked identity before transport', () async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Presets();
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(user.uid).thenReturn('u1');
    when(auth.currentUser).thenReturn(user);
    final identity = _Identity(
      AsyncValue.data(AppUser(uid: 'u1', createdAt: DateTime(2026))),
    );
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        appUserProvider.overrideWith(() => identity),
        tunerProvider.overrideWith(
          () => TunerNotifier(presetRepository: repository),
        ),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(tunerProvider.notifier);
    await _loaded(container);
    await notifier.addCustomTuning(
      const Tuning(id: 'test', name: 'Test', notes: ['E2']),
      scope: TunerPresetScope.account,
    );
    expect(repository.saved.single.ownerId, 'u1');
    identity.change(
      AsyncValue.data(
        AppUser(uid: 'u1', accessRole: 'demo', createdAt: DateTime(2026)),
      ),
    );
    await expectLater(notifier.removeCustomTuning('test'), throwsStateError);
    expect(repository.deleted, isEmpty);
    expect(container.read(tunerProvider).customTunings.single.id, 'test');
  });

  testWidgets('a save and a delete that get no answer end in time', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Presets()..pending = Completer();
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(user.uid).thenReturn('u1');
    when(auth.currentUser).thenReturn(user);
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        appUserProvider.overrideWith(
          () => _Identity(
            AsyncValue.data(AppUser(uid: 'u1', createdAt: DateTime(2026))),
          ),
        ),
        tunerProvider.overrideWith(
          () => TunerNotifier(presetRepository: repository),
        ),
      ],
    );
    final notifier = container.read(tunerProvider.notifier);

    var saved = false;
    unawaited(
      notifier
          .addCustomTuning(
            const Tuning(id: 'test', name: 'Test', notes: ['E2']),
            scope: TunerPresetScope.account,
          )
          .then((_) => saved = true),
    );
    await tester.pump(const Duration(seconds: 11));
    expect(saved, isTrue);

    var deleted = false;
    unawaited(notifier.removeCustomTuning('test').then((_) => deleted = true));
    await tester.pump(const Duration(seconds: 11));
    expect(deleted, isTrue);
    expect(container.read(tunerProvider).customTunings, isEmpty);

    container.dispose();
    await tester.pumpAndSettle();
  });

  group('Preset write authority', () {
    late _Presets repository;
    late _Identity identity;
    late MockFirebaseAuth auth;
    late MockUser user;
    late ProviderContainer container;
    late TunerNotifier notifier;
    late StreamController<List<Band>> bands;
    final authorized = AsyncValue<AppUser?>.data(
      AppUser(uid: 'u1', createdAt: DateTime(2026)),
    );
    const tuning = Tuning(id: 'custom', name: 'Custom', notes: ['E2']);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      repository = _Presets();
      identity = _Identity(authorized);
      auth = MockFirebaseAuth();
      user = MockUser();
      when(user.uid).thenReturn('u1');
      when(auth.currentUser).thenReturn(user);
      bands = StreamController<List<Band>>();
      container = ProviderContainer(
        overrides: [
          firebaseAuthProvider.overrideWithValue(auth),
          appUserProvider.overrideWith(() => identity),
          bandsProvider.overrideWith((ref) => bands.stream),
          tunerProvider.overrideWith(
            () => TunerNotifier(presetRepository: repository),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await bands.close();
      });
      // Subscribe before feeding the stream; use real permission providers.
      container.listen(bandsProvider, (_, _) {});
      container.read(appUserProvider);
      notifier = container.read(tunerProvider.notifier);
      await _loaded(container);
    });

    for (final denied in [
      'demo',
      'signed out',
      'mismatch',
      'loading',
      'error',
      'cached loading',
      'cached error',
    ]) {
      test(
        '$denied blocks all synced saves but permits local save/delete',
        () async {
          switch (denied) {
            case 'demo':
              identity.change(
                AsyncValue.data(
                  AppUser(
                    uid: 'u1',
                    accessRole: 'demo',
                    createdAt: DateTime(2026),
                  ),
                ),
              );
            case 'signed out':
              when(auth.currentUser).thenReturn(null);
            case 'mismatch':
              when(user.uid).thenReturn('other');
            case 'loading':
              identity.change(const AsyncValue.loading());
            case 'error':
              identity.change(
                AsyncValue.error(StateError('offline'), StackTrace.current),
              );
            case 'cached loading':
              identity.change(
                // ignore: invalid_use_of_internal_member
                const AsyncValue<AppUser?>.loading().copyWithPrevious(
                  authorized,
                ),
              );
            case 'cached error':
              identity.change(
                AsyncValue<AppUser?>.error(
                  StateError('offline'),
                  StackTrace.current,
                  // ignore: invalid_use_of_internal_member
                ).copyWithPrevious(authorized),
              );
          }
          for (final scope in [
            TunerPresetScope.account,
            TunerPresetScope.band,
            TunerPresetScope.song,
          ]) {
            await expectLater(
              notifier.addCustomTuning(
                tuning,
                scope: scope,
                bandId: 'b1',
                songId: 's1',
              ),
              throwsStateError,
            );
          }
          expect(repository.saved, isEmpty);
          expect(container.read(tunerProvider).customTunings, isEmpty);
          await notifier.addCustomTuning(tuning);
          expect(repository.saved.single.scope, TunerPresetScope.local);
          await notifier.removeCustomTuning(tuning.id);
          expect(repository.deleted.single.scope, TunerPresetScope.local);
          expect(container.read(tunerProvider).customTunings, isEmpty);
        },
      );
    }

    for (final scope in [
      TunerPresetScope.account,
      TunerPresetScope.song,
      TunerPresetScope.band,
    ]) {
      test(
        '$scope authorized save/delete and failure preserve state',
        () async {
          bands.add([
            Band(
              id: 'b1',
              name: 'Band',
              createdBy: 'owner',
              createdAt: DateTime(2026),
              adminUids: ['u1'],
            ),
          ]);
          await Future<void>.delayed(Duration.zero);
          final bandId = scope == TunerPresetScope.band ? 'b1' : null;
          Future<void> save() => notifier.addCustomTuning(
            tuning,
            scope: scope,
            bandId: bandId,
            songId: 's1',
          );
          repository.fail = true;
          await expectLater(save(), throwsStateError);
          expect(container.read(tunerProvider).customTunings, isEmpty);
          repository.fail = false;
          await save();
          expect(repository.saved.single.ownerId, 'u1');
          expect(repository.saved.single.bandId, bandId);
          expect(
            container.read(tunerProvider).customTuningScopes[tuning.id],
            scope,
          );
          repository.fail = true;
          await expectLater(
            notifier.removeCustomTuning(tuning.id),
            throwsStateError,
          );
          expect(
            container.read(tunerProvider).customTunings.single.id,
            tuning.id,
          );
          repository.fail = false;
          await notifier.removeCustomTuning(tuning.id);
          expect(repository.deleted.single.id, tuning.id);
          expect(container.read(tunerProvider).customTunings, isEmpty);
        },
      );
    }

    TunerPreset synced(TunerPresetScope scope) => TunerPreset(
      id: tuning.id,
      name: tuning.name,
      instrumentType: InstrumentType.custom,
      tuningNotes: [],
      scope: scope,
      ownerId: 'u1',
      songId: scope == TunerPresetScope.song ? 's1' : null,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

    test('a tuning whose question failed stays in the list', () async {
      repository.loaded = [synced(TunerPresetScope.song)];
      await notifier.loadContextPresets(songId: 's1');

      repository
        ..loaded = []
        ..failed = {TunerPresetScope.song};
      await notifier.loadContextPresets(songId: 's1');

      expect(container.read(tunerProvider).customTunings.single.id, tuning.id);
    });

    test('deleting the chosen tuning falls back to the standard one', () async {
      await _loaded(container);
      await notifier.addCustomTuning(tuning);
      notifier.selectTuning(tuning);

      await notifier.removeCustomTuning(tuning.id);

      expect(container.read(tunerProvider).selectedTuning?.id, 'standard');
    });

    test('a song linked to the removed sitar tuning still finds it', () async {
      await _loaded(container);

      expect(notifier.selectPresetById('sitar:standard_sitar'), isTrue);
      expect(container.read(tunerProvider).selectedInstrument?.id, 'sitar');
    });

    test(
      'band authority uses live arrays and rejects retained loading/error',
      () async {
        for (final scope in [TunerPresetScope.band, TunerPresetScope.song]) {
          await expectLater(
            notifier.addCustomTuning(
              tuning,
              scope: scope,
              bandId: 'b1',
              songId: 's1',
            ),
            throwsStateError,
          );
        }
        bands.add([
          Band(
            id: 'b1',
            name: 'Band',
            createdBy: 'owner',
            createdAt: DateTime(2026),
            editorUids: ['u1'],
          ),
        ]);
        await Future<void>.delayed(Duration.zero);
        await notifier.addCustomTuning(
          tuning,
          scope: TunerPresetScope.song,
          bandId: 'b1',
          songId: 's1',
        );
        expect(repository.saved.single.bandId, 'b1');
        bands.addError(StateError('offline'));
        await Future<void>.delayed(Duration.zero);
        await expectLater(
          notifier.removeCustomTuning(tuning.id),
          throwsStateError,
        );
        bands.add([
          Band(
            id: 'b1',
            name: 'Band',
            createdBy: 'owner',
            createdAt: DateTime(2026),
          ),
        ]);
        await Future<void>.delayed(Duration.zero);
        await expectLater(
          notifier.removeCustomTuning(tuning.id),
          throwsStateError,
        );
        await expectLater(notifier.addCustomTuning(tuning), throwsStateError);
        expect(repository.deleted, isEmpty);
        expect(repository.saved, hasLength(1));
        expect(
          container.read(tunerProvider).customTunings.single.id,
          tuning.id,
        );
      },
    );

    test('loaded personal preset cannot be deleted or overwritten by another owner', () async {
      repository.loaded = [
        TunerPreset(
          id: tuning.id,
          name: tuning.name,
          instrumentType: InstrumentType.custom,
          tuningNotes: [],
          scope: TunerPresetScope.account,
          ownerId: 'other',
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
      ];
      await notifier.loadContextPresets();
      await expectLater(
        notifier.removeCustomTuning(tuning.id),
        throwsStateError,
      );
      await expectLater(
        notifier.addCustomTuning(tuning, scope: TunerPresetScope.account),
        throwsStateError,
      );
      expect(repository.saved, isEmpty);
      expect(repository.deleted, isEmpty);
      expect(container.read(tunerProvider).customTunings.single.id, tuning.id);
    });

    TunerPreset preset(
      String id, {
      TunerPresetScope scope = TunerPresetScope.account,
      String? bandId,
    }) => TunerPreset(
      id: id,
      name: id,
      instrumentType: InstrumentType.custom,
      tuningNotes: const [],
      scope: scope,
      ownerId: 'u1',
      bandId: bandId,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    List<String> tuningIds() => [
      for (final tuning in container.read(tunerProvider).customTunings)
        tuning.id,
    ];

    for (final next in ['other', null]) {
      test(
        'tunings of the last account are gone for ${next ?? 'nobody'}',
        () async {
          container.listen(tunerProvider, (_, _) {});
          await notifier.addCustomTuning(tuning);
          repository.loaded = [preset('mine')];
          await notifier.loadContextPresets();
          expect(notifier.selectPresetById('mine'), isTrue);

          repository.loaded = next == null ? [] : [preset('theirs')];
          identity.change(
            AsyncValue.data(
              next == null
                  ? null
                  : AppUser(uid: next, createdAt: DateTime(2026)),
            ),
          );
          await pumpEventQueue();

          final state = container.read(tunerProvider);
          expect(tuningIds(), [tuning.id, if (next != null) 'theirs']);
          expect(state.customTuningScopes.keys, isNot(contains('mine')));
          expect(
            state.selectedTuning?.id,
            state.selectedInstrument!.defaultTuning.id,
          );
        },
      );
    }

    test('an answer for the last account is dropped after a switch', () async {
      container.listen(tunerProvider, (_, _) {});
      final answer = repository.loading = Completer<void>();
      repository.loaded = [preset('mine')];
      final load = notifier.loadContextPresets();
      repository
        ..loading = null
        ..loaded = [];
      identity.change(const AsyncValue.data(null));
      await pumpEventQueue();
      answer.complete();
      await load;
      expect(tuningIds(), isEmpty);
    });

    test('a tuning deleted on another phone leaves the list', () async {
      await notifier.addCustomTuning(tuning);
      repository.loaded = [
        preset('account'),
        preset('band', scope: TunerPresetScope.band, bandId: 'b1'),
      ];
      await notifier.loadContextPresets(bandId: 'b1');
      expect(tuningIds(), [tuning.id, 'account', 'band']);

      repository.loaded = [];
      await notifier.loadContextPresets();
      expect(tuningIds(), [tuning.id, 'band'], reason: 'band was not asked');
      await notifier.loadContextPresets(bandId: 'b1');
      expect(tuningIds(), [tuning.id]);
    });

    test('account change during save does not publish stale success', () async {
      repository.pending = Completer<void>();
      final save = notifier.addCustomTuning(
        tuning,
        scope: TunerPresetScope.account,
      );
      final assertion = expectLater(save, throwsStateError);
      when(user.uid).thenReturn('other');
      identity.change(
        AsyncValue.data(AppUser(uid: 'other', createdAt: DateTime(2026))),
      );
      repository.pending!.complete();
      await assertion;
      expect(container.read(tunerProvider).customTunings, isEmpty);
    });
  });

  group('TunerProvider', () {
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      container = ProviderContainer();
      addTearDown(container.dispose);
    });

    group('Tuner State Initialization', () {
      test('tunerProvider initializes with default state', () {
        final state = container.read(tunerProvider);
        expect(state, isNotNull);
        expect(state.mode, TunerMode.listen);
        expect(state.frequency, 440.0);
        expect(state.note, 'A4');
        expect(state.cents, 0);
        expect(state.isPlaying, isFalse);
        expect(state.isListening, isFalse);
        expect(state.volume, 0.5);
      });

      test('TunerState.initial creates correct default state', () {
        final state = TunerState.initial();
        expect(state.mode, TunerMode.listen);
        expect(state.frequency, 440.0);
        expect(state.note, 'A4');
        expect(state.cents, 0);
        expect(state.isPlaying, isFalse);
        expect(state.isListening, isFalse);
        expect(state.volume, 0.5);
      });

      test('TunerState copyWith creates new instance', () {
        const originalState = TunerState();
        final newState = originalState.copyWith(frequency: 880);

        expect(originalState.frequency, 440.0);
        expect(newState.frequency, 880.0);
        expect(newState.mode, originalState.mode);
      });

      test('TunerState copyWith preserves unchanged values', () {
        const originalState = TunerState();
        final newState = originalState.copyWith(frequency: 880);

        expect(newState.mode, originalState.mode);
        expect(newState.note, originalState.note);
        expect(newState.volume, originalState.volume);
      });

      test('TunerState toString returns formatted string', () {
        const state = TunerState();
        final str = state.toString();
        expect(str, contains('TunerState'));
        expect(str, contains('frequency'));
      });
    });

    group('Mute trap', () {
      test('startPlaying restores audible volume when muted', () async {
        final notifier = container.read(tunerProvider.notifier);
        await notifier.setMode(TunerMode.generate);
        notifier.setVolume(0);
        expect(container.read(tunerProvider).volume, 0);

        await notifier.startPlaying();
        expect(container.read(tunerProvider).volume, 0.5);
      });
    });

    group('Transposition', () {
      test('defaults to concert pitch (0 semitones)', () {
        expect(container.read(tunerProvider).transpositionSemitones, 0);
      });

      test('setTransposition updates state and clamps to 0-11', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.setTransposition(9);
        expect(container.read(tunerProvider).transpositionSemitones, 9);
        notifier.setTransposition(-3);
        expect(container.read(tunerProvider).transpositionSemitones, 0);
        notifier.setTransposition(15);
        expect(container.read(tunerProvider).transpositionSemitones, 11);
      });
    });

    group('Tuner Notifier Methods', () {
      test('notifier is accessible', () {
        final notifier = container.read(tunerProvider.notifier);
        expect(notifier, isNotNull);
      });

      test('setMode switches to generate mode', () async {
        final notifier = container.read(tunerProvider.notifier);
        await notifier.setMode(TunerMode.generate);

        final state = container.read(tunerProvider);
        expect(state.mode, TunerMode.generate);
      });

      test('setMode switches to listen mode', () async {
        final notifier = container.read(tunerProvider.notifier);
        await notifier.setMode(TunerMode.generate);
        await notifier.setMode(TunerMode.listen);

        final state = container.read(tunerProvider);
        expect(state.mode, TunerMode.listen);
      });

      test('setMode same mode does nothing', () async {
        final notifier = container.read(tunerProvider.notifier);
        final initialState = container.read(tunerProvider);

        await notifier.setMode(TunerMode.listen);

        final state = container.read(tunerProvider);
        expect(state.mode, initialState.mode);
      });

      test('updateFrequency updates frequency', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.updateFrequency(880);

        final state = container.read(tunerProvider);
        expect(state.frequency, 880.0);
      });

      test('updateFrequency clamps to minimum 20 Hz', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.updateFrequency(10);

        final state = container.read(tunerProvider);
        expect(state.frequency, 20.0);
      });

      test('updateFrequency clamps to maximum 2000 Hz', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.updateFrequency(3000);

        final state = container.read(tunerProvider);
        expect(state.frequency, 2000.0);
      });

      test('setFrequency updates frequency', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.setFrequency(523.25);

        final state = container.read(tunerProvider);
        expect(state.frequency, 523.25);
      });

      test('setVolume updates volume', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.setVolume(0.8);

        final state = container.read(tunerProvider);
        expect(state.volume, 0.8);
      });

      test('calculateCents returns correct deviation', () {
        final notifier = container.read(tunerProvider.notifier);

        // A4 = 440 Hz should be 0 cents
        final cents = notifier.calculateCents(440);
        expect(cents, 0);
      });

      test('calculateCents clamps to -50 to 50', () {
        final notifier = container.read(tunerProvider.notifier);

        // Very high frequency should clamp to 50
        final cents = notifier.calculateCents(10000);
        expect(cents, inInclusiveRange(-50, 50));
      });
    });

    group('Derived Providers', () {
      test('tunerCentsProvider returns current cents', () {
        final cents = container.read(tunerCentsProvider);
        expect(cents, 0);
      });
    });

    group('NoteData Class', () {
      test('NoteData creates correct instance', () {
        const noteData = NoteData(note: 'A', octave: 4, frequency: 440);

        expect(noteData.note, 'A');
        expect(noteData.octave, 4);
        expect(noteData.frequency, 440.0);
      });

      test('NoteData displayName formats correctly', () {
        const noteData = NoteData(note: 'C', octave: 4, frequency: 261.63);

        expect(noteData.displayName, 'C4');
      });

      test('NoteData toString returns displayName', () {
        const noteData = NoteData(note: 'E', octave: 5, frequency: 659.25);

        expect(noteData.toString(), 'E5');
      });
    });

    group('TunerMode Enum', () {
      test('TunerMode has generate value', () {
        expect(TunerMode.generate, isNotNull);
      });

      test('TunerMode has listen value', () {
        expect(TunerMode.listen, isNotNull);
      });
    });

    group('Dispose Verification', () {
      test('ProviderContainer dispose cleans up resources', () {
        final localContainer = ProviderContainer();
        localContainer.read(tunerProvider);
        expect(localContainer.dispose, returnsNormally);
      });
    });

    group('State Transitions', () {
      test('frequency change updates note', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.updateFrequency(523.25); // C5

        final state = container.read(tunerProvider);
        expect(state.frequency, 523.25);
        expect(state.note, 'C5');
      });

      test('multiple frequency updates work correctly', () {
        final notifier = container.read(tunerProvider.notifier);

        notifier.updateFrequency(440);
        expect(container.read(tunerProvider).frequency, 440.0);

        notifier.updateFrequency(880);
        expect(container.read(tunerProvider).frequency, 880.0);

        notifier.updateFrequency(261.63);
        expect(container.read(tunerProvider).frequency, 261.63);
      });

      test('volume updates work correctly', () {
        final notifier = container.read(tunerProvider.notifier);

        notifier.setVolume(0.2);
        expect(container.read(tunerProvider).volume, 0.2);

        notifier.setVolume(0.9);
        expect(container.read(tunerProvider).volume, 0.9);
      });
    });

    group('Edge Cases', () {
      test('updateFrequency with exactly 20 Hz', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.updateFrequency(20);

        final state = container.read(tunerProvider);
        expect(state.frequency, 20.0);
      });

      test('updateFrequency with exactly 2000 Hz', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.updateFrequency(2000);

        final state = container.read(tunerProvider);
        expect(state.frequency, 2000.0);
      });

      test('setVolume with 0.0', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.setVolume(0);

        final state = container.read(tunerProvider);
        expect(state.volume, 0.0);
      });

      test('setVolume with 1.0', () {
        final notifier = container.read(tunerProvider.notifier);
        notifier.setVolume(1);

        final state = container.read(tunerProvider);
        expect(state.volume, 1.0);
      });

      test('calculateCents with standard frequencies', () {
        final notifier = container.read(tunerProvider.notifier);

        // Test various standard frequencies
        expect(notifier.calculateCents(440), inInclusiveRange(-50, 50));
        expect(notifier.calculateCents(261.63), inInclusiveRange(-50, 50));
        expect(notifier.calculateCents(523.25), inInclusiveRange(-50, 50));
      });
    });
  });
}
