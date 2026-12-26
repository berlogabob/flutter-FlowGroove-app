import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/instrument.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/practice_stats_provider.dart';
import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/screens/setlists/create_setlist_screen.dart';
import 'package:flowgroove/screens/tuner_screen.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/utils/adaptive_text_scale.dart';
import 'package:flowgroove/widgets/bottom_nav_or_action_bar.dart';
import 'package:flowgroove/widgets/dashboard_grid.dart';
import 'package:flowgroove/widgets/practice_dashboard_card.dart';
import 'package:flowgroove/widgets/quick_action_button.dart';
import 'package:flowgroove/widgets/tuner/central_dial.dart';
import 'package:flowgroove/widgets/tuner/detection_mode_toggle.dart';
import 'package:flowgroove/widgets/tuner/transport_bar.dart';
import 'package:flowgroove/widgets/unified_item/unified_filter_sort_widget.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design_render/fonts.dart';

// Faults seen on a 411x891 phone with font scale 2.0 and in landscape.
const _portrait = Size(411, 867);
const _landscape = Size(891, 387);

class _Tuner extends TunerNotifier {
  _Tuner(this.detection);

  final DetectionMode detection;

  @override
  TunerState build() => TunerState(
    detectionMode: detection,
    selectedInstrument: const Instrument(
      id: 'guitar',
      name: 'Guitar',
      subtitle: '',
      origin: '',
      icon: 'guitar',
      stringCount: 6,
      stringLabels: ['E', 'A', 'D', 'G', 'B', 'E'],
      tunings: [],
    ),
    selectedTuning: const Tuning(
      id: 'standard',
      name: 'Standard',
      notes: ['E2', 'A2', 'D3', 'G3', 'B3', 'E4'],
    ),
  );

  @override
  Future<void> stopAll() async {}
}

void main() {
  setUpAll(loadAppFonts);

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    required Size size,
    double scale = 1,
    List<Object> overrides = const [],
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides.cast(),
        child: MaterialApp(
          theme: MonoPulseTheme.lightTheme,
          // As lib/main.dart: big phones get up to 1.15x text of their own.
          builder: (context, child) => AdaptiveTextScale(child: child!),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectApart(WidgetTester tester, List<Finder> finders) {
    final screen = Offset.zero & tester.view.physicalSize;
    final rects = [for (final f in finders) tester.getRect(f)];
    for (var i = 0; i < rects.length; i++) {
      expect(screen.expandToInclude(rects[i]), screen, reason: '${finders[i]}');
      for (var j = i + 1; j < rects.length; j++) {
        expect(
          rects[i].overlaps(rects[j]),
          isFalse,
          reason: '${finders[i]} ${rects[i]} / ${finders[j]} ${rects[j]}',
        );
      }
    }
  }

  for (final detection in DetectionMode.values) {
    testWidgets('tuner fits a landscape phone in ${detection.name}', (
      tester,
    ) async {
      await pump(
        tester,
        const TunerScreen(),
        size: _landscape,
        overrides: [tunerProvider.overrideWith(() => _Tuner(detection))],
      );
      expect(tester.takeException(), isNull);
      expectApart(tester, [
        find.byType(CentralDial),
        find.textContaining('Guitar'),
        find.byType(DetectionModeToggle),
        if (detection == DetectionMode.manual) find.text('E4'),
        find.byType(TransportBar),
      ]);
      // Nothing to scroll to.
      expect(
        tester.getRect(find.byType(TransportBar)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(AppBottomBar)).top),
      );
    });
  }

  testWidgets('tuner transport keeps its labels at font scale 2', (
    tester,
  ) async {
    await pump(
      tester,
      const TunerScreen(),
      size: _portrait,
      scale: 2,
      overrides: [tunerProvider.overrideWith(() => _Tuner(DetectionMode.auto))],
    );
    expect(tester.takeException(), isNull);
    final calibration = tester.renderObject<RenderParagraph>(
      find.text('A4 440'),
    );
    expect(
      calibration.getMaxIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(calibration.size.width + 0.5),
    );
    final label = find.text('Listen');
    final stack = tester.widget<Stack>(
      find.ancestor(of: label, matching: find.byType(Stack)).first,
    );
    expect(stack.clipBehavior, Clip.none);
    // Below the microphone icon and above the bottom bar.
    final mic = find
        .descendant(
          of: find.byType(TransportBar),
          matching: find.byIcon(Icons.mic),
        )
        .last;
    expect(
      tester.getRect(label).top,
      greaterThanOrEqualTo(tester.getRect(mic).bottom - 2),
    );
    expect(
      tester.getRect(label).bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(TransportBar)).bottom),
    );
  });

  testWidgets('quick action labels are whole in landscape', (tester) async {
    await pump(
      tester,
      Scaffold(
        body: Padding(
          // The navigation rail.
          padding: const EdgeInsets.only(left: 72),
          child: DashboardGrid(
            statistics: const [],
            quickActions: [
              for (final label in [
                'Add song',
                'Add band',
                'Add setlist',
                'Audio note',
              ])
                QuickActionButton(icon: Icons.add, label: label, onTap: () {}),
            ],
            tools: const [],
          ),
        ),
      ),
      size: _landscape,
    );
    for (final label in ['Add song', 'Add setlist', 'Audio note']) {
      expect(
        tester
            .renderObject<RenderParagraph>(find.text(label))
            .didExceedMaxLines,
        isFalse,
        reason: label,
      );
      expect(
        tester.getSize(find.text(label)).width,
        greaterThan(60),
        reason: label,
      );
    }
  });

  testWidgets('Home tile labels are whole at font scale 2', (tester) async {
    const labels = ['Add song', 'Add band', 'Add setlist', 'Audio note'];
    await pump(
      tester,
      Scaffold(
        body: DashboardGrid(
          statistics: const [],
          quickActions: [
            for (final label in labels)
              QuickActionButton(icon: Icons.add, label: label, onTap: () {}),
          ],
          tools: const [],
        ),
      ),
      size: _portrait,
      scale: 2,
    );
    for (final label in labels) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(paragraph.didExceedMaxLines, isFalse, reason: label);
      // The tile must hold all the lines, not clip them.
      expect(
        paragraph.size.height,
        greaterThanOrEqualTo(
          paragraph.getMaxIntrinsicHeight(paragraph.size.width),
        ),
        reason: label,
      );
    }
  });

  testWidgets('new setlist songs header fits at font scale 2', (tester) async {
    await pump(
      tester,
      const CreateSetlistScreen(),
      size: _portrait,
      scale: 2,
      overrides: [
        currentUserProvider.overrideWithValue(
          const AsyncValue<User?>.data(null),
        ),
        songsProvider.overrideWith((ref) => Stream.value(const <Song>[])),
        setlistsProvider.overrideWith((ref) => Stream.value(const <Setlist>[])),
      ],
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.widgetWithText(TextButton, 'Add')).right,
      lessThanOrEqualTo(_portrait.width),
    );
  });

  testWidgets('search field stays wide at font scale 2', (tester) async {
    await pump(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg),
          child: Row(
            children: [
              Expanded(
                child: UnifiedFilterSortWidget(
                  currentSort: SortOption.manual,
                  onSortChanged: (_) {},
                  onFilterChanged: (_) {},
                ),
              ),
              // The menu button of the songs list.
              const SizedBox(width: 48),
            ],
          ),
        ),
      ),
      size: _portrait,
      scale: 2,
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(TextField)).width, greaterThan(250));
  });

  for (final tappable in [true, false]) {
    testWidgets(
      'weekday letters do not overlap at font scale 2 (tappable $tappable)',
      (tester) async {
        await pump(
          tester,
          Scaffold(body: PracticeDashboardCard(tappable: tappable)),
          size: _portrait,
          scale: 2,
          overrides: [
            practiceStatsProvider.overrideWith(
              (ref) async => PracticeStats.empty,
            ),
          ],
        );
        expect(tester.takeException(), isNull);
        final letters = find.byWidgetPredicate(
          (w) => w is Text && RegExp(r'^[MTWFS]$').hasMatch(w.data ?? ''),
        );
        expect(letters, findsNWidgets(7));
        for (var i = 0; i < 7; i++) {
          final paragraph = tester.renderObject<RenderParagraph>(letters.at(i));
          expect(
            paragraph.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(paragraph.size.width + 0.5),
          );
        }
      },
    );
  }
}
