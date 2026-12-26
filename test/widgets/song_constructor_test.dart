import 'package:flowgroove/screens/songs/models/song_form_data.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/screens/songs/components/song_constructor/song_constructor.dart';
import 'package:flowgroove/screens/songs/components/song_constructor/widgets/pill_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('SongConstructor', () {
    testWidgets('is only the list: no header, preview or Auto button', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongConstructor(
              initialSections: [
                Section(id: '1', name: 'Intro'),
                Section(id: '2', name: 'Verse', duration: 2),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Intro'), findsOneWidget);
      expect(find.text('Verse'), findsOneWidget);
      expect(find.text('Add Section'), findsOneWidget);
      expect(find.text('Song Structure'), findsNothing);
      expect(find.byType(PillView), findsNothing);
      expect(find.text('Auto'), findsNothing);
    });

    testWidgets('displays empty state message when no sections', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SongConstructor(initialSections: [])),
        ),
      );

      expect(find.text('No sections yet'), findsOneWidget);
    });

    testWidgets('displays sections in expanded state', (tester) async {
      final sections = [
        Section(id: '1', name: 'Intro'),
        Section(id: '2', name: 'Verse', duration: 2),
        Section(id: '3', name: 'Chorus', duration: 2),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SongConstructor(initialSections: sections)),
        ),
      );

      expect(find.text('Intro'), findsOneWidget);
      expect(find.text('Verse'), findsOneWidget);
      expect(find.text('Chorus'), findsOneWidget);
    });

    testWidgets('onChange callback fires when adding section', (tester) async {
      List<Section>? capturedSections;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongConstructor(
              initialSections: const [],
              onChange: (sections) => capturedSections = sections,
            ),
          ),
        ),
      );

      // Tap Add Section - opens dialog
      await tester.tap(
        find.byKey(const Key('song_constructor_add_section')).hitTestable(),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('section_picker_parts_Verse')).hitTestable(),
      );
      await tester.pumpAndSettle();

      expect(capturedSections, isNotNull);
      expect(capturedSections!.length, equals(1));
      expect(capturedSections!.first.name, equals('Verse'));
    });

    testWidgets('edit section updates data', (tester) async {
      final sections = [Section(id: '1', name: 'Intro')];

      List<Section>? capturedSections;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongConstructor(
              initialSections: sections,
              onChange: (sections) => capturedSections = sections,
            ),
          ),
        ),
      );

      // Tap on section card to edit
      await tester.tap(find.text('Intro').hitTestable());
      await tester.pumpAndSettle();

      // Find and enter new name in the dialog
      final nameField = find.byType(TextField).first;
      await tester.enterText(nameField, 'Bridge');
      await tester.pump();

      // Tap Save (labels above the fields make the sheet scroll)
      await tester.ensureVisible(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(capturedSections, isNotNull);
      expect(capturedSections!.first.name, equals('Bridge'));
    });

    testWidgets('delete section removes from list and shows undo snackbar', (
      tester,
    ) async {
      final sections = [Section(id: '1', name: 'Intro')];

      List<Section>? capturedSections;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongConstructor(
              initialSections: sections,
              onChange: (sections) => capturedSections = sections,
            ),
          ),
        ),
      );

      // Tap delete button
      await tester.tap(find.byKey(const Key('section_delete_1')).hitTestable());
      await tester.pumpAndSettle();

      // Section should be deleted immediately (no dialog confirmation)
      expect(capturedSections, isNotNull);
      expect(capturedSections!.isEmpty, isTrue);

      // Snackbar should appear with undo message
      expect(find.text('Section "Intro" deleted'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);

      // Tap Undo to restore the section
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      // Section should be restored at original index
      expect(capturedSections, isNotNull);
      expect(capturedSections!.length, equals(1));
      expect(capturedSections!.first.id, equals('1'));
      expect(capturedSections!.first.name, equals('Intro'));
    });

    testWidgets('two deleted sections come back in any order', (tester) async {
      List<Section>? kept;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongConstructor(
              initialSections: [
                Section(id: '1', name: 'Intro'),
                Section(id: '2', name: 'Verse'),
              ],
              onChange: (sections) => kept = sections,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('section_delete_2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('section_delete_1')));
      await tester.pumpAndSettle();
      expect(kept, isEmpty);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(kept!.map((s) => s.id), ['1', '2']);
    });

    testWidgets('of two old sections with one id only one is deleted', (
      tester,
    ) async {
      List<Section>? kept;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongConstructor(
              initialSections: [
                Section(id: '1', name: 'Intro'),
                Section(id: '1', name: 'Verse'),
              ],
              onChange: (sections) => kept = sections,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('section_delete_1')).last);
      await tester.pumpAndSettle();
      expect(kept!.map((s) => s.name), ['Intro']);
    });

    testWidgets('a swipe left deletes with Undo, a swipe right edits', (
      tester,
    ) async {
      List<Section>? kept;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongConstructor(
              initialSections: [
                Section(id: '1', name: 'Intro'),
                Section(id: '2', name: 'Verse'),
              ],
              onChange: (sections) => kept = sections,
            ),
          ),
        ),
      );
      await tester.drag(find.text('Intro'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(kept!.map((s) => s.id), ['2']);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(kept!.map((s) => s.id), ['1', '2']);
      expect(find.text('Intro'), findsOneWidget);

      await tester.drag(find.text('Verse'), const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Edit Section'), findsOneWidget);
      expect(kept, hasLength(2));
    });

    testWidgets('Undo after the form is closed does no harm', (tester) async {
      Widget app(Widget body) => MaterialApp(home: Scaffold(body: body));
      await tester.pumpWidget(
        app(
          SongConstructor(
            initialSections: [Section(id: '1', name: 'Intro')],
          ),
        ),
      );
      await tester.drag(find.text('Intro'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(const SizedBox()));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('the preview draws a block for every section', (tester) async {
      final sections = [
        Section(id: '1', name: 'Intro', colorValue: 0xFFFF5350),
        Section(id: '2', name: 'Verse', duration: 2, colorValue: 0xFF66BB6A),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PillView(sections: sections)),
        ),
      );

      expect(
        tester.widgetList<Expanded>(find.byType(Expanded)).map((e) => e.flex),
        [1, 2],
      );
    });

    testWidgets(
      'adopts sections that arrive after the first build (regression)',
      (tester) async {
        // Reproduces the add/edit screen behaviour: the song's sections are not
        // present on the first build and arrive one frame later (provider init
        // is deferred to a post-frame callback). Previously SongConstructor
        // snapshotted the empty list in initState and never updated, so saved
        // song maps showed empty.
        final hostKey = GlobalKey<_DeferredSectionsHostState>();
        await tester.pumpWidget(
          _DeferredSectionsHost(
            key: hostKey,
            deferredSections: [
              Section(id: '1', name: 'Intro'),
              Section(id: '2', name: 'Verse', duration: 2),
              Section(id: '3', name: 'Chorus', duration: 2),
            ],
          ),
        );

        // First build: no sections yet -> the empty message.
        expect(find.text('No sections yet'), findsOneWidget);

        // Sections arrive one frame later.
        hostKey.currentState!.loadSections();
        await tester.pump();

        // The map must reflect the loaded sections, not the empty snapshot.
        expect(find.text('No sections yet'), findsNothing);
        expect(find.text('Intro'), findsOneWidget);
        expect(find.text('Chorus'), findsOneWidget);
      },
    );

    testWidgets('keeps in-progress edits when an equal list is re-supplied', (
      tester,
    ) async {
      // A parent rebuild that re-supplies the same sections (by id) must not
      // clobber edits the user just made inside the constructor.
      final hostKey = GlobalKey<_DeferredSectionsHostState>();
      final sections = [
        Section(id: '1', name: 'Intro'),
        Section(id: '2', name: 'Verse'),
      ];
      await tester.pumpWidget(
        _DeferredSectionsHost(key: hostKey, deferredSections: sections),
      );
      hostKey.currentState!.loadSections();
      await tester.pump();

      expect(find.text('Intro'), findsOneWidget);

      // The user's edit: swipe Verse away.
      await tester.drag(find.text('Verse'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Verse'), findsNothing);

      // Parent rebuilds with an id-equal list (e.g. unrelated form keystroke).
      hostKey.currentState!.rebuildWithEqualList();
      await tester.pump();

      expect(find.text('Intro'), findsOneWidget);
      expect(find.text('Verse'), findsNothing);
    });
  });

  group('SongFormData with sections integration', () {
    test('setSections updates form data', () {
      final form = SongFormData();
      form.setSections([
        Section(id: '1', name: 'Intro'),
        Section(id: '2', name: 'Verse'),
      ]);
      final sections = form.sections;

      expect(sections.length, equals(2));
      expect(sections[0].name, equals('Intro'));
      expect(sections[1].name, equals('Verse'));
    });
  });
}

/// Host that mimics the add/edit song screen: sections are absent on the first
/// build and arrive one frame later (the screen defers `initFromSong` to a
/// post-frame callback).
class _DeferredSectionsHost extends StatefulWidget {
  const _DeferredSectionsHost({required this.deferredSections, super.key});

  final List<Section> deferredSections;

  @override
  State<_DeferredSectionsHost> createState() => _DeferredSectionsHostState();
}

class _DeferredSectionsHostState extends State<_DeferredSectionsHost> {
  List<Section> _sections = const [];

  void loadSections() => setState(() => _sections = widget.deferredSections);

  /// Re-supply a fresh list with the same section ids (mirrors how
  /// SongFormData.copyWith rebuilds the list on every unrelated form change).
  void rebuildWithEqualList() => setState(
    () => _sections = widget.deferredSections
        .map((s) => Section(id: s.id, name: s.name, duration: s.duration))
        .toList(),
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SongConstructor(initialSections: _sections),
        ),
      ),
    );
  }
}
