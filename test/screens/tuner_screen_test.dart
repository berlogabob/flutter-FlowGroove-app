import 'dart:async';
import 'dart:typed_data';

import 'package:flowgroove/models/instrument.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/tuner_launch_context.dart';
import 'package:flowgroove/models/tuner_preset.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/repositories/tuner_preset_repository.dart';
import 'package:flowgroove/screens/tuner_screen.dart';
import 'package:flowgroove/services/audio/pitch_detector.dart';
import 'package:flowgroove/widgets/tuner/transport_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mocks.dart';

class _Tuner extends TunerNotifier {
  @override
  TunerState build() => const TunerState(
    selectedTuning: Tuning(id: 'standard', name: 'Standard', notes: ['E2']),
  );

  void selectLocal() {
    state = state.copyWith(
      customTuningScopes: {'standard': TunerPresetScope.local},
    );
  }

  @override
  Future<void> loadContextPresets({String? bandId, String? songId}) async {}

  @override
  Future<void> stopAll() async {}
}

class _Microphone implements AudioInput {
  final question = Completer<TunerPermissionState>();
  bool asked = false;

  @override
  bool isRecording = false;
  @override
  int get sampleRate => 44100;
  @override
  Future<TunerPermissionState> permissionStatus() async => question.isCompleted
      ? TunerPermissionState.granted
      : TunerPermissionState.denied;
  @override
  Future<TunerPermissionState> requestPermission() {
    asked = true;
    return question.future;
  }

  @override
  Future<Stream<Uint8List>> start() async {
    isRecording = true;
    return StreamController<Uint8List>().stream;
  }

  @override
  Future<void> stop() async => isRecording = false;
  @override
  Future<void> dispose() => stop();
}

class _Identity extends AppUserNotifier {
  @override
  AsyncValue<AppUser?> build() => _user('u1');

  AsyncValue<AppUser?> _user(String uid) =>
      AsyncValue.data(AppUser(uid: uid, createdAt: DateTime(2026)));

  void change(String uid) => state = _user(uid);
}

class _Presets extends TunerPresetRepository {
  String owner = 'u1';

  @override
  Future<List<TunerPreset>> loadSynced({
    String? bandId,
    String? songId,
    void Function(TunerPresetScope scope)? onFailed,
  }) async => [
    TunerPreset(
      id: owner,
      name: owner,
      instrumentType: InstrumentType.custom,
      tuningNotes: const [],
      scope: TunerPresetScope.account,
      ownerId: owner,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ];
}

void main() {
  for (final leave in [true, false]) {
    testWidgets(
      leave
          ? 'leaving during the permission question keeps the microphone off'
          : 'listening starts after the permission question is answered',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final microphone = _Microphone();
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tunerProvider.overrideWith(
                () => TunerNotifier(
                  pitchDetector: PitchDetector(audioInput: microphone),
                ),
              ),
            ],
            child: MaterialApp(navigatorKey: navigator, home: const SizedBox()),
          ),
        );
        unawaited(
          navigator.currentState!.push(
            MaterialPageRoute<void>(builder: (_) => const TunerScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(TransportBar),
                matching: find.byIcon(Icons.mic),
              )
              .last,
        );
        await tester.pump();
        expect(microphone.asked, isTrue);
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        if (leave) {
          navigator.currentState!.pop();
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(find.byType(TunerScreen), findsNothing);
        }
        microphone.question.complete(TunerPermissionState.granted);
        await tester.pump();
        await tester.pump();
        expect(microphone.isRecording, !leave);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.runAsync(pumpEventQueue);
        expect(microphone.isRecording, isFalse);
      },
    );
  }

  testWidgets('an account switch away from the tuner is safe on return', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final identity = _Identity();
    final repository = _Presets();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUserProvider.overrideWith(() => identity),
          tunerProvider.overrideWith(
            () => TunerNotifier(presetRepository: repository),
          ),
        ],
        child: MaterialApp(navigatorKey: navigator, home: const SizedBox()),
      ),
    );
    Future<TunerState> open() async {
      unawaited(
        navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const TunerScreen()),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TunerScreen)),
      );
      await container.read(tunerProvider.notifier).loadContextPresets();
      return container.read(tunerProvider);
    }

    expect((await open()).customTunings.single.id, 'u1');
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    identity.change('u2');
    repository.owner = 'u2';
    await tester.pumpAndSettle();

    expect((await open()).customTunings.single.id, 'u2');
    expect(tester.takeException(), isNull);
  });

  for (final scenario in ['viewer', 'demo', 'editor']) {
    testWidgets('$scenario preset linking follows permissions', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tunerProvider.overrideWith(_Tuner.new),
            isDemoUserProvider.overrideWith((ref) => scenario == 'demo'),
            canEditBandProvider.overrideWith(
              (ref, bandId) => scenario != 'viewer',
            ),
          ],
          child: MaterialApp(
            home: TunerScreen(
              launchContext: TunerLaunchContext(
                song: MockDataHelper.createMockSong(),
                bandId: 'band',
                saveSong: (_) async {
                  calls++;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = find.text('Use for song');
      expect(action, scenario == 'editor' ? findsOneWidget : findsNothing);
      if (scenario == 'editor') {
        await tester.tap(action);
        await tester.pumpAndSettle();
      }
      expect(calls, scenario == 'editor' ? 1 : 0);
    });
  }
  for (final item in [false, true]) {
    testWidgets('failed ${item ? 'item' : 'song'} linking allows safe retry', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var calls = 0;
      var fail = true;
      final song = MockDataHelper.createMockSong();
      final now = DateTime.utc(2026);
      final setlist = Setlist(
        id: 'list',
        bandId: 'band',
        name: 'Show',
        items: [SetlistItem(id: 'item', songId: song.id)],
        createdAt: now,
        updatedAt: now,
      );
      final notifier = _Tuner();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tunerProvider.overrideWith(() => notifier),
            isDemoUserProvider.overrideWith((ref) => false),
            canEditBandProvider.overrideWith((ref, bandId) => true),
          ],
          child: MaterialApp(
            home: TunerScreen(
              launchContext: TunerLaunchContext(
                song: song,
                setlist: item ? setlist : null,
                setlistItemId: item ? 'item' : null,
                saveSong: item
                    ? null
                    : (value) async {
                        calls++;
                        expect(value.id, song.id);
                        expect(value.defaultTuningPresetId, 'standard');
                        if (fail) throw StateError('private backend detail');
                      },
                saveSetlist: !item
                    ? null
                    : (value) async {
                        calls++;
                        expect(value.id, 'list');
                        expect(value.tuningPresetIdForItem('item'), 'standard');
                        if (fail) throw StateError('private backend detail');
                      },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final action = find.text(item ? 'Use for item' : 'Use for song');
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(tester.takeException(), isNull);
      expect(find.text('Tuning preset linked.'), findsNothing);
      expect(find.textContaining('private backend detail'), findsNothing);
      expect(
        find.text('Could not link tuning preset. Please try again.'),
        findsOneWidget,
      );
      fail = false;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('Tuning preset linked.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      notifier.selectLocal();
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(
        find.text('Save this custom preset to your account before linking it.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
