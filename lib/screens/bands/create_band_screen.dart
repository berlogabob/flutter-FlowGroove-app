import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../models/api_error.dart';
import '../../models/band.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/auth/error_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../services/analytics_service.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/custom_text_field.dart';
import '../../widgets/error_banner.dart' show ErrorBanner, ErrorBannerStyle;
import '../../widgets/invite_code_field.dart';
import '../../widgets/menu_items_scope.dart';
import '../../widgets/primary_action_bar.dart';
import '../../widgets/confirmation_dialog.dart';

/// Screen for creating or editing a band with comprehensive error handling.
class CreateBandScreen extends ConsumerStatefulWidget {
  const CreateBandScreen({super.key, this.band});
  final Band? band;

  @override
  ConsumerState<CreateBandScreen> createState() => _CreateBandScreenState();
}

class _CreateBandScreenState extends ConsumerState<CreateBandScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  bool _isLoading = false;
  ApiError? _currentError;
  bool _hasUnsavedChanges = false;

  /// The new band, once a first try to save it was made. That try may still be
  /// waiting on this phone, so the next one saves the same band, not another.
  Band? _created;

  bool get _isEditing => widget.band != null;

  void _markAsChanged() {
    if (!_hasUnsavedChanges) {
      setState(() => _hasUnsavedChanges = true);
    }
  }

  @override
  void initState() {
    super.initState();
    if (_isEditing) {
      _nameController.text = (_opened = widget.band!).name;
      _descriptionController.text = widget.band!.description ?? '';
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  /// Handles an error by updating state.
  void _handleError(ApiError error) {
    setState(() {
      _currentError = error;
    });
    ref.read(errorStateProvider.notifier).handleError(error);
  }

  Future<void> _saveBand() async {
    final formState = _formKey.currentState;
    if (formState == null || !formState.validate()) return;

    setState(() {
      _isLoading = true;
      _currentError = null;
    });

    try {
      final userAsync = ref.read(currentUserProvider);
      final user = userAsync.value;
      if (user == null) {
        _handleError(ApiError.auth(message: 'Please login to create a band.'));
        return;
      }

      final service = ref.read(firestoreProvider);

      final name = _nameController.text.trim();
      final description = _descriptionController.text.trim().isNotEmpty
          ? _descriptionController.text.trim()
          : null;
      final existing = _opened;
      final band = existing != null
          // copyWith, not a fresh Band: a rebuilt one has no tags and no
          // picture, and saving it cleared both for every member.
          ? existing.copyWith(name: name, description: description)
          : (_created ??= Band(
              id: const Uuid().v4(),
              name: name,
              description: description,
              createdBy: user.uid,
              members: [
                BandMember(
                  uid: user.uid,
                  role: BandMember.roleAdmin,
                  displayName: user.displayName,
                  email: user.email,
                ),
              ],
              // Generated locally — no pre-check round trip. A 6-char code
              // over a 36-char alphabet is ~2.2e9 combos, so collisions are
              // negligible at this app's scale.
              // ponytail: drop-and-retry only if band count ever nears birthday-collision range.
              inviteCode: Band.generateUniqueInviteCode(),
              createdAt: DateTime.now(),
            )).copyWith(name: name, description: description);

      await (existing == null
          ? service.saveBandBatch(band, uid: user.uid)
          : service.saveBandEdit(band, original: existing, uid: user.uid));

      // Analytics is non-blocking — don't make the user wait on it.
      unawaited(AnalyticsService.logBandCreatedFromBand(band));

      if (mounted) {
        // Clear unsaved changes flag so PopScope lets the screen pop after save
        setState(() => _hasUnsavedChanges = false);
        // Show invite code dialog for new bands
        if (!_isEditing) {
          _showInviteCodeDialog(band);
        } else {
          showAppSnackBar(
            context,
            'Band "${band.name}" ${_isEditing ? 'updated' : 'created'}!',
          );
          Navigator.pop(context);
        }
      }
    } catch (e, stackTrace) {
      // The screen may be gone; the failure is still shown.
      if (!mounted) {
        showGlobalSnackBar(
          userMessage(
            e,
            what: 'The band is not saved.',
            stackTrace: stackTrace,
          ),
          error: true,
        );
        return;
      }
      final error = e is ApiError
          ? e
          : ApiError.fromException(e, stackTrace: stackTrace);
      _handleError(error);
      showAppSnackBar(context, error.message);
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<bool> _showDiscardChangesDialog() async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => ConfirmationDialog(
            title: 'Discard Changes?',
            message: 'You have unsaved changes. Are you sure you want to discard them?',
            confirmLabel: 'Discard',
          ),
        ) ??
        false;
  }

  /// Shows a dialog with the invite code and a copy button.
  void _showInviteCodeDialog(Band band) {
    final inviteCode = band.inviteCode!;
    final router = GoRouter.of(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Band Created!'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Share this invite code with your bandmates:',
              style: MonoPulseTypography.bodyMedium,
            ),
            const SizedBox(height: MonoPulseSpacing.lg),
            Row(
              children: [
                Expanded(child: InviteCodeField(code: inviteCode)),
                const SizedBox(width: MonoPulseSpacing.sm),
                IconButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: inviteCode));
                    showAppSnackBar(context, 'Invite code copied!');
                  },
                  icon: const Icon(Icons.copy),
                  tooltip: 'Copy',
                ),
              ],
            ),
          ],
        ),
        actions: [
          // Peak invite intent: offer the full invite screen (QR, link,
          // share sheet), not just the copy button above.
          TextButton.icon(
            onPressed: () {
              Navigator.pop(context);
              // One go: Bands list underneath, invite on top, so Back from
              // the invite lands on the list like Done does.
              router.goNamed(
                'band-invite',
                pathParameters: {'id': band.id},
                extra: band,
              );
            },
            icon: const Icon(Icons.qr_code),
            label: const Text('Share / QR'),
          ),
          TextButton(
            onPressed: () {
              // The dialog lives on the root navigator (showDialog defaults to
              // useRootNavigator: true). A second Navigator.pop here would pop
              // the whole app shell → black screen. Close the dialog, then route
              // back to the bands list within the shell branch via go_router.
              Navigator.pop(context);
              context.goNamed('bands');
            },
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  /// The band being edited as it was when this form opened.
  Band? _opened;

  @override
  Widget build(BuildContext context) {
    final canEdit = ref.watch(
      canEditProvider,
    ); // false for the shared demo account
    final isDemo = ref.watch(isDemoUserProvider);
    final saveBar = isDemo
        ? null
        : PrimaryActionBar(
            label: _isEditing ? 'Save Changes' : 'Create Band',
            onPressed: (_isLoading || !canEdit) ? null : _saveBand,
            isLoading: _isLoading,
          );
    return PopScope(
      canPop: !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return; // Already popped

        if (_hasUnsavedChanges) {
          final confirm = await _showDiscardChangesDialog();
          if (confirm && context.mounted) {
            if (context.mounted) {
              Navigator.pop(context); // Allow pop
            }
          }
        }
      },
      child: MenuScopePublisher(
        data: MenuScopeData(
          title: _isEditing ? 'Edit Band' : 'Create Band',
          // Save rides in the shell bar (P1-8): one bar, never hidden.
          primaryAction: saveBar?.shellAction(),
        ),
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
              child: isDemo
                  ? Card(
                      color: context.mp.surfaceRaised,
                      child: Padding(
                        padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Icon(
                              Icons.lock_outline,
                              color: context.mp.textSecondary,
                            ),
                            const SizedBox(height: MonoPulseSpacing.lg),
                            Text(
                              'Demo accounts are read-only',
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: MonoPulseSpacing.sm),
                            Text(
                              'You can explore bands in demo mode. Sign up to '
                              'create and edit your own bands.',
                              style: TextStyle(color: context.mp.textSecondary),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: MonoPulseSpacing.xxl),
                            FilledButton(
                              onPressed: () {
                                ref.read(appUserProvider.notifier).signOut();
                                if (context.mounted) {
                                  context.goNamed('login');
                                }
                              },
                              child: const Text('Sign Up'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _isEditing
                                ? 'Edit band details'
                                : 'Create a new band',
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: MonoPulseSpacing.sm),
                          Text(
                            _isEditing
                                ? 'Update band information'
                                : 'You can invite members after creating',
                            style: TextStyle(color: context.mp.textSecondary),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: MonoPulseSpacing.xxxl),
                          // Error banner
                          if (_currentError != null) ...[
                            ErrorBanner(
                              message:
                                  _currentError?.message ??
                                  'An unexpected error occurred',
                              onRetry: _saveBand,
                              showRetry: _currentError!.isNetwork,
                              style: ErrorBannerStyle.card,
                            ),
                            const SizedBox(height: MonoPulseSpacing.xxl),
                          ],
                          Semantics(
                            label: 'Band Name, required',
                            child: CustomTextField(
                              label: 'Band Name',
                              controller: _nameController,
                              textInputAction: TextInputAction.next,
                              onChanged: (_) => _markAsChanged(),
                              validator: (v) => (v == null || v.trim().isEmpty)
                                  ? 'Required'
                                  : null,
                              prefixIcon: Icons.groups,
                              required: true,
                            ),
                          ),
                          const SizedBox(height: MonoPulseSpacing.lg),
                          Semantics(
                            label: 'Description',
                            child: CustomTextField(
                              label: 'Description',
                              controller: _descriptionController,
                              textInputAction: TextInputAction.done,
                              onChanged: (_) => _markAsChanged(),
                              onSubmitted: (_) {
                                if (canEdit) _saveBand();
                              },
                              maxLines: 3,
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
          bottomNavigationBar: saveBar?.unlessShownByShell(context),
        ),
      ),
    );
  }
}
