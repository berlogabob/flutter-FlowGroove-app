import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/widgets/metronome/metronome_keyboard_shortcuts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/metronome_test_runtime.dart';

void main() {
  Future<ProviderContainer> pump(WidgetTester tester) async {
    final runtime = MetronomeTestRuntime();
    final container = ProviderContainer(overrides: runtime.overrides);
    addTearDown(() async {
      container.dispose();
      await runtime.dispose();
    });
    container.read(metronomeProvider.notifier).setBpm(120);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                MetronomeKeyboardShortcuts(child: SizedBox()),
                TextField(),
              ],
            ),
          ),
        ),
      ),
    );
    return container;
  }

  testWidgets('arrows and +/- change the tempo, Shift steps by 5', (
    tester,
  ) async {
    final container = await pump(tester);
    int bpm() => container.read(metronomeProvider).bpm;

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(bpm(), 121);
    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    expect(bpm(), 120);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(bpm(), 125);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(bpm(), 124);
  });

  testWidgets('Space plays and pauses', (tester) async {
    final container = await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(container.read(metronomeProvider).isPlaying, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(container.read(metronomeProvider).isPlaying, isFalse);
  });

  testWidgets('keys are left to a focused text field', (tester) async {
    final container = await pump(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(container.read(metronomeProvider).isPlaying, isFalse);
    expect(container.read(metronomeProvider).bpm, 120);
  });

  testWidgets('a plus typed with Shift raises by 1', (tester) async {
    final container = await pump(tester);
    int bpm() => container.read(metronomeProvider).bpm;

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    expect(bpm(), 121);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadAdd);
    expect(bpm(), 122);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  });
}
