import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/live_session.dart';
import '../../providers/live_session_providers.dart';
import '../../theme/mono_pulse_theme.dart';
import '../app_badge.dart';

/// "Live now": a band member's way into a session someone in the band is
/// hosting on one of its events, without needing the link. Shows nothing when
/// no such session is live, like the Continue card above it on Home.
///
/// With [setlistId] it shows only that event's session (band setlist page,
/// rehearsal).
class LiveNowCard extends ConsumerWidget {
  const LiveNowCard({super.key, this.setlistId});

  final String? setlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = [
      for (final session
          in ref.watch(myLiveSessionsProvider).asData?.value ??
              const <BandLiveSession>[])
        if (setlistId == null || session.setlistId == setlistId) session,
    ];
    if (sessions.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (final session in sessions)
          _LiveNowTile(session, showBand: setlistId == null),
      ],
    );
  }
}

class _LiveNowTile extends StatelessWidget {
  const _LiveNowTile(this.session, {required this.showBand});

  final BandLiveSession session;

  /// On the band's own pages the band goes without saying.
  final bool showBand;

  @override
  Widget build(BuildContext context) {
    final title = session.setlistName.isEmpty
        ? 'Live now'
        : 'Live now · ${session.setlistName}';
    final subtitle = [
      if (session.hostName.isNotEmpty) '${session.hostName} is playing',
      if (showBand && session.bandName.isNotEmpty) session.bandName,
    ].join(' · ');
    void join() =>
        context.push('/live?s=${Uri.encodeQueryComponent(session.sessionId)}');
    return Semantics(
      onTap: join,
      label: 'Join live: $title${subtitle.isEmpty ? '' : ', $subtitle'}',
      button: true,
      excludeSemantics: true,
      child: Card(
        child: ListTile(
          leading: const AppBadge.solid(
            label: 'LIVE',
            color: MonoPulseColors.accentOrange,
            labelColor: MonoPulseColors.charcoal,
          ),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: subtitle.isEmpty
              ? null
              : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Text(
            'Join',
            style: MonoPulseTypography.labelLarge.copyWith(
              color: context.mp.textPrimary,
            ),
          ),
          onTap: join,
        ),
      ),
    );
  }
}
