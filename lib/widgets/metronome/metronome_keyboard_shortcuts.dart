import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/data/metronome_provider.dart';

/// Keyboard layer for the metronome and Concert Mode (UX audit P3-5).
///
/// Space plays or pauses, Arrow Up / `+` raise the tempo by 1 BPM and
/// Arrow Down / `-` lower it (hold Shift with an arrow for 5). The keys
/// reach this widget
/// while focus is inside [child], before the app-wide Space-activates and
/// arrow-traversal shortcuts. A focused text field keeps its keys. The
/// widget takes focus when it first shows and again when its shell tab
/// comes back to the front.
class MetronomeKeyboardShortcuts extends ConsumerStatefulWidget {
  const MetronomeKeyboardShortcuts({required this.child, super.key});

  final Widget child;

  /// Big tempo step when Shift is held.
  static const int shiftStep = 5;

  @override
  ConsumerState<MetronomeKeyboardShortcuts> createState() =>
      _MetronomeKeyboardShortcutsState();
}

class _MetronomeKeyboardShortcutsState
    extends ConsumerState<MetronomeKeyboardShortcuts> {
  final _node = FocusNode(debugLabel: 'MetronomeKeyboardShortcuts');
  bool? _onStage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onStage = TickerMode.valuesOf(context).enabled;
    if (onStage && _onStage == false) {
      // Back to the front of the shell: take focus unless the user is
      // typing somewhere else.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_typing(FocusManager.instance.primaryFocus)) {
          _node.requestFocus();
        }
      });
    }
    _onStage = onStage;
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  static bool _typing(FocusNode? node) {
    final focused = node?.context;
    if (focused == null) return false;
    return focused.widget is EditableText ||
        focused.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || _typing(FocusManager.instance.primaryFocus)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    // Shift is how most layouts type '+', so only the arrows take the big step.
    final isArrow =
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown;
    final step = isArrow && HardwareKeyboard.instance.isShiftPressed
        ? MetronomeKeyboardShortcuts.shiftStep
        : 1;
    final metronome = ref.read(metronomeProvider.notifier);
    if (key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) metronome.toggle();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      metronome.adjustTempoFine(step);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      metronome.adjustTempoFine(-step);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _node,
      autofocus: true,
      onKeyEvent: _onKey,
      child: widget.child,
    );
  }
}
