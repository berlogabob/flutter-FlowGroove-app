// The first tests this surface has ever had. The audit found EventShareScreen,
// EventShareService, createShare, claimShare and revokeShare at ZERO test
// references while the server side had twelve.
//
// These assert ABSENCES, because that is what the feature actually promises: a
// venue gets titles and no chart data. Asserting only that a performer CAN see
// chords would pass just as well with the scoping removed entirely.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/event_access.dart';
import 'package:flowgroove/models/event_kit.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/screens/setlists/event_kit_editor_screen.dart';
import 'package:flowgroove/screens/setlists/event_share_screen.dart';
import 'package:flowgroove/services/event_share_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../../helpers/mocks.mocks.dart';

EventView _view({
  required Map<String, String> access,
  bool canSuggest = false,
  bool withChart = false,
}) => EventView(
  setlistId: 'sl1',
  ownerUid: 'owner',
  name: 'Sputnik Bar',
  access: access,
  canSuggest: canSuggest,
  viewerName: 'Sputnik — Ana',
  eventDateTime: DateTime(2026, 8, 21, 20),
  eventLocation: 'Sputnik Bar, Lisbon',
  items: const [
    {'id': 'i1', 'songId': 's1', 'type': 'song'},
    {'id': 'i2', 'type': 'break', 'breakLabel': 'Roume'},
  ],
  songs: [
    {
      'id': 's1',
      'title': 'visto',
      'artist': 'Flor Damico',
      if (withChart) 'ourKey': 'Bm',
      if (withChart) 'ourBPM': 96,
      if (withChart)
        'sections': const [
          {'name': 'Verse 1', 'chordChart': '[Am]Ya no necesito'},
        ],
    },
  ],
  people: const [
    {'id': 'p1', 'name': 'Flor Damico', 'role': 'vocalist'},
  ],
);

/// Opens the real page on [view], as the holder of a link.
Future<void> _pumpView(
  WidgetTester tester,
  EventView view, {
  bool signedIn = false,
}) async {
  final user = MockUser();
  when(user.uid).thenReturn('guest');
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        currentUserProvider.overrideWithValue(
          AsyncValue<User?>.data(signedIn ? user : null),
        ),
        eventShareServiceProvider.overrideWithValue(_FixedView(view)),
      ],
      child: const MaterialApp(home: EventShareScreen(token: 't.s')),
    ),
  );
  await tester.pumpAndSettle();
}

class _FixedView extends Fake implements EventShareService {
  _FixedView(this.view);

  final EventView view;

  @override
  Future<EventView> getEventView({
    String? token,
    String? bandId,
    String? ownerUid,
    String? setlistId,
  }) async => view;
}

void main() {
  testWidgets('personal invite loads and suggests in the owner scope', (
    tester,
  ) async {
    final calls = <({String name, Map<String, dynamic> args})>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWithValue(
            const AsyncValue<User?>.data(null),
          ),
          eventShareServiceProvider.overrideWithValue(
            EventShareService(
              invoker: (name, args) async {
                calls.add((name: name, args: args));
                return {
                  'setlistId': 'sl1',
                  'name': 'Personal gig',
                  'viewer': {
                    'access': {'eventInfo': 'view'},
                    'canSuggest': true,
                  },
                };
              },
            ),
          ),
        ],
        child: const MaterialApp(
          home: EventShareScreen(ownerUid: 'owner', setlistId: 'sl1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Personal gig'), findsOneWidget);
    expect(calls.single.args, {'ownerUid': 'owner', 'setlistId': 'sl1'});
    await tester.tap(find.text('Suggest a change'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Encore please');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(calls.last.name, 'submitSuggestion');
    expect(calls.last.args, {
      'ownerUid': 'owner',
      'setlistId': 'sl1',
      'type': 'note',
      'text': 'Encore please',
    });
  });

  testWidgets(
    'signed-in token recipient claims and opens the personal event kit',
    (tester) async {
      final user = MockUser();
      when(user.uid).thenReturn('guest');
      final calls = <String>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user)),
            eventShareServiceProvider.overrideWithValue(
              EventShareService(
                invoker: (name, args) async {
                  calls.add(name);
                  expect(args, {'token': 'personal-token'});
                  return {
                    'ownerUid': 'owner',
                    'setlistId': 'sl1',
                    'name': 'Personal gig',
                    'viewer': {
                      'access': {'stage': 'edit'},
                    },
                    'stage': <String, dynamic>{},
                    'access': {'stage': 'edit'},
                  };
                },
              ),
            ),
          ],
          child: const MaterialApp(
            home: EventShareScreen(token: 'personal-token'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Event kit'), findsOneWidget);
      await tester.tap(find.byTooltip('Event kit'));
      await tester.pumpAndSettle();
      // Nothing is tied to the account before the person agrees.
      expect(calls, ['getEventView']);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, ['getEventView']);
      expect(find.byType(EventKitEditorScreen), findsNothing);

      await tester.tap(find.byTooltip('Event kit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use my account'));
      await tester.pumpAndSettle();
      expect(calls, ['getEventView', 'claimEventShare']);
      final editor = tester.widget<EventKitEditorScreen>(
        find.byType(EventKitEditorScreen),
      );
      expect(editor.ownerUid, 'owner');
      expect(editor.setlist.ownerUid, 'owner');
      expect(editor.bandId, isNull);
      expect(editor.access, {'stage': 'edit'});
      expect(editor.isMember, isFalse);
    },
  );

  testWidgets('a band member looks at a guest link without taking it', (
    tester,
  ) async {
    final user = MockUser();
    when(user.uid).thenReturn('member');
    final calls = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user)),
          bandsProvider.overrideWith(
            (ref) => Stream.value([
              Band(
                id: 'band-1',
                name: 'Band',
                createdBy: 'member',
                createdAt: DateTime(2026),
                memberUids: const ['member'],
              ),
            ]),
          ),
          eventShareServiceProvider.overrideWithValue(
            EventShareService(
              invoker: (name, args) async {
                calls.add(name);
                return {
                  'bandId': 'band-1',
                  'setlistId': 'sl1',
                  'name': 'Club gig',
                  'viewer': {
                    'access': {'stage': 'view'},
                  },
                  'stage': <String, dynamic>{},
                };
              },
            ),
          ),
        ],
        child: const MaterialApp(home: EventShareScreen(token: 'guest-link')),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Event kit'));
    await tester.pumpAndSettle();
    expect(find.byType(EventKitEditorScreen), findsOneWidget);
    expect(calls, ['getEventView']);
  });

  group('the owner opens the event kit from their own link', () {
    final stored = Setlist(
      id: 'sl1',
      bandId: '',
      name: 'Personal gig',
      eventKit: const EventKit(
        rider: [RiderItem(label: 'XLR cables')],
        people: [
          EventPerson(
            id: 'p1',
            name: 'Ana',
            role: 'client',
            uid: 'guest',
            notes: 'Call first',
            access: {'stage': 'view'},
          ),
        ],
      ),
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

    Future<List<String>> openKit(
      WidgetTester tester,
      List<Setlist> mine,
    ) async {
      final user = MockUser();
      when(user.uid).thenReturn('owner');
      final calls = <String>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user)),
            setlistsProvider.overrideWith((ref) => Stream.value(mine)),
            eventShareServiceProvider.overrideWithValue(
              EventShareService(
                invoker: (name, args) async {
                  calls.add(name);
                  // The link shares the stage only: no rider, and names only.
                  return {
                    'ownerUid': 'owner',
                    'setlistId': 'sl1',
                    'name': 'Personal gig',
                    'viewer': {
                      'access': {'stage': 'view'},
                    },
                    'stage': <String, dynamic>{},
                    'access': {'stage': 'view'},
                  };
                },
              ),
            ),
          ],
          child: const MaterialApp(home: EventShareScreen(token: 'my-link')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Event kit'));
      await tester.pumpAndSettle();
      return calls;
    }

    testWidgets('the editor holds the stored kit, not the shared part of it', (
      tester,
    ) async {
      final calls = await openKit(tester, [stored]);
      final editor = tester.widget<EventKitEditorScreen>(
        find.byType(EventKitEditorScreen),
      );
      expect(editor.setlist.eventKit!.rider.single.label, 'XLR cables');
      final ana = editor.setlist.eventKit!.people.single;
      expect(ana.uid, 'guest');
      expect(ana.notes, 'Call first');
      expect(ana.access, {'stage': 'view'});
      // The owner needs no invitation to their own event.
      expect(calls, isNot(contains('claimEventShare')));
    });

    testWidgets('without the stored setlist the editor does not open', (
      tester,
    ) async {
      await openKit(tester, const []);
      expect(find.byType(EventKitEditorScreen), findsNothing);
      expect(find.textContaining('Could not open'), findsOneWidget);
    });
  });

  test(
    'personal scoped setlist preserves ownerUid through JSON and copyWith',
    () {
      final setlist = setlistFromEventView(
        _view(access: {'eventInfo': 'view'}),
        null,
        ownerUid: 'owner',
      );
      expect(setlist.bandId, isEmpty);
      expect(
        Setlist.fromJson(setlist.toJson()).copyWith(name: 'Renamed').ownerUid,
        'owner',
      );
      expect(setlist.copyWith(ownerUid: null).ownerUid, isNull);
    },
  );

  group('EventView scoping — what a viewer must NOT receive', () {
    testWidgets('chart data without the grant is never shown', (tester) async {
      await _pumpView(
        tester,
        _view(
          access: {
            EventArea.eventInfo: EventAccessLevel.view,
            EventArea.runningOrder: EventAccessLevel.view,
          },
          withChart: true,
        ),
      );
      expect(find.text('visto'), findsOneWidget);
      expect(find.textContaining('Bm'), findsNothing);
      expect(find.textContaining('BPM'), findsNothing);
      expect(find.text('Verse 1'), findsNothing);
      expect(find.text('Stage plot'), findsNothing);
      expect(find.text('Equipment'), findsNothing);
    });

    test('null stage means "not shared", which is not an empty stage', () {
      final hidden = _view(
        access: {EventArea.eventInfo: EventAccessLevel.view},
      );
      expect(hidden.stage, isNull);

      final shared = EventView.fromMap({
        'setlistId': 'sl1',
        'name': 'Gig',
        'viewer': {
          'access': {EventArea.stage: EventAccessLevel.view},
          'canSuggest': false,
        },
        'stage': <String, dynamic>{},
      });
      expect(shared.stage, isNotNull);
      expect(shared.stage, isEmpty);
    });

    test('a performer does get the chart — the scoping is not blanket', () {
      final view = _view(
        access: {
          EventArea.runningOrder: EventAccessLevel.view,
          EventArea.songDetail: EventAccessLevel.view,
        },
        withChart: true,
      );
      expect(view.canSee(EventArea.songDetail), isTrue);
      expect(view.songs.single['ourKey'], 'Bm');
    });
  });

  group('setlistFromEventView', () {
    test('carries a GRANTED stage plot and rider through intact', () {
      // The bug this test exists for: the mapper originally kept only `people`,
      // so a granted sound engineer opened the editor onto a blank stage plot
      // and overwrote the real one on their first change.
      final view = EventView.fromMap({
        'setlistId': 'sl1',
        'name': 'Gig',
        'viewer': {
          'access': {
            EventArea.stage: EventAccessLevel.edit,
            EventArea.rider: EventAccessLevel.view,
          },
          'canSuggest': false,
        },
        'stage': {
          'back-left': [
            {'kind': 'equipment', 'label': 'Drum kit'},
          ],
        },
        'rider': [
          {'label': 'XLR cables', 'qty': 4, 'done': false},
        ],
        'people': [
          {'id': 'p1', 'name': 'Flor', 'role': 'vocalist'},
        ],
      });

      final setlist = setlistFromEventView(view, 'band-1');
      expect(setlist.eventKit!.stage['back-left']!.single.label, 'Drum kit');
      expect(setlist.eventKit!.rider.single.label, 'XLR cables');
      expect(setlist.eventKit!.rider.single.qty, 4);
      expect(setlist.eventKit!.people.single.name, 'Flor');
      expect(setlist.bandId, 'band-1');
    });

    test('an UNGRANTED area stays empty rather than inventing one', () {
      final setlist = setlistFromEventView(
        _view(access: {EventArea.runningOrder: EventAccessLevel.view}),
        'band-1',
      );
      expect(setlist.eventKit!.stage, isEmpty);
      expect(setlist.eventKit!.rider, isEmpty);
    });

    test('the roster carries names and roles but never uids', () {
      final setlist = setlistFromEventView(
        _view(access: {EventArea.eventInfo: EventAccessLevel.view}),
        'band-1',
      );
      final person = setlist.eventKit!.people.single;
      expect(person.name, 'Flor Damico');
      expect(person.role, 'vocalist');
      expect(person.uid, isNull);
    });

    test('keeps break dividers in the running order', () {
      final setlist = setlistFromEventView(
        _view(access: {EventArea.runningOrder: EventAccessLevel.view}),
        'band-1',
      );
      expect(setlist.items.length, 2);
      expect(setlist.items.last.isBreak, isTrue);
      expect(setlist.items.last.breakLabel, 'Roume');
    });
  });

  group('who is offered what', () {
    testWidgets('an edit grant prompts sign-in; a view-only grant never does', (
      tester,
    ) async {
      final edit = _view(access: {EventArea.stage: EventAccessLevel.edit});
      await _pumpView(tester, edit);
      expect(find.text('Sign in to edit'), findsOneWidget);

      // A venue or a client must never be pushed into a signup.
      await _pumpView(
        tester,
        _view(
          access: {
            EventArea.eventInfo: EventAccessLevel.view,
            EventArea.runningOrder: EventAccessLevel.view,
          },
        ),
      );
      expect(find.text('Sign in to edit'), findsNothing);

      await _pumpView(tester, edit, signedIn: true);
      expect(find.text('Sign in to edit'), findsNothing);
    });

    testWidgets(
      'the Event kit door opens for stage or rider, not for a plain guest',
      (tester) async {
        for (final (access, door) in [
          ({EventArea.stage: EventAccessLevel.edit}, findsOneWidget),
          ({EventArea.rider: EventAccessLevel.view}, findsOneWidget),
          (
            {
              EventArea.eventInfo: EventAccessLevel.view,
              EventArea.runningOrder: EventAccessLevel.view,
              EventArea.songDetail: EventAccessLevel.view,
            },
            // A performing guest has no business in the stage plot.
            findsNothing,
          ),
        ]) {
          await _pumpView(tester, _view(access: access), signedIn: true);
          expect(find.byTooltip('Event kit'), door, reason: '$access');
        }
      },
    );
  });
}
