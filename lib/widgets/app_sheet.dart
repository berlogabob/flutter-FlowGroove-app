import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/mono_pulse_theme.dart';

/// A sheet whose content draws its own Close button, so the shared one is left
/// out.
abstract interface class SheetWithClose {}

/// The app's one bottom sheet. It opens on the root navigator, so it covers the
/// bottom bar too; colour, shape and handle come from the theme.
///
/// Beside the handle is a Close button. [showClose] is false for content that
/// has one and cannot say so as a [SheetWithClose]. Content that passes
/// [showDragHandle] false draws [SheetHandle] itself.
///
/// A drag closes a sheet without asking its `PopScope`. Content that holds
/// unsaved work passes [enableDrag] false: then only a swipe on the handle
/// closes it, and that one asks.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool useSafeArea = true,
  bool showDragHandle = true,
  bool showClose = true,
  bool enableDrag = true,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  // A root sheet no longer leaves with the page that opened it (browser back,
  // a redirect), so it has to watch that page itself.
  final opener = ModalRoute.of(context);
  final router = opener?.settings is Page
      ? GoRouter.maybeOf(context)?.routerDelegate
      : null;
  ModalRoute<Object?>? sheet;
  void closeWithOpener() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final route = sheet;
      if (!opener!.isActive && route != null && route.isActive) {
        navigator.removeRoute(route);
      }
    });
  }

  router?.addListener(closeWithOpener);
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    enableDrag: enableDrag,
    // The handle is drawn here, to share its row with the Close button.
    showDragHandle: false,
    builder: (sheetContext) {
      sheet = ModalRoute.of(sheetContext);
      final content = builder(sheetContext);
      if (!showDragHandle) return content;
      return Stack(
        alignment: Alignment.topCenter,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: kMinInteractiveDimension),
            child: content,
          ),
          GestureDetector(
            onVerticalDragEnd: enableDrag
                ? null
                : (drag) {
                    if ((drag.primaryVelocity ?? 0) > 0) {
                      Navigator.maybePop(sheetContext);
                    }
                  },
            child: SheetHandle(
              showClose: showClose && content is! SheetWithClose,
            ),
          ),
        ],
      );
    },
  ).whenComplete(() => router?.removeListener(closeWithOpener));
}

/// The top row of a sheet: the drag handle, drawn as the theme draws the
/// framework's, and the Close button. Closing asks the route first, so a sheet
/// that holds unsaved work can hold back.
class SheetHandle extends StatelessWidget {
  const SheetHandle({this.showClose = true, super.key});

  final bool showClose;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: kMinInteractiveDimension,
    width: double.infinity,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Semantics(
          container: true,
          label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
          button: true,
          onTap: () => Navigator.maybePop(context),
          child: SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: Center(
              child: Container(
                width: MonoPulseSpacing.xxxl,
                height: MonoPulseSpacing.xs,
                decoration: BoxDecoration(
                  color: Theme.of(context).bottomSheetTheme.dragHandleColor,
                  borderRadius: BorderRadius.circular(MonoPulseRadius.xsmall),
                ),
              ),
            ),
          ),
        ),
        if (showClose)
          Positioned(
            right: MonoPulseSpacing.sm,
            child: IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.maybePop(context),
            ),
          ),
      ],
    ),
  );
}
