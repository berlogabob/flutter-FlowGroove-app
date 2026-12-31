// What a person expects to do with each feature (test/features/*.yaml) is on
// the app's pages. The pages are the ones the design renders draw, plus the
// states below that no design shows.
import 'dart:convert';
import 'dart:io';

import 'package:button_walk/feature_maps.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart' show when;

import 'design_render/fonts.dart';
import 'design_render/render_test.dart' show openRender, pumpRender;
import 'helpers/mocks.mocks.dart' show MockFirestoreService, MockUser;
import 'repositories/mock_repositories.dart'
    show MockSetlistRepository, MockSongRepository;

const _pages = [
  'songs_list',
  'song_page',
  'add_song',
  'song_editor',
  'paste_list_input',
  'paste_list_review',
  'song_card_actions_sheet_l209',
  'song_export_dialog',
  'songs_list_not_saved',
  'setlists_list',
  'create_setlist',
  'create_setlist_sheet_l350',
  'setlist_view',
  'setlist_edit',
  'setlist_export_sheet_whose_copy',
  'home_live_now',
  'metronome',
  'live_share_sheet',
  'live_share_sheet_jam',
  'live_follow',
  'live_follow_out',
  'live_follow_reconnecting',
  'live_follow_host_offline',
];

typedef _Act = Future<void> Function(WidgetTester tester);

_Act _tap(String text) => (tester) async {
  final byText = find.text(text).hitTestable();
  await tester.tap(
    (byText.evaluate().isEmpty ? find.byTooltip(text) : byText).last,
  );
};

_Act _swipe(String text) =>
    (tester) => tester.drag(find.text(text).last, const Offset(-380, 0));

/// A page with something done on it, or with other data behind it.
final _states = <String, (String, List<Object>, List<_Act>)>{
  'songs_list (more)': (
    'songs_list',
    [],
    [(tester) => tester.tap(find.byTooltip('More').first)],
  ),
  'songs_list (song deleted)': (
    'songs_list',
    [_signedIn, songRepositoryProvider.overrideWithValue(MockSongRepository())],
    [_swipe('First Song'), _tap('Delete')],
  ),
  'songs_list (no songs)': (
    'songs_list',
    [songsProvider.overrideWith((ref) => Stream.value(const []))],
    [],
  ),
  'songs_list (not loaded)': (
    'songs_list',
    [songsProvider.overrideWith((ref) => Stream.error(Exception('offline')))],
    [],
  ),
  'song_page (menu)': ('song_page', [], [_tap('Menu')]),
  'setlists_list (no setlists)': (
    'setlists_list',
    [setlistsProvider.overrideWith((ref) => Stream.value(const []))],
    [],
  ),
  'setlists_list (not loaded)': (
    'setlists_list',
    [
      setlistsProvider.overrideWith(
        (ref) => Stream.error(Exception('offline')),
      ),
    ],
    [],
  ),
  'setlists_list (more)': ('setlists_list', [], [_tap('More: Gig Setlist')]),
  'setlists_list (setlist deleted)': (
    'setlists_list',
    [
      _signedIn,
      setlistRepositoryProvider.overrideWithValue(MockSetlistRepository()),
      firestoreProvider.overrideWithValue(MockFirestoreService()),
    ],
    [_swipe('Gig Setlist'), _tap('Delete')],
  ),
  'setlist_edit (song removed)': ('setlist_edit', [], [_swipe('First Song')]),
  'setlist_view (menu)': ('setlist_view', [], [_tap('Menu')]),
  'metronome (live)': (
    'metronome',
    [liveHostControllerProvider.overrideWith(_Hosting.new)],
    [],
  ),
  'metronome (live, ended)': (
    'metronome',
    [liveHostControllerProvider.overrideWith(_Hosting.new)],
    [_tap('End')],
  ),
};

final _signedIn = currentUserProvider.overrideWith((ref) {
  final user = MockUser();
  when(user.uid).thenReturn('test-user-id');
  return AsyncValue.data(user);
});

class _Hosting extends LiveHostController {
  @override
  String? build() => 's1';

  @override
  Future<void> end() async => state = null;
}

Set<String> _shown(WidgetTester tester) => {
  for (final widget in tester.allWidgets)
    ...switch (widget) {
      Text(:final String data) => [data],
      Text(:final InlineSpan textSpan) => [textSpan.toPlainText()],
      Tooltip(:final String message) => [message],
      _ => const <String>[],
    },
};

void main() {
  final texts = <String, Set<String>>{};
  setUpAll(loadAppFonts);

  Future<void> read(
    WidgetTester tester,
    String name,
    String key, [
    List<Object> overrides = const [],
    List<_Act> acts = const [],
  ]) async {
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(412 * 3, 3000 * 3); // the whole page
    addTearDown(tester.view.reset);
    final spec = jsonDecode(
      File('design/figcraft/specs/$key.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    await openRender(
      tester,
      key,
      route: spec['route'] as String?,
      overrides: overrides,
    );
    for (final act in acts) {
      await act(tester);
      await pumpRender(tester, key);
    }
    texts[name] = _shown(tester);
    if (Platform.environment['SHOW_TEXTS'] == '1') {
      debugPrint('== $name: ${texts[name]!.join(' | ')}', wrapWidth: 100000);
    }
  }

  for (final key in _pages) {
    testWidgets('$key opens', (tester) => read(tester, key, key));
  }
  _states.forEach((name, state) {
    final (key, overrides, acts) = state;
    testWidgets(
      '$name opens',
      (tester) => read(tester, name, key, overrides, acts),
    );
  });

  testFeatureMaps(
    maps: Directory('test/features'),
    screens: {..._pages, ..._states.keys},
    textsOn: (screen) => texts[screen]!,
  );
}
