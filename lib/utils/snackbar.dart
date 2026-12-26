import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/analytics_service.dart';
import '../theme/mono_pulse_theme.dart';

/// Root messenger, registered on the MaterialApp in main.dart. Lets code that
/// runs after its screen was popped/disposed (auto-saves, fire-and-forget
/// writes) still surface a failure to the user.
final rootScaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Shows a snackbar on the root messenger — safe to call without a
/// BuildContext and after the originating screen is gone. No-ops when no
/// MaterialApp carries [rootScaffoldMessengerKey] (bare-widget tests).
void showGlobalSnackBar(
  String message, {
  bool error = false,
  Color? backgroundColor,
  Duration duration = const Duration(seconds: 4),
}) {
  final messenger = rootScaffoldMessengerKey.currentState;
  if (messenger == null) return;
  _hideUnlessUndoPending(messenger);
  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor:
          backgroundColor ?? (error ? MonoPulseColors.error : null),
      duration: duration,
    ),
  );
}

/// Shows a MonoPulse-styled snackbar with [message].
///
/// Pass [error]: true for error styling. Pass [actionLabel] and [onAction] to
/// render a snackbar action (e.g., for single-level undo). When an action is
/// provided, the snackbar duration is ~5s; otherwise it uses the default.
/// Replaces the ~scores of inline
/// `ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(...)))`
/// call sites.
///
/// [analyticsAction] is an optional short id (e.g. 'section_delete') logged
/// as `undo_shown`/`undo_used` when an action is present — callers that don't
/// pass it skip analytics for that snackbar (not every actioned snackbar is
/// an undo).
void showAppSnackBar(
  BuildContext context,
  String message, {
  bool error = false,
  String? actionLabel,
  VoidCallback? onAction,
  String? analyticsAction,
}) {
  if (actionLabel != null && analyticsAction != null) {
    AnalyticsService.logUndoShown(action: analyticsAction);
  }
  // A sheet covers every Scaffold's snackbar, so a message raised from inside
  // one is drawn over it instead.
  final route = ModalRoute.of(context);
  if (actionLabel == null &&
      route is ModalBottomSheetRoute &&
      route.isCurrent) {
    _showOverSheet(context, message, error: error);
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  _hideUnlessUndoPending(messenger);
  final hasAction = actionLabel != null && onAction != null;
  final controller = messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: error ? MonoPulseColors.error : null,
      duration: actionLabel != null
          ? const Duration(seconds: 5)
          : const Duration(seconds: 4),
      // A message with an action otherwise stays until it is dismissed: past
      // the time its Undo still works, with every later message behind it.
      persist: false,
      action: actionLabel != null && onAction != null
          ? SnackBarAction(
              label: actionLabel,
              onPressed: () {
                if (analyticsAction != null) {
                  AnalyticsService.logUndoUsed(action: analyticsAction);
                }
                onAction();
              },
            )
          : null,
    ),
  );
  if (hasAction) {
    _pendingUndo[messenger] = (_pendingUndo[messenger] ?? 0) + 1;
    controller.closed.whenComplete(() {
      _pendingUndo[messenger] = (_pendingUndo[messenger] ?? 1) - 1;
    });
  }
}

OverlayEntry? _sheetMessage;

void _showOverSheet(
  BuildContext context,
  String message, {
  required bool error,
}) {
  if (_sheetMessage?.mounted ?? false) _sheetMessage!.remove();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _SheetMessage(
      message: message,
      error: error,
      onDone: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  _sheetMessage = entry;
  Overlay.of(context, rootOverlay: true).insert(entry);
}

class _SheetMessage extends StatefulWidget {
  const _SheetMessage({
    required this.message,
    required this.error,
    required this.onDone,
  });

  final String message;
  final bool error;
  final VoidCallback onDone;

  @override
  State<_SheetMessage> createState() => _SheetMessageState();
}

class _SheetMessageState extends State<_SheetMessage> {
  // Cancelled with the widget, so nothing fires after the app is gone.
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 4), widget.onDone);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Semantics(
          liveRegion: true,
          child: SnackBar(
            content: Text(widget.message),
            // Nothing to keep clear over a sheet: full width, as before.
            behavior: SnackBarBehavior.fixed,
            backgroundColor: widget.error ? MonoPulseColors.error : null,
            animation: kAlwaysCompleteAnimation,
          ),
        ),
      ),
    ),
  );
}

/// Action snackbars (Undo) still showing or queued, per messenger.
final _pendingUndo = Expando<int>('pendingUndo');

/// Replaces the visible snackbar, except while an Undo is pending: hiding it
/// would make the delete it offers to revert permanent. The new snackbar then
/// queues behind it instead.
void _hideUnlessUndoPending(ScaffoldMessengerState messenger) {
  if ((_pendingUndo[messenger] ?? 0) > 0) return;
  messenger.hideCurrentSnackBar();
}
