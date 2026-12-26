/// Role picker modal widget for selecting music roles.
///
/// Features:
/// - Search field with real-time filtering
/// - Popular roles grid (adaptive column count)
/// - Custom role input
/// - Selected roles as removable chips
/// - Responsive layout (2-5 columns based on screen width)
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme/mono_pulse_theme.dart';
import '../utils/music_role_icon.dart';
import 'custom_button.dart';

/// Modal dialog for picking music roles.
///
/// Returns the updated list of role keys, or null if cancelled.
Future<List<String>?> showRolePicker({
  required BuildContext context,
  required List<String> currentRoles,
  String? title,
}) {
  return showDialog<List<String>>(
    context: context,
    builder: (context) =>
        RolePickerDialog(currentRoles: currentRoles, title: title),
  );
}

/// Role picker dialog.
class RolePickerDialog extends StatefulWidget {
  const RolePickerDialog({required this.currentRoles, super.key, this.title});
  final List<String> currentRoles;
  final String? title;

  @override
  State<RolePickerDialog> createState() => _RolePickerDialogState();
}

class _RolePickerDialogState extends State<RolePickerDialog> {
  late List<String> _selectedRoles;
  String _searchQuery = '';
  final _textController = TextEditingController();

  /// Save was tapped with a new role typed but not added.
  bool _notAdded = false;

  @override
  void initState() {
    super.initState();
    _selectedRoles = List.from(widget.currentRoles);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _toggleRole(String role) {
    setState(() {
      // A search that led to this role is done with.
      _clearText();
      if (_selectedRoles.contains(role)) {
        _selectedRoles.remove(role);
      } else {
        _selectedRoles.add(role);
      }
    });
  }

  void _clearText() {
    _textController.clear();
    _searchQuery = '';
    _notAdded = false;
  }

  /// The built-in or already picked role that [text] names, if any.
  String? _matching(String text) {
    String name(String role) =>
        MusicRoleIcon.getDisplayName(role).toLowerCase();
    final key = MusicRoleIcon.normalizeKeys([text]).firstOrNull;
    for (final role in [..._selectedRoles, ...MusicRoleIcon.popularRoles]) {
      if (MusicRoleIcon.normalizeKeys([role]).firstOrNull == key ||
          name(role) == text.trim().toLowerCase()) {
        return role;
      }
    }
    return null;
  }

  /// Picks [role] if it is not picked yet.
  void _pick(String role) {
    setState(() {
      _clearText();
      if (!_selectedRoles.contains(role)) _selectedRoles.add(role);
    });
  }

  void _save() {
    final typed = _textController.text.trim();
    final match = typed.isEmpty ? null : _matching(typed);
    // A search that matches part of a name is not a new role; anything else
    // typed would be lost without a word.
    if (match != null) {
      _pick(match);
    } else if (typed.isNotEmpty && _filteredPopular.isEmpty) {
      setState(() => _notAdded = true);
      return;
    }
    Navigator.pop(context, _selectedRoles);
  }

  List<String> get _filteredPopular {
    if (_searchQuery.isEmpty) return MusicRoleIcon.popularRoles;
    final query = _searchQuery.toLowerCase();
    return MusicRoleIcon.popularRoles
        .where(
          (r) => MusicRoleIcon.getDisplayName(r).toLowerCase().contains(query),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;

    return AlertDialog(
      // Scrolls when the roles outgrow a short or large-text screen.
      scrollable: true,
      title: Text(widget.title ?? 'Select Roles'),
      content: SizedBox(
        width: min(screenWidth * 0.9, 500),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Search field
            TextField(
              controller: _textController,
              decoration: InputDecoration(
                hintText: 'Search or type new role...',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _textController.text.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.clear, size: 20),
                        onPressed: () {
                          setState(_clearText);
                        },
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                      )
                    : null,
                errorText: _notAdded
                    ? 'Tap Add to keep this role, or clear it.'
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(MonoPulseRadius.small),
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: MonoPulseSpacing.md,
                  vertical: MonoPulseSpacing.sm,
                ),
              ),
              onChanged: (value) => setState(() {
                _searchQuery = value;
                _notAdded = false;
              }),
              // Done picks a role that exists; a new one takes the Add row.
              onSubmitted: (value) {
                final match = _matching(value);
                if (match != null) _pick(match);
              },
              textInputAction: TextInputAction.done,
            ),
            if (_searchQuery.trim().isNotEmpty &&
                _matching(_searchQuery) == null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.add),
                title: Text('Add "${_searchQuery.trim()}"'),
                onTap: () => _pick(_searchQuery.trim()),
              ),
            const SizedBox(height: MonoPulseSpacing.sm),

            // Selected roles
            if (_selectedRoles.isNotEmpty) ...[
              Text(
                'Selected:',
                style: MonoPulseTypography.labelSmall.copyWith(
                  color: context.mp.textSecondary,
                ),
              ),
              const SizedBox(height: MonoPulseSpacing.xs),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _selectedRoles.map((role) {
                  final icon = MusicRoleIcon.getIcon(role);
                  final displayName = MusicRoleIcon.getDisplayName(role);
                  return InputChip(
                    label: Text(
                      icon != null ? '$icon $displayName' : displayName,
                    ),
                    deleteIcon: const Icon(Icons.close, size: 16),
                    onDeleted: () => _toggleRole(role),
                    selected: true,
                    labelStyle: const TextStyle(
                      color: MonoPulseColors.charcoal,
                    ),
                    deleteIconColor: MonoPulseColors.charcoal,
                    side: BorderSide(color: context.mp.borderStrong),
                    onSelected: (_) => _toggleRole(role),
                    backgroundColor: MonoPulseColors.accentOrange10,
                    padding: EdgeInsets.zero,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  );
                }).toList(),
              ),
              const SizedBox(height: MonoPulseSpacing.sm),
            ],

            // Popular roles grid
            Text(
              'Popular roles:',
              style: MonoPulseTypography.labelSmall.copyWith(
                color: context.mp.textSecondary,
              ),
            ),
            const SizedBox(height: MonoPulseSpacing.xs),
            if (_filteredPopular.isEmpty && _searchQuery.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: MonoPulseSpacing.lg,
                ),
                child: Center(
                  child: Text(
                    'No matching popular roles.',
                    textAlign: TextAlign.center,
                    style: MonoPulseTypography.bodySmall.copyWith(
                      color: context.mp.textTertiary,
                    ),
                  ),
                ),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _filteredPopular.map((role) {
                  final icon = MusicRoleIcon.getIcon(role);
                  final displayName = MusicRoleIcon.getDisplayName(role);
                  final isSelected = _selectedRoles.contains(role);
                  return GestureDetector(
                    onTap: () => _toggleRole(role),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: MonoPulseSpacing.md,
                        vertical: MonoPulseSpacing.sm,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? MonoPulseColors.stone
                            : context.mp.surfaceOverlay,
                        borderRadius: BorderRadius.circular(
                          MonoPulseRadius.medium,
                        ),
                        border: Border.all(
                          color: isSelected
                              ? context.mp.borderStrong
                              : context.mp.textTertiary.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (icon != null)
                            Text(icon, style: MonoPulseTypography.bodyLarge),
                          if (icon != null)
                            const SizedBox(width: MonoPulseSpacing.xs),
                          Text(
                            displayName,
                            style: MonoPulseTypography.bodySmall.copyWith(
                              color: isSelected
                                  ? MonoPulseColors.charcoal
                                  : context.mp.textHighEmphasis,
                              fontWeight: MonoPulseTypography.semibold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        CustomButton(onPressed: _save, label: 'Save'),
      ],
    );
  }
}
