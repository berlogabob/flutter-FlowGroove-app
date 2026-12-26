import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/data/metronome_provider.dart';
import '../../providers/metronome_runtime_providers.dart';
import '../../providers/output_delay_provider.dart';
import '../../services/audio/engine/latency_calibration.dart';
import '../../theme/mono_pulse_theme.dart';
import '../app_sheet.dart';
import '../custom_button.dart';

/// The delay test and slider for the current sound output.
Future<void> showDelaySheet(BuildContext context) =>
    showAppSheet<void>(context: context, builder: (_) => const DelaySheet());

enum _Click { off, test, compare }

class DelaySheet extends ConsumerStatefulWidget {
  const DelaySheet({super.key, this.now});

  /// Milliseconds on a steady clock; a test passes its own.
  final int Function()? now;

  @override
  ConsumerState<DelaySheet> createState() => _DelaySheetState();
}

class _DelaySheetState extends ConsumerState<DelaySheet> {
  static const _testTime = Duration(seconds: 30);

  // Kept: the sheet has to stop its click when it closes.
  late final _client = ref.read(metronomePlaybackClientProvider);
  final _watch = Stopwatch()..start();
  late final _now = widget.now ?? () => _watch.elapsedMilliseconds;

  _Click _click = _Click.off;
  Timer? _end;
  Timer? _flash;
  final _clicks = <int>[];
  final _taps = <int>[];
  bool _lit = false;
  bool _touched = false;
  String _message = 'Start the test, or move the slider.';

  @override
  void dispose() {
    _end?.cancel();
    _flash?.cancel();
    if (_click != _Click.off) unawaited(_client.stop());
    super.dispose();
  }

  /// One plain click a second: far enough apart to tell a late click from the
  /// next one. While testing it runs without a delay, which is what is
  /// measured, and without vibration, which would give the beat away.
  MetronomePlaybackConfig _config(_Click click) =>
      MetronomePlaybackConfig.fromState(
        ref
            .read(metronomeProvider)
            .copyWith(
              bpm: 60,
              accentBeats: 4,
              regularBeats: 1,
              beatModes: const [],
              countInBars: 0,
              hapticsEnabled: false,
              outputDelayMs: click == _Click.test
                  ? 0
                  : ref.read(outputDelayProvider).delayMs,
            ),
      );

  void _start(_Click click) {
    _clicks.clear();
    _taps.clear();
    setState(() {
      _click = click;
      _message = click == _Click.test
          ? 'Tap the button with every click you hear.'
          : 'Move the slider until the dot and the click match.';
    });
    if (click == _Click.test) _end = Timer(_testTime, _finish);
    unawaited(
      _client
          .start(_config(click), onTick: _onTick, onStopped: _onStopped)
          .catchError((Object _) => _onStopped(ClickStopReason.cannotStart)),
    );
  }

  void _stop(String message) {
    _end?.cancel();
    unawaited(_client.stop());
    setState(() {
      _click = _Click.off;
      _message = message;
    });
  }

  void _onTick(MetronomePlaybackTick _) {
    if (!mounted) return;
    if (_click == _Click.test) {
      _clicks.add(_now());
    } else if (_click == _Click.compare) {
      setState(() => _lit = true);
      _flash?.cancel();
      _flash = Timer(MonoPulseAnimation.durationShort, () {
        setState(() => _lit = false);
      });
    }
  }

  void _onStopped([ClickStopReason? reason]) {
    if (!mounted || _click == _Click.off) return;
    _stop(reason == null ? 'Stopped.' : 'The click stopped. Try again.');
  }

  void _finish() {
    final ms = measuredDelayMs(clicks: _clicks, taps: _taps);
    if (ms == null) {
      return _stop('The taps were too few or too uneven. Try again.');
    }
    unawaited(ref.read(outputDelayProvider.notifier).set(ms));
    _stop('Set to $ms ms. Play the click to check it.');
  }

  void _tap() {
    if (_click == _Click.test) _taps.add(_now());
  }

  @override
  Widget build(BuildContext context) {
    final (:output, :delayMs) = ref.watch(outputDelayProvider);
    final notifier = ref.read(outputDelayProvider.notifier);
    final busy = ref.watch(metronomeProvider.select((s) => s.isPlaying));
    ref.listen(metronomeProvider.select((s) => s.isPlaying), (_, playing) {
      // The metronome has taken the engine over; its click is not ours to stop.
      if (!playing || _click == _Click.off) return;
      _end?.cancel();
      setState(() => _click = _Click.off);
    });
    ref.listen(outputDelayProvider, (before, after) {
      if (_click == _Click.test && before?.output != after.output) {
        _stop('The sound output changed. Start the test again.');
      } else if (_click == _Click.compare) {
        unawaited(_client.update(_config(_Click.compare)));
      }
    });
    final testing = _click == _Click.test;
    final comparing = _click == _Click.compare;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(
          left: MonoPulseSpacing.lg,
          right: MonoPulseSpacing.lg,
          bottom: MonoPulseSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Sound delay',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            const Text(
              'Wireless headphones sound late. Listen and tap along for 30 '
              'seconds. The delay is kept for this output, on this device.',
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            if (notifier.isWeb)
              SegmentedButton<AudioRoute>(
                segments: [
                  for (final route in AudioRoute.values)
                    ButtonSegment(
                      value: route,
                      label: Text(_routeLabel(route)),
                    ),
                ],
                selected: {output.route},
                showSelectedIcon: false,
                onSelectionChanged: testing
                    ? null
                    : (picked) => unawaited(notifier.pick(picked.first)),
              )
            else
              Text(
                'Output: ${output.name.isEmpty ? _routeLabel(output.route) : output.name}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            const SizedBox(height: MonoPulseSpacing.lg),
            CustomButton(
              label: testing ? 'Stop the test' : 'Start the test',
              variant: ButtonVariant.outline,
              onPressed: busy || comparing
                  ? null
                  : testing
                  ? () => _stop('Test stopped. Nothing was changed.')
                  : () => _start(_Click.test),
            ),
            const SizedBox(height: MonoPulseSpacing.sm),
            // The finger going down is the tap; onPressed comes when it lifts,
            // and stands in for a keyboard or a screen reader.
            Listener(
              onPointerDown: (_) {
                _touched = true;
                _tap();
              },
              onPointerCancel: (_) => _touched = false,
              child: CustomButton(
                label: 'Tap here',
                size: ButtonSize.large,
                onPressed: testing
                    ? () {
                        if (!_touched) _tap();
                        _touched = false;
                      }
                    : null,
              ),
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            Semantics(
              liveRegion: true,
              child: Stack(
                children: [
                  // Keeps the place of a second line.
                  const ExcludeSemantics(child: Text('\n')),
                  Text(
                    busy
                        ? 'Stop the metronome to test. The slider works while it plays.'
                        : _message,
                    maxLines: 2,
                  ),
                ],
              ),
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            Text('$delayMs ms', textAlign: TextAlign.center),
            Slider(
              value: delayMs.toDouble(),
              max: LatencyCalibration.maxDelayMs.toDouble(),
              divisions: LatencyCalibration.maxDelayMs ~/ 5,
              semanticFormatterCallback: (ms) => '${ms.round()} ms',
              onChanged: testing
                  ? null
                  : (ms) => unawaited(notifier.set(ms.round())),
            ),
            Row(
              children: [
                ExcludeSemantics(
                  child: Icon(
                    Icons.circle,
                    color: _lit
                        ? MonoPulseColors.accentOrange
                        : context.mp.borderSubtle,
                  ),
                ),
                const SizedBox(width: MonoPulseSpacing.md),
                Expanded(
                  child: CustomButton(
                    label: comparing ? 'Stop the click' : 'Play the click',
                    variant: ButtonVariant.outline,
                    onPressed: busy || testing
                        ? null
                        : comparing
                        ? () => _stop('Start the test, or move the slider.')
                        : () => _start(_Click.compare),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _routeLabel(AudioRoute route) => switch (route) {
    AudioRoute.speaker => 'Speaker',
    AudioRoute.wired => 'Cable',
    AudioRoute.bluetooth => 'Bluetooth',
  };
}
