import 'package:shared_preferences/shared_preferences.dart';

/// Device-local "Manual order" for lists whose documents carry no order
/// field (setlist lists). Stores ids only, so the live stream still supplies
/// fresh data and a reorder never rewrites a document.
class ManualOrderStore {
  const ManualOrderStore._();

  static String _prefKey(String key) => 'manual_order.$key';

  static Future<List<String>?> load(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_prefKey(key));
  }

  static Future<void> save(String key, List<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_prefKey(key), ids);
  }

  /// [items] in stored [order]. Items the order doesn't know yet (new since
  /// the last reorder) keep their stream order, ahead of the known ones, so
  /// a fresh setlist shows up at the top as it does without an order.
  static List<T> apply<T>(
    List<T> items,
    List<String> order,
    String Function(T) idOf,
  ) {
    final rank = {for (var i = 0; i < order.length; i++) order[i]: i};
    final unknown = [
      for (final item in items)
        if (!rank.containsKey(idOf(item))) item,
    ];
    final known = [
      for (final item in items)
        if (rank.containsKey(idOf(item))) item,
    ]..sort((a, b) => rank[idOf(a)]!.compareTo(rank[idOf(b)]!));
    return [...unknown, ...known];
  }

  /// Moves `visible[oldIndex]` to where `visible[newIndex]` sits in [full].
  /// [visible] may be a filtered subset of [full]; hidden ids keep their
  /// places. [newIndex] is the item's final index (onReorderItem semantics).
  static List<String> moveVisible(
    List<String> full,
    List<String> visible,
    int oldIndex,
    int newIndex,
  ) {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        newIndex < 0 ||
        oldIndex >= visible.length ||
        newIndex >= visible.length) {
      return full;
    }
    final moved = visible[oldIndex];
    final target = visible[newIndex];
    final out = List.of(full)..remove(moved);
    final at = out.indexOf(target);
    if (at < 0) return full;
    out.insert(newIndex > oldIndex ? at + 1 : at, moved);
    return out;
  }
}
