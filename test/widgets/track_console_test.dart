import 'package:flowgroove/models/midi_song.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/widgets/practice/track_console.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Transport extends BackingTransportNotifier {
  @override
  BackingTransportState build() => const BackingTransportState();
  @override
  void muteStem(String role, {bool mute = true}) {}
  @override
  void setStemVolume(String name, double volume) {}
}

const _bass = MidiTrackMeta(
  index: 0,
  name: 'Bass',
  channel: 0,
  program: 33,
  detectedRole: MidiRole.bass,
  noteCount: 1,
  minPitch: 40,
  maxPitch: 40,
  editedNotes: [0, 480, 40, 100],
);

void main() {
  late List<MidiTrackMeta> changed;
  late MidiTrackMeta edited;

  Future<void> pump(WidgetTester tester, MidiTrackMeta track) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [backingTransportProvider.overrideWith(_Transport.new)],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: TrackConsole(
                  tracks: [track],
                  onChanged: (tracks) => changed = tracks,
                  onProgramChanged: (_) {},
                  onEdit: (track) => edited = track,
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('another note in place of one reaches Edit and the mixer', (
    tester,
  ) async {
    await pump(tester, _bass);
    await pump(tester, _bass.copyWith(editedNotes: [480, 480, 43, 100]));

    await tester.tap(find.byTooltip('Edit notes of Bass'));
    expect(edited.editedNotes, [480, 480, 43, 100]);
    await tester.tap(find.byTooltip('Mute Bass'));
    expect(changed.single.mute, isTrue);
    expect(changed.single.editedNotes, [480, 480, 43, 100]);
  });

  testWidgets('new notes leave a volume change in progress alone', (
    tester,
  ) async {
    await pump(tester, _bass);
    final slider = find.byType(Slider);
    final drag = await tester.startGesture(tester.getCenter(slider));
    await drag.moveBy(const Offset(-60, 0));
    await tester.pump();
    final volume = tester.widget<Slider>(slider).value;
    expect(volume, lessThan(1));

    await pump(tester, _bass.copyWith(editedNotes: [480, 480, 43, 100]));
    expect(tester.widget<Slider>(slider).value, volume);
    await drag.up();
    await tester.pump();
    expect(changed.single.volume, volume);
    expect(changed.single.editedNotes, [480, 480, 43, 100]);
  });
}
