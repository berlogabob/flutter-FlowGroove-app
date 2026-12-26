import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../services/event_share_service.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';

/// Where a person goes after signing in or signing up: to the event link, live
/// link or band invite they opened before, in that order, or home.
Future<void> goToPendingTarget(BuildContext context, WidgetRef ref) async {
  // A share link is the most specific intent. Claiming binds the grant to this
  // uid; after that the security rules let them work directly.
  final tokens = ref.read(pendingEventTokenStoreProvider);
  final eventToken = await tokens.getPendingEventToken();
  if (!context.mounted) return;
  if (eventToken != null) {
    await claimPendingEvent(
      context,
      eventToken,
      ref.read(eventShareServiceProvider),
      tokens,
    );
    return;
  }
  final liveSession = await ref
      .read(pendingLiveSessionStoreProvider)
      .getAndClearPendingLiveSession();
  if (!context.mounted) return;
  if (liveSession != null) {
    context.go('/live?s=${Uri.encodeQueryComponent(liveSession)}');
    return;
  }
  final joinCode = await ref
      .read(pendingJoinCodeStoreProvider)
      .getAndClearPendingJoinCode();
  if (!context.mounted) return;
  context.go(
    joinCode == null
        ? '/main/home'
        : '/main/join-band?code=${Uri.encodeQueryComponent(joinCode)}',
  );
}

/// Bind a share link to the account that just signed in or signed up, then
/// open the event. Login and register both end here, so a newcomer who opened
/// an event link and chose "Sign Up" keeps the link.
///
/// Every refusal the server can give is surfaced as itself: a link already
/// claimed by someone else, a revoked one, and the read-only demo account are
/// three different problems and one generic "failed" would hide which. Any other
/// failure keeps the link in [tokens] and offers another try.
Future<void> claimPendingEvent(
  BuildContext context,
  String token,
  EventShareService service,
  PendingEventTokenStore tokens,
) async {
  // The page that asked is gone when the user taps "Try again".
  final navigator = GoRouter.of(context).routerDelegate.navigatorKey;
  void failed(Object error, StackTrace stack) {
    if (!context.mounted) return;
    showAppSnackBar(
      context,
      userMessage(error, what: 'Could not open that event.', stackTrace: stack),
      actionLabel: 'Try again',
      onAction: () {
        final page = navigator.currentContext;
        if (page != null) claimPendingEvent(page, token, service, tokens);
      },
    );
    context.go('/main/home');
  }

  try {
    final result = await service.claimShare(token);
    await tokens.clear();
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
    final refusal = switch (e.code) {
      'permission-denied' =>
        'That link has already been used, or is no longer valid.',
      'failed-precondition' =>
        'The demo account cannot join an event. Sign in with your own account.',
      'not-found' => 'That event could not be found. It may have been deleted.',
      _ => null,
    };
    if (refusal == null) return failed(e, stack);
    await tokens.clear();
    if (!context.mounted) return;
    showAppSnackBar(context, refusal);
    context.go('/main/home');
  } catch (e, stack) {
    failed(e, stack);
  }
}
