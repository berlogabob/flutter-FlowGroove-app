import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/live_session.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/live_session_providers.dart';
import '../../repositories/live_session_repository.dart';
import '../../theme/mono_pulse_theme.dart';
import '../app_filter_chip.dart';
import '../section_header.dart';

/// Remembers the last part picked, so a regular drummer is one tap less.
const jamRolePrefKey = 'live_jam_role';

/// Jam roster: "Your part" chips and "Who plays what" for one live session.
///
/// The host's part sits on the session doc; a follower's sits in the
/// session's `players` subcollection, refreshed while this is on screen and
/// removed when it goes away (the follower left).
class LiveRoster extends ConsumerStatefulWidget {
  const LiveRoster({required this.sessionId, this.host = false, super.key});

  final String sessionId;

  /// Shown to the host (share sheet): picking a part sets the session's
  /// host role instead of adding a player.
  final bool host;

  @override
  ConsumerState<LiveRoster> createState() => _LiveRosterState();
}

class _LiveRosterState extends ConsumerState<LiveRoster> {
  String? _role;
  Timer? _refresh;
  late final LiveSessionRepository _repository;
  String? _uid;

  @override
  void initState() {
    super.initState();
    _repository = ref.read(liveSessionRepositoryProvider);
    _uid = ref.read(firebaseAuthProvider).currentUser?.uid;
    unawaited(_restore());
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(jamRolePrefKey);
    if (!mounted || saved == null || !jamRoles.contains(saved)) return;
    if (widget.host) {
      final session = ref.read(liveSessionProvider(widget.sessionId)).value;
      if (session != null && session.hostRole.isNotEmpty) return;
    }
    await _pick(saved, remember: false);
  }

  Future<void> _pick(String role, {bool remember = true}) async {
    setState(() => _role = role);
    if (remember) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(jamRolePrefKey, role);
      // Left meanwhile: a part published now would stay on the roster.
      if (!mounted) return;
    }
    if (widget.host) {
      await ref.read(liveHostControllerProvider.notifier).setRole(role);
      return;
    }
    await _publish();
    if (!mounted) return;
    _refresh ??= Timer.periodic(LiveSession.heartbeatInterval, (_) {
      unawaited(_publish());
    });
  }

  Future<void> _publish() async {
    final uid = _uid;
    final role = _role;
    if (uid == null || role == null) return;
    try {
      await _repository.setPlayer(
        widget.sessionId,
        uid: uid,
        name: ref.read(appUserProvider).value?.displayName ?? '',
        role: role,
      );
    } catch (error) {
      debugPrint('Unable to publish jam part: $error');
    }
  }

  @override
  void dispose() {
    _refresh?.cancel();
    final uid = _uid;
    if (!widget.host && uid != null && _role != null) {
      unawaited(
        _repository.removePlayer(widget.sessionId, uid).catchError((
          Object error,
        ) {
          debugPrint('Unable to leave jam roster: $error');
        }),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(liveSessionProvider(widget.sessionId)).value;
    final players =
        ref.watch(livePlayersProvider(widget.sessionId)).value ?? const [];
    final clock = ref.read(serverClockProvider);
    final now = clock.serverNow(clock.offset ?? 0);
    final hostUid = session?.hostUid;
    final hostRole = session?.hostRole ?? '';
    final selected = widget.host && hostRole.isNotEmpty ? hostRole : _role;
    final roster = sortedRoster([
      if (session != null && session.hostRole.isNotEmpty)
        LivePlayer(
          uid: session.hostUid,
          name: session.hostName,
          role: session.hostRole,
        ),
      for (final player in players)
        if (player.uid != hostUid &&
            player.role.isNotEmpty &&
            !player.gone(now))
          player,
    ]);
    final secondary = MonoPulseTypography.bodyMedium.copyWith(
      color: context.mp.textSecondary,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader('Your part', style: SectionHeaderStyle.label),
        Wrap(
          spacing: MonoPulseSpacing.sm,
          runSpacing: MonoPulseSpacing.sm,
          children: [
            for (final role in jamRoles)
              AppFilterChip(
                label: role,
                selected: selected == role,
                onSelected: (_) => unawaited(_pick(role)),
              ),
          ],
        ),
        const SizedBox(height: MonoPulseSpacing.lg),
        const SectionHeader('Who plays what', style: SectionHeaderStyle.label),
        if (roster.isEmpty)
          Text('Nobody has picked a part yet', style: secondary),
        for (final player in roster)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: MonoPulseSpacing.xs),
            child: Row(
              children: [
                SizedBox(
                  width: MonoPulseSpacing.fabClearance,
                  child: Text(
                    player.role,
                    style: MonoPulseTypography.bodyLarge.copyWith(
                      color: context.mp.textPrimary,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    _label(player, hostUid),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: secondary,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  String _label(LivePlayer player, String? hostUid) {
    final name = player.name.isEmpty ? 'Player' : player.name;
    final tags = [
      if (player.uid == hostUid) 'host',
      if (player.uid == _uid) 'you',
    ];
    return tags.isEmpty ? name : '$name · ${tags.join(', ')}';
  }
}
