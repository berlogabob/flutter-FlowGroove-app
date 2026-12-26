import 'package:material_ui/material_ui.dart';

import '../../models/band.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/member_label.dart';
import '../../utils/music_role_icon.dart';
import '../../widgets/menu_items_scope.dart';
import '../../widgets/user_avatar.dart';

/// The permission role the database goes by: the band's uid arrays, never
/// `members[].role`, which can drift.
String bandRoleOf(Band band, String uid) {
  if (band.adminUids.contains(uid)) return BandMember.roleAdmin;
  if (band.editorUids.contains(uid)) return BandMember.roleEditor;
  return BandMember.roleViewer;
}

String formatBandRole(String role) => switch (role) {
  BandMember.roleAdmin => 'Admin',
  BandMember.roleEditor => 'Editor',
  _ => 'Viewer',
};

/// One row of a band's member list.
class BandMemberTile extends StatelessWidget {
  const BandMemberTile({
    required this.member,
    required this.role,
    this.onTap,
    this.trailing,
    super.key,
  });

  final BandMember member;

  /// See [bandRoleOf].
  final String role;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final name = memberLabel(
      displayName: member.displayName,
      email: member.email,
    );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
      leading: UserAvatar(photoURL: null, displayName: name, radius: 20),
      title: Text(
        name,
        style: TextStyle(
          // ds-allow: colour and weight only, the tile sets the size
          color: context.mp.textPrimary,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            formatBandRole(role),
            style: TextStyle(
              color: context.mp.textSecondary,
            ), // ds-allow: colour only, the tile sets the size
          ),
          if (member.musicRoles.isNotEmpty) ...[
            const SizedBox(height: MonoPulseSpacing.xs),
            Wrap(
              spacing: MonoPulseSpacing.xs,
              runSpacing: MonoPulseSpacing.xs,
              children: member.musicRoles.map((role) {
                return Chip(
                  label: Text(
                    MusicRoleIcon.getDisplayWithIcon(role),
                    style: MonoPulseTypography.labelSmall,
                  ),
                  padding: EdgeInsets.zero,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  backgroundColor: MonoPulseColors.accentOrange10,
                  labelStyle: const TextStyle(
                    // ds-allow: colour only, the chip label sets the size
                    color: MonoPulseColors.accentOrange,
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
      trailing: trailing,
    );
  }
}

/// Read-only list of band members with their permission and music roles.
class BandMembersScreen extends StatelessWidget {
  const BandMembersScreen({required this.band, super.key});

  final Band band;

  @override
  Widget build(BuildContext context) {
    // Pushed branch child: title is published for the shell's bottom bar
    // ([← Back] [title] [⋮ Menu]); there is no top app bar.
    return MenuScopePublisher(
      data: MenuScopeData(title: '${band.name} Members'),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: band.members.isEmpty
              ? Center(
                  child: Text(
                    'No members found',
                    style: TextStyle(color: context.mp.textSecondary),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(MonoPulseSpacing.lg),
                  itemCount: band.members.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final member = band.members[index];
                    final role = bandRoleOf(band, member.uid);
                    return BandMemberTile(
                      member: member,
                      role: role,
                      trailing: role == BandMember.roleAdmin
                          ? const Icon(
                              Icons.star,
                              color: MonoPulseColors.accentOrange,
                              size: 18,
                            )
                          : null,
                    );
                  },
                ),
        ),
      ),
    );
  }
}
