import 'package:flowgroove/widgets/app_badge.dart';
import 'package:flowgroove/widgets/app_card.dart';
import 'package:flowgroove/widgets/app_filter_chip.dart';
import 'package:flowgroove/widgets/custom_button.dart';
import 'package:flowgroove/widgets/custom_text_field.dart';
import 'package:flowgroove/widgets/user_avatar.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const Map<Type, String> kRenderKinds = {
  CustomButton: 'button',
  FilledButton: 'button',
  ElevatedButton: 'button',
  OutlinedButton: 'button',
  TextButton: 'button',
  AppFilterChip: 'chip',
  FilterChip: 'chip',
  ChoiceChip: 'chip',
  InputChip: 'chip',
  ActionChip: 'chip',
  Chip: 'chip',
  AppCard: 'card',
  Card: 'card',
  ListTile: 'tile',
  CustomTextField: 'input',
  TextField: 'input',
  IconButton: 'iconbtn',
  SwitchListTile: 'switchrow',
  FloatingActionButton: 'fab',
  AppBadge: 'badge',
  UserAvatar: 'avatar',
  CircleAvatar: 'avatar',
  Slider: 'slider',
  LinearProgressIndicator: 'progress',
  Checkbox: 'checkbox',
  Switch: 'switch',
  SegmentedButton: 'segmented',
  TabBar: 'tabs',
  AppBar: 'appbar',
  Divider: 'divider',
  AlertDialog: 'dialog',
  Dialog: 'dialog',
  SimpleDialog: 'dialog',
};

String? _kind(Widget widget) {
  if (widget is SegmentedButton) return 'segmented';
  // A floating SnackBar is a card over the screen (the frames draw it as one).
  if (widget is SnackBar) {
    return widget.behavior == SnackBarBehavior.floating ? 'card' : null;
  }
  return kRenderKinds[widget.runtimeType];
}

double roundHalf(double value) => (value * 2).round() / 2;

Map<String, Object?> dumpTree(WidgetTester tester) {
  final texts = <Map<String, Object?>>[];
  final kinds = <Map<String, Object?>>[];
  final screen =
      Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  for (final element in find.byWidgetPredicate((_) => true).evaluate()) {
    final widget = element.widget;
    final kind = _kind(widget);
    if (widget is! Text && kind == null) continue;
    final render = element.findRenderObject();
    if (render is! RenderBox || !render.hasSize || render.size.isEmpty)
      continue;
    final rect = render.localToGlobal(Offset.zero) & render.size;
    // A FittedBox in a zero-width slot (a sliver of a part at 360 px) yields a NaN
    // transform: nothing is painted, so it is not part of the screen.
    if (!rect.left.isFinite || !rect.top.isFinite) continue;
    var offscreen = !rect.overlaps(screen);
    if (widget is Text) {
      var hidden = false;
      var scrollable = false;
      element.visitAncestorElements((ancestor) {
        final widget = ancestor.widget;
        if ((widget is Opacity && widget.opacity == 0) ||
            (widget is Visibility && !widget.visible))
          hidden = true;
        if (widget is Scrollable) scrollable = true;
        // An avatar is its kind only: its initial is not a text label.
        if (_kind(widget) == 'avatar') hidden = true;
        // A snackbar's action is part of its card: the frames draw "Cut at bar 37 · Undo" as one text.
        if (widget is SnackBarAction) hidden = true;
        return true;
      });
      if (hidden || (offscreen && !scrollable)) continue;
      RenderObject child = render;
      var parent = child.parent;
      while (parent is RenderObject) {
        final clip = parent.describeApproximatePaintClip(child);
        if (clip != null) {
          final globalClip = MatrixUtils.transformRect(
            parent.getTransformTo(null),
            clip,
          );
          if (!rect.overlaps(globalClip)) {
            if (parent is RenderAbstractViewport && scrollable) {
              offscreen = true;
            } else {
              hidden = true;
              break;
            }
          }
        }
        child = parent;
        parent = parent.parent;
      }
      if (hidden) continue;
      final value = widget.data ?? widget.textSpan?.toPlainText() ?? '';
      if (value.trim().isNotEmpty) {
        texts.add({
          'v': value,
          'x': roundHalf(rect.left),
          'y': roundHalf(rect.top),
          'w': roundHalf(rect.width),
          'h': roundHalf(rect.height),
          if (offscreen) 'offscreen': true,
        });
      }
    }
    if (kind != null && !offscreen) {
      var nested = false;
      element.visitAncestorElements((ancestor) {
        final parent = ancestor.widget;
        // Kept in place but not drawn: no part of the screen, as for texts.
        if (parent is Visibility && !parent.visible) nested = true;
        final outer = _kind(parent);
        // SwitchListTile builds a ListTile: one switchrow, not also a tile.
        // SegmentedButton builds its segments from buttons: one segmented, not also buttons.
        if (outer == kind ||
            (kind == 'tile' && outer == 'switchrow') ||
            (kind != 'segmented' && outer == 'segmented') ||
            (kind != 'card' && parent is SnackBar))
          nested = true;
        return !nested;
      });
      if (!nested)
        kinds.add({
          'kind': kind,
          'x': roundHalf(rect.left),
          'y': roundHalf(rect.top),
        });
    }
  }
  int compare(Map<String, Object?> a, Map<String, Object?> b) {
    final y = (a['y'] as num).compareTo(b['y'] as num);
    if (y != 0) return y;
    final x = (a['x'] as num).compareTo(b['x'] as num);
    return x != 0
        ? x
        : (a['v'] as String? ?? '').compareTo(b['v'] as String? ?? '');
  }

  texts.sort(compare);
  kinds.sort(compare);
  return {'texts': texts, 'kinds': kinds};
}
