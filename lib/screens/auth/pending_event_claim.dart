import 'package:cloud_functions/cloud_functions.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/event_share_service.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';

/// Bind a share link to the account that just signed in or signed up, then
/// open the event. Login and register both end here, so a newcomer who opened
/// an event link and chose "Sign Up" keeps the link.
///
/// Every refusal the server can give is surfaced as itself: a link already
/// claimed by someone else, a revoked one, and the read-only demo account are
/// three different problems and one generic "failed" would hide which.
Future<void> claimPendingEvent(
  BuildContext context,
  String token,
  EventShareService service,
) async {
  try {
    final result = await service.claimShare(token);
    if (!context.mounted) return;
    final bandId = result['bandId'] as String? ?? '';
    final ownerUid = result['ownerUid'] as String?;
    final setlistId = result['setlistId'] as String? ?? '';
    if ((bandId.isEmpty && ownerUid == null) || setlistId.isEmpty) {
      context.go('/main/home');
      return;
    }
    // One go, not go-home-then-push: this screen unmounts on the go, and a
    // push issued in the same frame was dropped. The nested route still puts
    // the band's pages under the event for Back.
    if (bandId.isEmpty) {
      context.goNamed(
        'event-share',
        queryParameters: {'ownerUid': ownerUid, 'setlistId': setlistId},
      );
      return;
    }
    context.goNamed(
      'band-setlist-view',
      pathParameters: {'id': bandId, 'setlistId': setlistId},
    );
  } on FirebaseFunctionsException catch (e, stack) {
    if (!context.mounted) return;
    showAppSnackBar(context, switch (e.code) {
      'permission-denied' =>
        'That link has already been used, or is no longer valid.',
      'failed-precondition' =>
        'The demo account cannot join an event. Sign in with your own account.',
      _ => userMessage(
        e,
        what: 'Could not open that event.',
        stackTrace: stack,
      ),
    });
    context.go('/main/home');
  } catch (e, stack) {
    if (!context.mounted) return;
    showAppSnackBar(
      context,
      userMessage(e, what: 'Could not open that event.', stackTrace: stack),
    );
    context.go('/main/home');
  }
}
