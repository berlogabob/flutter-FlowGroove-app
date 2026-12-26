// Guarding the three-way answer to "is this person a guest on this band?".
//
// It used to be a bool, and "the band list has not loaded yet" collapsed into
// "member". For a guest that window handed them every area at `edit`: the Event
// kit door opened onto controls whose writes the rules then refused. Nothing
// leaked — the payload was already scoped — but the doors were wrong, and the
// comment justifying it only reasoned about members.

import 'dart:async';

import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/event_access.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/services/event_share_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/routed_test_harness.dart';

Band _band(String id) => Band(
  id: id,
  name: id,
  createdBy: 'u1',
  createdAt: DateTime(2026),
  memberUids: const ['member'],
);

void main() {
  group('isEventGuestOf', () {
    test('null while the band list is loading — not "member"', () {
      expect(isEventGuestOf(null, 'band-1'), isNull);
    });

    test('false for a band you are in', () {
      expect(isEventGuestOf([_band('band-1')], 'band-1'), isFalse);
    });

    test('true for a band you are not in', () {
      expect(isEventGuestOf([_band('other')], 'band-1'), isTrue);
    });

    test('an empty band list is a definite answer, not unknown', () {
      // Loaded-and-empty must not read as loading: a guest with no bands of
      // their own is the ordinary case for this feature.
      expect(isEventGuestOf(const [], 'band-1'), isTrue);
    });
  });

  group('eventPermissionsProvider', () {
    const event = ('band-1', 'sl1');

    /// Reads the real provider; [bands] null: the list is still loading.
    Future<EventPermissions> perms(List<Band>? bands) async {
      final c = ProviderContainer(
        overrides: [
          appUserProvider.overrideWith(
            () => TestAppUserNotifier(
              AppUser(uid: 'member', createdAt: DateTime(2026)),
            ),
          ),
          bandsProvider.overrideWith(
            (ref) => bands == null
                ? StreamController<List<Band>>().stream
                : Stream.value(bands),
          ),
          eventViewProvider(event).overrideWith(
            (ref) async => const EventView(
              setlistId: 'sl1',
              name: 'Gig',
              access: {EventArea.stage: EventAccessLevel.edit},
              canSuggest: true,
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(eventPermissionsProvider(event), (_, _) {});
      await pumpEventQueue();
      return sub.read();
    }

    Band mine({bool editor = false}) => Band(
      id: 'band-1',
      name: 'band-1',
      createdBy: 'u1',
      createdAt: DateTime(2026),
      memberUids: const ['member'],
      editorUids: [if (editor) 'member'],
    );

    bool canOpenEventKit(EventPermissions p) =>
        p.isMember ||
        canViewArea(p.access, EventArea.stage) ||
        canViewArea(p.access, EventArea.rider);

    test('offers no Event kit door while the answer is unknown', () async {
      final p = await perms(null);
      expect(p.isMember, isFalse);
      expect(p.access, isEmpty);
      expect(p.canSuggest, isFalse);
      expect(canOpenEventKit(p), isFalse);
    });

    test('a band editor gets every area once known', () async {
      final p = await perms([mine(editor: true)]);
      expect(p.isMember, isTrue);
      for (final area in EventArea.all) {
        expect(canEditArea(p.access, area), isTrue, reason: area);
      }
    });

    test('a plain member sees every area and changes none', () async {
      final p = await perms([mine()]);
      expect(p.isMember, isTrue);
      for (final area in EventArea.all) {
        expect(canViewArea(p.access, area), isTrue, reason: area);
        expect(canEditArea(p.access, area), isFalse, reason: area);
      }
    });

    test('a stage editor gets the door but is not a member', () async {
      final p = await perms([_band('other')]);
      // isMember gates the roster — the grants are derived from it, and the
      // rules refuse an area editor's write to it.
      expect(p.isMember, isFalse);
      expect(p.access, {EventArea.stage: EventAccessLevel.edit});
      expect(p.canSuggest, isTrue);
      expect(canOpenEventKit(p), isTrue);
    });
  });
}
