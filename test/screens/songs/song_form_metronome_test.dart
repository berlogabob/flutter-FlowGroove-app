import 'package:flowgroove/screens/songs/components/metronome_pattern_editor.dart';
import 'package:flowgroove/screens/songs/components/song_form.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the beat editor stays when the form is rebuilt', (tester) async {
    final text = TextEditingController();
    addTearDown(text.dispose);
    final formKey = GlobalKey<FormState>();
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return SongForm(
                  formKey: formKey,
                  titleController: text,
                  artistController: text,
                  originalBpmController: text,
                  ourBpmController: text,
                  notesController: text,
                  links: const [],
                  selectedTags: const [],
                  availableTags: const [],
                  originalKeyBase: '',
                  originalKeyModifier: '',
                  ourKeyBase: '',
                  ourKeyModifier: '',
                  onOriginalKeyChanged: (_, _) {},
                  onOurKeyChanged: (_, _) {},
                  capo: 0,
                  onCapoChanged: (_) {},
                  onAddLink: (_) {},
                  onRemoveLink: (_) {},
                  onTagChanged: (_, _) {},
                  sections: const [],
                  onSectionsChanged: (_) {},
                  accentBeats: 4,
                  regularBeats: 1,
                  beatModes: const [],
                  onBeatModeChanged: (_, _, _) {},
                  onAccentBeatsChanged: (_) {},
                  onRegularBeatsChanged: (_) {},
                  onSearchWeb: () {},
                );
              },
            ),
          ),
        ),
      ),
    );
    final editor = find.byType(MetronomePatternEditor, skipOffstage: false);
    final before = tester.element(editor);
    rebuild(() {});
    await tester.pump();
    expect(tester.element(editor), same(before));

    // Opening it scrolls it to the top, also when the form is rebuilt just then.
    final title = find.text('Metronome Settings');
    await tester.ensureVisible(title);
    await tester.tap(title);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    rebuild(() {});
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    // The viewport is 600 high and the editor was under it.
    expect(tester.getBottomLeft(editor).dy, inInclusiveRange(0, 600));
  });
}
