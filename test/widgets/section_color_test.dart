import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/screens/songs/components/song_constructor/core/theme/section_color_manager.dart';
import 'package:flowgroove/screens/songs/components/song_constructor/widgets/section_card.dart';
import 'package:flowgroove/screens/songs/components/song_constructor/widgets/section_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _chosen = Color(0xFFEF5350);

class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Section.nameColors.value = const {};
  });

  test('a chosen color is still there after a restart', () async {
    expect(
      await SectionColorManager().setColorForName('Intro', _chosen),
      isTrue,
    );
    Section.nameColors.value = const {};
    await SectionColorManager.load();

    final intro = Section(id: '1', name: 'Intro');
    expect(SectionColorManager().getColorForName('Intro'), _chosen);
    expect(intro.color, _chosen);
    expect(SectionColorExtension(intro).color, _chosen);
  });

  test("a section's own color wins", () async {
    await SectionColorManager().setColorForName('Intro', _chosen);
    final own = Section(id: '1', name: 'Intro', colorValue: 0xFF66BB6A);
    expect(
      SectionColorManager().getColorForSection(own),
      const Color(0xFF66BB6A),
    );
  });

  test('bad stored data is ignored', () async {
    for (final Object bad in ['not json', '[1]', '{"Intro":"red"}', 7]) {
      SharedPreferences.setMockInitialValues({'app.section_colors': bad});
      await SectionColorManager.load();
      expect(Section.nameColors.value, isEmpty, reason: '$bad');
    }
  });

  test('a failed save changes nothing and reports it', () async {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = _FailingStore();
    expect(
      await SectionColorManager().setColorForName('Intro', _chosen),
      isFalse,
    );
    expect(Section.nameColors.value, isEmpty);
  });

  testWidgets('the picker and an open card show the color after Apply', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SectionCard(
                section: Section(id: '1', name: 'Verse'),
              ),
              Expanded(child: SectionPicker(onSectionSelected: (_) {})),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Colors'));
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('section_picker_colors_Verse'));
    await tester.tap(tile);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hex'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EF5350'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    Color? colorIn(Finder finder) =>
        (tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: finder,
                            matching: find.byWidgetPredicate(
                              (w) =>
                                  w is DecoratedBox &&
                                  (w.decoration as BoxDecoration).color ==
                                      _chosen,
                            ),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration)
            .color;
    expect(colorIn(tile), _chosen);
    expect(colorIn(find.byType(SectionCard)), _chosen);
  });
}
