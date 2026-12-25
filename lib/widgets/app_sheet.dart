import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The app's one bottom sheet. It opens on the root navigator, so it covers the
/// bottom bar too; colour, shape and handle come from the theme.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool useSafeArea = true,
  bool showDragHandle = true,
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
    showDragHandle: showDragHandle,
    builder: (sheetContext) {
      sheet = ModalRoute.of(sheetContext);
      return builder(sheetContext);
    },
  ).whenComplete(() => router?.removeListener(closeWithOpener));
}
