import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../services/analytics_service.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/user_message.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/custom_text_field.dart';
import 'pending_event_claim.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isLoading = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  /// A newcomer who opened an event link, a live link or a band invite was
  /// sent to login first and came here through "Sign Up": take them where the
  /// link pointed, in login's order, instead of dropping it on the home screen.
  Future<void> _goToPendingTarget() async {
    final eventToken = await ref
        .read(pendingEventTokenStoreProvider)
        .getAndClearPendingEventToken();
    if (!mounted) return;
    if (eventToken != null) {
      await claimPendingEvent(
        context,
        eventToken,
        ref.read(eventShareServiceProvider),
      );
      return;
    }
    final liveSession = await ref
        .read(pendingLiveSessionStoreProvider)
        .getAndClearPendingLiveSession();
    if (!mounted) return;
    if (liveSession != null) {
      context.go('/live?s=${Uri.encodeQueryComponent(liveSession)}');
      return;
    }
    final joinCode = await ref
        .read(pendingJoinCodeStoreProvider)
        .getAndClearPendingJoinCode();
    if (!mounted) return;
    context.go(
      joinCode == null
          ? '/main/home'
          : '/main/join-band?code=${Uri.encodeQueryComponent(joinCode)}',
    );
  }

  Future<void> _register() async {
    final formState = _formKey.currentState;
    if (formState == null || !formState.validate()) return;

    setState(() {
      _isLoading = true;
    });

    authScreenNavigating = true;
    try {
      await ref
          .read(firebaseAuthProvider)
          .createUserWithEmailAndPassword(
            email: _emailController.text.trim(),
            password: _passwordController.text,
          );
      unawaited(AnalyticsService.logSignup(signupMethod: 'email'));
      await _goToPendingTarget();
    } on FirebaseAuthException catch (e, stack) {
      String message;
      switch (e.code) {
        case 'email-already-in-use':
          message = 'This email is already registered';
        case 'invalid-email':
          message = 'Invalid email address';
        case 'weak-password':
          message = 'Password is too weak';
        case 'operation-not-allowed':
          message = 'Sign-up with email is not available right now.';
        default:
          message = userMessage(
            e,
            what: 'Could not create the account.',
            stackTrace: stack,
          );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 10),
          ),
        );
      }
    } catch (e, stack) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              userMessage(
                e,
                what: 'Could not create the account.',
                stackTrace: stack,
              ),
            ),
            duration: const Duration(seconds: 10),
          ),
        );
      }
    } finally {
      authScreenNavigating = false;
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  /// Builds the password requirements widget with bullet points.
  Widget _buildPasswordRequirements() {
    final password = _passwordController.text;
    final hasMinLength = password.length >= 6;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [_buildRequirement('At least 6 characters', hasMinLength)],
    );
  }

  /// Builds a single requirement row with checkmark or bullet.
  Widget _buildRequirement(String text, bool isMet) {
    return Padding(
      padding: const EdgeInsets.only(bottom: MonoPulseSpacing.xs),
      child: Row(
        children: [
          Icon(
            isMet ? Icons.check_circle : Icons.circle_outlined,
            size: 16,
            color: isMet
                ? MonoPulseColors.successGreen
                : context.mp.textTertiary,
          ),
          const SizedBox(width: MonoPulseSpacing.sm),
          Text(
            text,
            style: MonoPulseTypography.bodySmall.copyWith(
              color: isMet
                  ? MonoPulseColors.successGreen
                  : context.mp.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Create Account'),
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          // Login opens this screen with goNamed (a replace), so there is
          // usually nothing to pop: fall back to the login route.
          onPressed: () =>
              context.canPop() ? context.pop() : context.goNamed('login'),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: MonoPulseSpacing.xxxl),
              Text(
                'Join FlowGroove',
                style: MonoPulseTypography.headlineMedium.copyWith(
                  color: context.mp.textHighEmphasis,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: MonoPulseSpacing.sm),
              Text(
                'Create an account to manage your band repertoire',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: context.mp.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: MonoPulseSpacing.massive),
              CustomTextField(
                label: 'Email',
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Please enter your email';
                  }
                  if (!value.contains('@')) {
                    return 'Please enter a valid email';
                  }
                  return null;
                },
                prefixIcon: Icons.email_outlined,
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              CustomTextField(
                label: 'Password',
                controller: _passwordController,
                obscureText: true,
                textInputAction: TextInputAction.next,
                // Rebuild so the requirement checklist updates while typing.
                onChanged: (_) => setState(() {}),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter a password';
                  }
                  if (value.length < 6) {
                    return 'Password must be at least 6 characters';
                  }
                  return null;
                },
                prefixIcon: Icons.lock_outlined,
              ),
              const SizedBox(height: MonoPulseSpacing.sm),
              _buildPasswordRequirements(),
              const SizedBox(height: MonoPulseSpacing.lg),
              CustomTextField(
                label: 'Confirm Password',
                controller: _confirmPasswordController,
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  if (!_isLoading) _register();
                },
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please confirm your password';
                  }
                  if (value != _passwordController.text) {
                    return 'Passwords do not match';
                  }
                  return null;
                },
                prefixIcon: Icons.lock_outlined,
              ),
              const SizedBox(height: MonoPulseSpacing.xxxl),
              CustomButton(
                onPressed: _isLoading ? null : _register,
                label: 'Create Account',
                isLoading: _isLoading,
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Already have an account?'),
                  TextButton(
                    onPressed: () => context.goNamed('login'),
                    child: const Text('Sign In'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
