import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../models/band.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../services/save_state.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/member_label.dart';
import '../../utils/music_role_icon.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_badge.dart';
import '../../widgets/app_menu_sheet.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/menu_items_scope.dart';
import '../../widgets/role_picker_widget.dart';
import '../../widgets/share_sheet.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/custom_text_field.dart';
import 'band_members_screen.dart';

class BandAboutScreen extends ConsumerStatefulWidget {
  const BandAboutScreen({required this.band, super.key});
  final Band band;

  @override
  ConsumerState<BandAboutScreen> createState() => _BandAboutScreenState();
}

class _BandAboutScreenState extends ConsumerState<BandAboutScreen> {
  late Band _band;
  bool _isEditing = false;
  late TextEditingController _descriptionController;
  late List<String> _tags;

  final List<String> _availableTags = [
    'rock',
    'pop',
    'jazz',
    'blues',
    'metal',
    'folk',
    'country',
    'reggae',
    'funk',
    'r&b',
    'cover band',
    'original',
    'tribute',
    'wedding',
    'bar',
    'live',
    'studio',
  ];

  @override
  void initState() {
    super.initState();
    _band = widget.band;
    _descriptionController = TextEditingController(
      text: _band.description ?? '',
    );
    _tags = List<String>.from(_band.tags);
  }

  @override
  void didUpdateWidget(BandAboutScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // BandRouteResolver re-delivers the live band on every stream emission;
    // adopt it so renames/member changes made elsewhere show up (#91). While
    // editing, leave the description/tags buffers alone.
    _band = widget.band;
    if (!_isEditing) {
      _descriptionController.text = _band.description ?? '';
      _tags = List<String>.from(_band.tags);
    }
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canManageMembers = ref.watch(isBandAdminProvider(_band.id));
    // Edit/Save write the band doc (name/description/tags), which Firestore
    // rules reserve for band ADMINS — gate on the admin arrays, not the
    // members[].role snapshot (drift-prone) and not the editor role.
    final isAdmin = ref.watch(isBandAdminProvider(_band.id));
    // Pushed branch child: title + actions are published for the shell's
    // bottom bar ([← Back] [title] [⋮ Menu]); the top bar is title-only.
    return MenuScopePublisher(
      data: MenuScopeData(
        title: 'About ${_band.name}',
        items: [
          if (isAdmin) ...[
            AppMenuItem(
              icon: _isEditing ? Icons.close : Icons.edit_outlined,
              label: _isEditing ? 'Cancel' : 'Edit',
              onTap: _toggleEdit,
            ),
            if (_isEditing)
              AppMenuItem(
                icon: Icons.save_outlined,
                label: 'Save',
                onTap: _saveChanges,
              ),
          ],
          AppMenuItem(
            icon: Icons.share_outlined,
            label: 'Share Band',
            onTap: () => _shareBand(context),
          ),
        ],
      ),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.all(MonoPulseSpacing.lg),
            children: [
              _buildBandInfo(),
              const SizedBox(height: MonoPulseSpacing.xxl),
              _buildDescriptionSection(),
              const SizedBox(height: MonoPulseSpacing.xxl),
              _buildTagsSection(),
              const SizedBox(height: MonoPulseSpacing.xxl),
              _buildMembersSection(canManageMembers),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBandInfo() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 32,
                  backgroundColor: MonoPulseColors.accentOrange,
                  child: Text(
                    _band.name.isNotEmpty ? _band.name[0].toUpperCase() : '?',
                    style: MonoPulseTypography.headlineLarge.copyWith(
                      color: context.mp.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: MonoPulseSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _band.name,
                        style: MonoPulseTypography.headlineMedium.copyWith(
                          color: context.mp.textPrimary,
                        ),
                      ),
                      const SizedBox(height: MonoPulseSpacing.xs),
                      Text(
                        'Created ${_formatDate(_band.createdAt)}',
                        style: MonoPulseTypography.bodyMedium.copyWith(
                          color: context.mp.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: MonoPulseSpacing.lg),
            Wrap(
              spacing: MonoPulseSpacing.sm,
              runSpacing: MonoPulseSpacing.sm,
              children: [
                _buildInfoChip(
                  icon: Icons.people_outline,
                  label: _band.members.length == 1
                      ? '1 member'
                      : '${_band.members.length} members',
                  onTap: () => context.pushNamed(
                    'band-members',
                    pathParameters: {'id': _band.id},
                    extra: _band,
                  ),
                ),
                if (_band.inviteCode != null && _band.inviteCode!.isNotEmpty)
                  _buildInfoChip(
                    icon: Icons.qr_code,
                    label: 'Invite: ${_band.inviteCode}',
                    onTap: () => context.pushNamed(
                      'band-invite',
                      pathParameters: {'id': _band.id},
                      extra: _band,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoChip({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
  }) {
    final chip = AppBadge(
      label: label,
      icon: icon,
      trailingIcon: onTap == null ? null : Icons.chevron_right,
    );
    if (onTap == null) return chip;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(MonoPulseRadius.huge),
      // The badge stays as drawn; only the area that takes a tap grows.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Center(widthFactor: 1, child: chip),
      ),
    );
  }

  Widget _buildDescriptionSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.description_outlined, size: 20),
                const SizedBox(width: MonoPulseSpacing.sm),
                Text(
                  'Description',
                  style: MonoPulseTypography.headlineSmall.copyWith(
                    color: context.mp.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            if (_isEditing)
              TextField(
                controller: _descriptionController,
                maxLines: 4,
                decoration: const InputDecoration(
                  hintText: 'Enter band description...',
                  border: OutlineInputBorder(),
                ),
              ).namedByHint
            else
              Text(
                _band.description?.isNotEmpty == true
                    ? _band.description!
                    : 'No description yet',
                style: TextStyle(
                  color: _band.description?.isNotEmpty == true
                      ? context.mp.textPrimary
                      : context.mp.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTagsSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.label_outline, size: 20),
                const SizedBox(width: MonoPulseSpacing.sm),
                Text(
                  'Tags',
                  style: MonoPulseTypography.headlineSmall.copyWith(
                    color: context.mp.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            if (_isEditing) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                // The band's own tags too, so they can be taken off.
                children: {..._availableTags, ..._opened.tags, ..._tags}.map((
                  tag,
                ) {
                  final isSelected = _tags.contains(tag);
                  return FilterChip(
                    label: Text(tag),
                    labelStyle: isSelected
                        ? const TextStyle(color: MonoPulseColors.charcoal)
                        : null,
                    side: isSelected
                        ? BorderSide(color: context.mp.borderStrong)
                        : null,
                    selected: isSelected,
                    onSelected: (selected) {
                      setState(() {
                        if (selected) {
                          _tags.add(tag);
                        } else {
                          _tags.remove(tag);
                        }
                      });
                    },
                  );
                }).toList(),
              ),
            ] else ...[
              if (_tags.isEmpty)
                Text(
                  'No tags yet',
                  style: TextStyle(color: context.mp.textSecondary),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _tags
                      .map(
                        (tag) => Chip(
                          label: Text(tag),
                          backgroundColor: MonoPulseColors.accentOrange10,
                          labelStyle: const TextStyle(
                            color: MonoPulseColors.accentOrange,
                          ),
                        ),
                      )
                      .toList(),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMembersSection(bool canManageMembers) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.people, size: 20),
                    const SizedBox(width: MonoPulseSpacing.sm),
                    Text(
                      'Members',
                      style: MonoPulseTypography.headlineSmall.copyWith(
                        color: context.mp.textPrimary,
                      ),
                    ),
                  ],
                ),
                Text(
                  '${_band.members.length}',
                  style: TextStyle(
                    color: context.mp.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            if (_band.members.isEmpty)
              Text(
                'No members found',
                style: TextStyle(color: context.mp.textSecondary),
              )
            else
              for (final member in _band.members)
                BandMemberTile(
                  member: member,
                  role: _effectiveRole(member),
                  onTap: canManageMembers
                      ? () => _showMemberActions(member.uid)
                      : null,
                  trailing: canManageMembers
                      ? Icon(
                          Icons.more_vert,
                          color: context.mp.textSecondary,
                          size: 20,
                        )
                      : null,
                ),
            if (canManageMembers) ...[
              const SizedBox(height: MonoPulseSpacing.xs),
              Text(
                'You are an admin — tap a member to manage their role.',
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: context.mp.textTertiary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Band? get _liveBand => ref
      .read(bandsProvider)
      .asData
      ?.value
      .where((band) => band.id == _band.id)
      .firstOrNull;

  /// Count live array admins so legacy member roles cannot bypass protection.
  int get _adminCount => _liveBand?.adminUids.length ?? 0;

  String _effectiveRole(BandMember member) =>
      bandRoleOf(_liveBand ?? _band, member.uid);

  /// The member as the band has them now. The list can change while a sheet or
  /// dialog is open, so people are followed by uid, never by position.
  BandMember? _member(String uid) {
    if (!mounted) return null;
    final member = _band.members.where((m) => m.uid == uid).firstOrNull;
    if (member == null) _showMessage('That person is no longer in the band.');
    return member;
  }

  /// Shows the admin management sheet for one member.
  Future<void> _showMemberActions(String uid) async {
    final member = _member(uid);
    if (member == null) return;
    final name = memberLabel(
      displayName: member.displayName,
      email: member.email,
    );

    await showAppSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(MonoPulseSpacing.lg),
                child: Text(
                  name,
                  style: MonoPulseTypography.headlineSmall.copyWith(
                    color: context.mp.textPrimary,
                  ),
                ),
              ),
              for (final role in const [
                BandMember.roleAdmin,
                BandMember.roleEditor,
                BandMember.roleViewer,
              ])
                ListTile(
                  selected: _effectiveRole(member) == role,
                  selectedColor: MonoPulseColors.charcoal,
                  selectedTileColor: MonoPulseColors.stone,
                  leading: Icon(
                    _effectiveRole(member) == role
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: _effectiveRole(member) == role
                        ? MonoPulseColors.charcoal
                        : context.mp.textSecondary,
                  ),
                  title: Text('${formatBandRole(role)} role'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _changeMemberRole(uid, role);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.music_note_outlined),
                title: const Text('Edit music roles'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _editMemberMusicRoles(uid);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.person_remove_outlined,
                  color: MonoPulseColors.error,
                ),
                title: const Text(
                  'Remove from band',
                  style: TextStyle(color: MonoPulseColors.error),
                ),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _removeMember(uid);
                },
              ),
              const SizedBox(height: MonoPulseSpacing.sm),
            ],
          ),
        );
      },
    );
  }

  Future<void> _changeMemberRole(String uid, String newRole) async {
    final member = _member(uid);
    if (member == null) return;
    if (!ref.read(isBandAdminProvider(_band.id))) return;
    if (_effectiveRole(member) == newRole) return;

    // Don't allow demoting the last admin (would lock out member management).
    if (_effectiveRole(member) == BandMember.roleAdmin &&
        newRole != BandMember.roleAdmin &&
        _adminCount <= 1) {
      _showMessage('A band must keep at least one admin.');
      return;
    }

    await _applyMemberChange(
      () => ref
          .read(bandFunctionServiceProvider)
          .setMemberRole(
            bandId: _band.id,
            targetUid: member.uid,
            role: newRole,
          ),
      (members) => [
        for (final m in members) m.uid == uid ? m.copyWith(role: newRole) : m,
      ],
      'Updated role to ${formatBandRole(newRole)}',
    );
  }

  Future<void> _editMemberMusicRoles(String uid) async {
    var member = _member(uid);
    if (member == null) return;
    final result = await showRolePicker(
      context: context,
      currentRoles: member.musicRoles,
      title: 'Music roles',
    );
    if (result == null) return;

    member = _member(uid);
    if (member == null) return;

    final normalized = MusicRoleIcon.normalizeKeys(result);
    await _applyMemberChange(
      () => ref
          .read(bandFunctionServiceProvider)
          .setMemberMusicRoles(
            bandId: _band.id,
            targetUid: uid,
            musicRoles: normalized,
          ),
      (members) => [
        for (final m in members)
          m.uid == uid ? m.copyWith(musicRoles: normalized) : m,
      ],
      'Updated music roles',
    );
  }

  Future<void> _removeMember(String uid) async {
    if (!ref.read(isBandAdminProvider(_band.id))) return;
    final member = _member(uid);
    if (member == null) return;

    if (_effectiveRole(member) == BandMember.roleAdmin && _adminCount <= 1) {
      _showMessage('You cannot remove the last admin.');
      return;
    }

    final name = memberLabel(
      displayName: member.displayName,
      email: member.email,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => ConfirmationDialog(
        title: 'Remove member',
        message: 'Remove $name from "${_band.name}"?',
        confirmLabel: 'Remove',
        icon: Icons.person_remove_outlined,
      ),
    );
    if (confirmed != true || _member(uid) == null) return;

    await _applyMemberChange(
      () => ref
          .read(bandFunctionServiceProvider)
          .removeMember(bandId: _band.id, targetUid: member.uid),
      (members) => [
        for (final m in members)
          if (m.uid != uid) m,
      ],
      'Removed $name',
    );
  }

  /// Runs an admin member mutation server-side (callable Cloud Function), then
  /// optimistically reflects [change] locally and refreshes the band list.
  ///
  /// The function rewrites the shared `bands/{id}` doc and its derived UID
  /// arrays atomically, and (for removals) cleans up the member's personal
  /// band reference — which client-side rules would not permit cross-user.
  Future<void> _applyMemberChange(
    Future<void> Function() action,
    List<BandMember> Function(List<BandMember> members) change,
    String successMessage,
  ) async {
    try {
      await action();
      if (mounted) {
        setState(() => _band = _band.copyWith(members: change(_band.members)));
        ref.invalidate(bandsProvider);
        _showMessage(successMessage);
      }
    } catch (e, stack) {
      if (mounted) {
        _showMessage(
          userMessage(e, what: 'Could not save the change.', stackTrace: stack),
        );
      }
    }
  }

  void _showMessage(String message) {
    showAppSnackBar(context, message);
  }

  void _toggleEdit() {
    setState(() {
      _isEditing = !_isEditing;
      if (_isEditing) {
        _opened = _band;
        _saveId = const Uuid().v4();
      } else {
        _descriptionController.text = _band.description ?? '';
        _tags = List<String>.from(_band.tags);
      }
    });
  }

  /// The band as it was when editing started.
  late Band _opened;

  /// One per editing session, see [Saves.save].
  late String _saveId;

  Future<void> _saveChanges() async {
    final user = ref.read(currentUserProvider).value;
    if (user == null) return;

    final original = _opened;
    final text = _descriptionController.text;
    final description = text == (original.description ?? '')
        ? original.description
        : text;
    final tags = [..._tags];
    final edited = original.copyWith(description: description, tags: tags);
    final service = ref.read(firestoreProvider);

    // Only what was changed here, on the shared `bands/{id}` document (the
    // one every member watches).
    final result = await ref
        .read(savesProvider.notifier)
        .save(
          account: user.uid,
          id: _saveId,
          what: 'Band "${original.name}"',
          text: [?description, tags.join(', ')].join('\n'),
          write: () =>
              service.saveBandEdit(edited, original: original, uid: user.uid),
        );
    if (!mounted) return;
    if (result.state == SaveState.notSaved) {
      showAppSnackBar(context, result.message);
      return;
    }
    setState(() {
      // What was left alone stays as the band has it now.
      _band = _band.copyWith(
        description: description == original.description
            ? _band.description
            : description,
        tags: listEquals(tags, original.tags) ? _band.tags : tags,
      );
      _descriptionController.text = _band.description ?? '';
      _tags = [..._band.tags];
      _isEditing = false;
    });
    showAppSnackBar(
      context,
      result.state == SaveState.synced
          ? 'Band updated successfully'
          : result.message,
    );
  }

  Future<void> _shareBand(BuildContext context) async {
    final inviteCode = _band.inviteCode;
    if (inviteCode == null || inviteCode.isEmpty) {
      showAppSnackBar(context, 'No invite code available for this band');
      return;
    }

    const String domain = 'flowgroove.app';

    final shareText =
        'Join my band "${_band.name}" on FlowGroove!\n\n'
        'Use invite code: $inviteCode\n\n'
        'Or click the link: https://$domain/join?code=$inviteCode';

    try {
      await SharePlus.instance.share(
        ShareParams(
          text: shareText,
          subject: 'Join my band "${_band.name}" on FlowGroove',
          sharePositionOrigin: shareOrigin(context),
        ),
      );
    } catch (e, stack) {
      if (context.mounted) {
        showAppSnackBar(
          context,
          userMessage(e, what: 'Could not share.', stackTrace: stack),
        );
      }
    }
  }

  String _formatDate(DateTime date) {
    final now = DateTime.now();
    final diff = now.difference(date);

    if (diff.inDays == 0) {
      return 'today';
    } else if (diff.inDays == 1) {
      return 'yesterday';
    } else if (diff.inDays < 7) {
      return '${diff.inDays} days ago';
    } else if (diff.inDays < 30) {
      return '${(diff.inDays / 7).floor()} weeks ago';
    } else {
      return DateFormat.yMMMd().format(date);
    }
  }
}
