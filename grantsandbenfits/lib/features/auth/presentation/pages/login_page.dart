import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:grantsandbenfits/core/constants/route_paths.dart';
import 'package:grantsandbenfits/core/security/input_validator.dart';
import 'package:grantsandbenfits/core/widgets/app_text_field.dart';
import 'package:grantsandbenfits/core/widgets/form_message.dart';
import 'package:grantsandbenfits/core/widgets/primary_button.dart';
import 'package:grantsandbenfits/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:grantsandbenfits/features/auth/presentation/bloc/auth_event.dart';
import 'package:grantsandbenfits/features/auth/presentation/bloc/auth_state.dart';
import 'package:grantsandbenfits/features/auth/presentation/widgets/auth_shell.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _mfaFormKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _mfaCode = TextEditingController();
  final _honeypot = TextEditingController();
  late final DateTime _openedAt = DateTime.now();
  bool _mfaPrefillDone = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _mfaCode.dispose();
    _honeypot.dispose();
    super.dispose();
  }

  void _submitPassword() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    context.read<AuthBloc>().add(
      AuthSignInRequested(
        email: _email.text,
        password: _password.text,
        honeypot: _honeypot.text,
        formOpenedAt: _openedAt,
      ),
    );
  }

  void _submitMfa() {
    if (!(_mfaFormKey.currentState?.validate() ?? false)) return;
    context.read<AuthBloc>().add(AuthMfaConfirmed(_mfaCode.text));
  }

  void _google() {
    context.read<AuthBloc>().add(
      AuthGoogleSignInRequested(
        honeypot: _honeypot.text,
        formOpenedAt: _openedAt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<AuthBloc, AuthState>(
      listenWhen: (previous, current) =>
          previous.mfaCode != current.mfaCode && current.mfaCode != null,
      listener: (context, state) {
        if (!_mfaPrefillDone || _mfaCode.text.isEmpty) {
          _mfaCode.text = state.mfaCode ?? '';
          _mfaPrefillDone = true;
        } else if (state.mfaCode != null) {
          _mfaCode.text = state.mfaCode!;
        }
      },
      builder: (context, state) {
        final mfaStep = state.status == AuthStatus.mfaRequired;
        return AuthShell(
          title: mfaStep ? 'Multi-factor authentication' : 'Sign in',
          subtitle: mfaStep
              ? 'Enter the 6-digit MFA code to finish signing in.'
              : 'Use the account that will own this application.',
          child: mfaStep ? _buildMfaStep(state) : _buildPasswordStep(state),
        );
      },
    );
  }

  Widget _buildPasswordStep(AuthState state) {
    return AutofillGroup(
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.errorMessage != null) ...[
              FormMessage(message: state.errorMessage!, isError: true),
              const SizedBox(height: 12),
            ],
            if (state.infoMessage != null) ...[
              FormMessage(message: state.infoMessage!, isError: false),
              const SizedBox(height: 12),
            ],
            AppTextField(
              controller: _email,
              label: 'Email',
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.username],
              validator: (value) => InputValidator.email(value ?? ''),
            ),
            const SizedBox(height: 12),
            AppTextField(
              controller: _password,
              label: 'Password',
              obscure: true,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.password],
              onSubmitted: (_) => _submitPassword(),
              validator: (value) => InputValidator.password(
                value ?? '',
                email: InputValidator.normalizeEmail(_email.text),
              ),
            ),
            HoneypotField(controller: _honeypot),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () =>
                    GoRouter.maybeOf(context)?.go(RoutePaths.forgotPassword),
                child: const Text('Forgot password?'),
              ),
            ),
            PrimaryButton(
              label: 'Sign in',
              isLoading: state.isSubmitting,
              onPressed: _submitPassword,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: state.isSubmitting ? null : _google,
              icon: const Text(
                'G',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              label: Text(
                state.issuesOutOfBandCodes
                    ? 'Continue with Google (demo)'
                    : 'Continue with Google',
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () =>
                  GoRouter.maybeOf(context)?.go(RoutePaths.register),
              child: const Text('Create an account'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMfaStep(AuthState state) {
    return Form(
      key: _mfaFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.errorMessage != null) ...[
            FormMessage(message: state.errorMessage!, isError: true),
            const SizedBox(height: 12),
          ],
          if (state.infoMessage != null) ...[
            FormMessage(message: state.infoMessage!, isError: false),
            const SizedBox(height: 12),
          ],
         /* Text(
            'Factor 1 (password) succeeded for ${state.mfaEmail ?? state.user?.email ?? "your account"}. '
            'Factor 2: enter the MFA code below. It expires in 10 minutes.',
            style: const TextStyle(height: 1.4),
          ),*/
          if (state.mfaCode != null) ...[
            const SizedBox(height: 12),
           /* FormMessage(
              message: 'Demo MFA code: ${state.mfaCode}',
              isError: false,
            ),*/
          ],
          const SizedBox(height: 12),
          AppTextField(
            controller: _mfaCode,
            label: '6-digit OTP code',
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitMfa(),
            validator: (value) => InputValidator.verificationCode(value ?? ''),
          ),
          const SizedBox(height: 16),
          PrimaryButton(
            label: 'Verify OTP & continue',
            isLoading: state.isSubmitting,
            onPressed: _submitMfa,
          ),
          TextButton(
            onPressed: state.isSubmitting
                ? null
                : () => context.read<AuthBloc>().add(
                    const AuthMfaResendRequested(),
                  ),
            child: const Text('Resend OTP code'),
          ),
          TextButton(
            onPressed: state.isSubmitting
                ? null
                : () {
                    _mfaPrefillDone = false;
                    _mfaCode.clear();
                    context.read<AuthBloc>().add(const AuthSignOutRequested());
                  },
            child: const Text('Cancel and sign out'),
          ),
        ],
      ),
    );
  }
}
