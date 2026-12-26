import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/providers/wakelock_provider.dart';
import 'package:flowgroove/repositories/live_session_repository.dart';
import 'package:flowgroove/services/audio/wall_clock_scheduler.dart';
import 'package:flowgroove/services/server_clock.dart';
import 'package:flowgroove/utils/live_clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_stopwatch.dart';
import '../helpers/metronome_test_runtime.dart';
import '../providers/auth_provider_test.mocks.dart';
import '../providers/live_host_controller_test.dart' show FakeBackingTransport;

/// One phone: its own clock, wrong by [wrongMs] and running [ppm] off, and
/// the times (real ms) at which its click sounded.
class _Phone extends FakeMetronomeAudioClient {
  _Phone(this.tester, {required this.wrongMs, required this.ppm});

  final WidgetTester tester;
  final int wrongMs;
  final int ppm;
  final clicks = <double>[];

  int get _real => tester.binding.clock.now().microsecondsSinceEpoch;
  late final int _began = _real;
  int micros() => _real + wrongMs * 1000 + (_real - _began) * ppm ~/ 1000000;

  late final clock = ServerClock(
    now: () => micros() ~/ 1000,
    fetchServerMs: () async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final ms = _real ~/ 1000;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return ms;
    },
  );
  late final engine = FlutterMetronomePlaybackClient(
    audioClient: this,
    hapticsClient: FakeMetronomeHapticsClient(),
    scheduler: WallClockScheduler(stopwatch: FakeStopwatch(micros)),
  );

  @override
  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  }) async => clicks.add(_real / 1000);
}

class _Follower extends _Phone {
  _Follower(super.tester, {required super.wrongMs, required super.ppm});

  bool online = true;
  bool _started = false;
  late final beat = LiveBeat(
    nowMs: () => clock.serverNow(clock.offset ?? 0),
    play: (beat) {
      final config = MetronomePlaybackConfig.fromState(
        MetronomeState.initial(),
        beat: beat,
      );
      if (_started) {
        engine.update(config);
      } else {
        _started = true;
        engine.start(config, onTick: (_) {});
      }
    },
  );

  void hear(LiveTransport? t) {
    if (t != null && t.playing) beat.follow(t);
  }
}

/// The session on the server; every change takes 120 ms to a follower.
class _Server extends Fake implements LiveSessionRepository {
  final followers = <_Follower>[];
  final written = <LiveTransport>[];
  LiveTransport? now;

  /// Set while the host has no network: its writes wait.
  Future<void>? hostOffline;

  Future<void> _put(LiveTransport t) async {
    written.add(t);
    if (hostOffline case final offline?) await offline;
    // Through JSON, as between two phones.
    now = LiveTransport.fromJson(t.toJson());
    for (final follower in followers) {
      Future<void>.delayed(const Duration(milliseconds: 120), () {
        if (follower.online) follower.hear(now);
      });
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  @override
  Future<String> create({
    required String hostUid,
    required LiveSong song,
    required LiveTransport transport,
    LiveSetlist? setlist,
    String hostName = '',
    String? bandId,
  }) async {
    now = transport;
    return 's';
  }

  @override
  Future<void> updateTransport(String id, LiveTransport t) => _put(t);
  @override
  Future<void> heartbeat(String id) async {}
  @override
  Future<void> end(String id) async {}
}

void main() {
  late _Server server;
  late _Phone host;
  late ProviderContainer container;
  late FakeBackingTransport backing;
  late MetronomeNotifier metronome;

  Future<void> goLive(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    // Notifications are allowed.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (_) async => 1,
    );
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    server = _Server();
    host = _Phone(tester, wrongMs: -15, ppm: 30);
    backing = FakeBackingTransport();
    container = ProviderContainer(
      overrides: [
        metronomeAudioClientProvider.overrideWithValue(host),
        metronomeHapticsProvider.overrideWithValue(
          FakeMetronomeHapticsClient(),
        ),
        wakelockProvider.overrideWithValue(FakeWakelockController()),
        metronomePlaybackClientProvider.overrideWithValue(host.engine),
        firebaseAuthProvider.overrideWithValue(auth),
        liveSessionRepositoryProvider.overrideWithValue(server),
        serverClockProvider.overrideWithValue(host.clock),
        backingTransportProvider.overrideWith(() => backing),
      ],
    );
    metronome = container.read(metronomeProvider.notifier);
    final started = container
        .read(liveHostControllerProvider.notifier)
        .start(liveJamSong(container.read(metronomeProvider)));
    await tester.pump(const Duration(seconds: 1));
    await started;
  }

  Future<_Follower> join(
    WidgetTester tester, {
    required int wrongMs,
    required int ppm,
  }) async {
    final follower = _Follower(tester, wrongMs: wrongMs, ppm: ppm);
    follower.clock.addListener(() {});
    server.followers.add(follower);
    await tester.pump(const Duration(seconds: 1));
    follower.hear(server.now);
    return follower;
  }

  Future<void> finish(WidgetTester tester) async {
    for (final follower in server.followers) {
      follower.beat.stop();
      follower.engine.dispose();
      follower.clock.dispose();
    }
    container.dispose();
    await tester.pump(const Duration(seconds: 1));
  }

  double real(WidgetTester tester) =>
      tester.binding.clock.now().microsecondsSinceEpoch / 1000;

  /// Every click of one phone has exactly one partner on the other, under
  /// 5 ms away: none too many, none missing.
  void expectTogether(
    _Phone a,
    _Phone b, {
    required double from,
    required double to,
  }) {
    for (final (one, other) in [(a, b), (b, a)]) {
      final clicks = one.clicks.where((ms) => ms > from + 50 && ms < to - 50);
      expect(clicks, isNotEmpty);
      for (final click in clicks) {
        final near = other.clicks.where((ms) => (ms - click).abs() < 150);
        expect(near, hasLength(1), reason: 'at ${click - from} ms');
        expect((near.single - click).abs(), lessThan(5));
      }
    }
  }

  testWidgets(
    'the host and three followers click together through every change',
    (tester) async {
      await goLive(tester);
      final first = await join(tester, wrongMs: 15, ppm: -30);
      final second = await join(tester, wrongMs: -12, ppm: 25);

      metronome.start();
      await tester.pump(const Duration(seconds: 1));
      final begun = real(tester);
      await tester.pump(const Duration(seconds: 6));

      // In the middle of a bar: 169.6 as in the song, not 170.
      metronome.setSongGridBpm(169.6);
      await tester.pump(const Duration(seconds: 8));
      metronome.setAccentBeats(3);
      await tester.pump(const Duration(seconds: 8));
      expect(server.now!.bpm, 169.6);

      // The pad jumps to another section: other bars, the same beat.
      backing.setBar(16);
      await tester.pump(const Duration(seconds: 4));
      expect(server.now!.anchorBar, 16);

      final third = await join(tester, wrongMs: 9, ppm: 10);
      await tester.pump(const Duration(seconds: 1));
      final joined = real(tester);
      await tester.pump(const Duration(seconds: 60));

      second.online = false;
      await tester.pump(const Duration(seconds: 15));
      backing.setBar(0);
      await tester.pump(const Duration(seconds: 15));
      second
        ..online = true
        ..hear(server.now);
      await tester.pump(const Duration(seconds: 5));

      final end = real(tester);
      expectTogether(host, first, from: begun, to: end);
      expectTogether(host, second, from: begun, to: end);
      expectTogether(host, third, from: joined, to: end);

      // The new tempo began on a bar line: 12 clicks and more at 500 ms, a
      // whole number of bars, before the first shorter gap.
      final all = host.clicks;
      var old = 0;
      while (all[old + 1] - all[old] > 450) {
        old++;
      }
      expect(old % 4, 0);
      await finish(tester);
    },
  );

  testWidgets(
    'a host without network plays on and then sends only the newest',
    (tester) async {
      await goLive(tester);
      final follower = await join(tester, wrongMs: 15, ppm: -30);
      metronome.start();
      await tester.pump(const Duration(seconds: 6));

      server.hostOffline = Future<void>.delayed(const Duration(seconds: 30));
      final before = server.written.length;
      for (final bpm in [100, 110, 90, 140]) {
        metronome.setBpm(bpm);
        await tester.pump(const Duration(seconds: 6));
      }
      expect(server.written, hasLength(before + 1));
      server.hostOffline = null;
      await tester.pump(const Duration(seconds: 7));
      expect(server.written, hasLength(before + 2));
      expect(server.now!.bpm, 140);

      // Two bars later both play the same again.
      await tester.pump(const Duration(milliseconds: 3500));
      final from = real(tester);
      await tester.pump(const Duration(seconds: 10));
      expectTogether(host, follower, from: from, to: real(tester));
      await finish(tester);
    },
  );

  testWidgets('bars are counted without a backing track', (tester) async {
    await goLive(tester);
    metronome.start();
    await tester.pump(const Duration(milliseconds: 9100));
    metronome.setBpm(60);
    await tester.pump(const Duration(milliseconds: 200));
    final t = server.now!;
    // Four bars of two seconds are over; the change waits for the sixth.
    expect(t.anchorBar, 5);
    final nowMs = tester.binding.clock.now().millisecondsSinceEpoch;
    expect(livePosition(t, nowMs).bar, 4);
    expect(livePosition(t, t.anchorServerMs + 4000).bar, 6);
    await finish(tester);
  });
}
