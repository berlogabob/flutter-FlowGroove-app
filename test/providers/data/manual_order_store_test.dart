import 'package:flowgroove/providers/data/manual_order_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ManualOrderStore.apply', () {
    String id(String s) => s;

    test('orders known ids and keeps new ones first, in stream order', () {
      expect(
        ManualOrderStore.apply(['a', 'b', 'c', 'new'], ['c', 'a', 'b'], id),
        ['new', 'c', 'a', 'b'],
      );
    });

    test('ignores ids that no longer exist', () {
      expect(ManualOrderStore.apply(['a', 'b'], ['gone', 'b', 'a'], id), [
        'b',
        'a',
      ]);
    });
  });

  group('ManualOrderStore.moveVisible', () {
    test('moves down and up in the full list', () {
      const full = ['a', 'b', 'c', 'd'];
      expect(ManualOrderStore.moveVisible(full, full, 0, 2), [
        'b',
        'c',
        'a',
        'd',
      ]);
      expect(ManualOrderStore.moveVisible(full, full, 3, 1), [
        'a',
        'd',
        'b',
        'c',
      ]);
    });

    test('keeps hidden ids in place when the list is filtered', () {
      const full = ['a', 'x', 'b', 'y', 'c'];
      const visible = ['a', 'b', 'c'];
      expect(ManualOrderStore.moveVisible(full, visible, 2, 0), [
        'c',
        'a',
        'x',
        'b',
        'y',
      ]);
    });

    test('returns the same list for a no-op or bad index', () {
      const full = ['a', 'b'];
      expect(
        identical(ManualOrderStore.moveVisible(full, full, 1, 1), full),
        isTrue,
      );
      expect(
        identical(ManualOrderStore.moveVisible(full, full, 0, 5), full),
        isTrue,
      );
    });
  });

  test('save and load round-trip per key', () async {
    SharedPreferences.setMockInitialValues({});
    await ManualOrderStore.save('setlists.u1', ['b', 'a']);
    expect(await ManualOrderStore.load('setlists.u1'), ['b', 'a']);
    expect(await ManualOrderStore.load('setlists.u2'), isNull);
  });
}
