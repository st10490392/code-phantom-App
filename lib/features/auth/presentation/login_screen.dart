import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/config/api_config.dart';
import '../../../core/config/app_environment.dart';
import '../../../core/network/app_exceptions.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/widgets.dart';
import 'auth_providers.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _emailController;
  late final TextEditingController _passwordController;
  bool _isSubmitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController();
    _passwordController = TextEditingController();
  }

  Future<void> switchEnvironment(AppEnvironment next) async {
    if (_isSubmitting || next == ref.read(appEnvironmentProvider)) return;
    setState(() => _isSubmitting = true);
    try {
      await switchSignInEnvironment(ref, next);
      if (!mounted) return;
      _passwordController.clear();
      _emailController.clear();
      setState(() => _error = null);
    } catch (_) {
      if (mounted) {
        setState(() =>
            _error = 'Environment unavailable. Sign-in was not switched.',);
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    final email = _emailController.text.trim();
    try {
      await ref
          .read(authControllerProvider.notifier)
          .login(email, _passwordController.text);
      // The router selects the landing screen after authentication.
    } on EmailNotVerifiedException {
      // Actionable, not just a message: send the user straight to the
      // resend/verify flow instead of leaving them stuck on a login error.
      if (mounted) context.push('/verify-email', extra: email);
    } catch (e) {
      final message = e is AppException
          ? e.message
          : 'Something went wrong. Please try again.';
      if (mounted) setState(() => _error = message);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessionError = ref.watch(authControllerProvider).errorMessage;
    return Scaffold(
      backgroundColor: AppColors.phantomBlack,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AuthBrandHeader(),
                  // The backend environment is chosen by the build config
                  // (--dart-define=APP_ENV, see main.dart); customer-facing
                  // builds offer no runtime switch. Internal dev/mock builds
                  // keep the selector so local testing can repoint sign-in.
                  if (ApiConfig.buildEnvironment == AppEnvironment.development ||
                      ApiConfig.buildEnvironment == AppEnvironment.mock)
                    DropdownButton<AppEnvironment>(
                      isExpanded: true,
                      value: ref.watch(appEnvironmentProvider) ==
                              AppEnvironment.production
                          ? AppEnvironment.production
                          : AppEnvironment.staging,
                      items: const [
                        DropdownMenuItem(
                            value: AppEnvironment.staging,
                            child: Text('Staging (paper)'),),
                        DropdownMenuItem(
                            value: AppEnvironment.production,
                            child: Text('Production'),),
                      ],
                      onChanged: _isSubmitting
                          ? null
                          : (env) {
                              if (env != null) switchEnvironment(env);
                            },
                    ),
                  const SizedBox(height: AppSpacing.xxl),
                  Text(
                    'Sign in',
                    style: Theme.of(context).textTheme.headlineMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  PhantomTextField(
                    label: 'Email',
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    validator: (v) => (v == null || !v.contains('@'))
                        ? 'Enter a valid email'
                        : null,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  PhantomTextField(
                    label: 'Password',
                    controller: _passwordController,
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    validator: (v) =>
                        (v == null || v.isEmpty) ? 'Enter your password' : null,
                  ),
                  if (_error != null || sessionError != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    Text(_error ?? sessionError!,
                        style: const TextStyle(color: AppColors.error),),
                  ],
                  const SizedBox(height: AppSpacing.xl),
                  PhantomButton(
                    label: 'Sign in',
                    expand: true,
                    isLoading: _isSubmitting,
                    onPressed: _submit,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TextButton(
                    onPressed: () => context.push('/forgot-password'),
                    child: const Text('Forgot password?'),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    'New to CodePhantom?',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  PhantomButton(
                    label: 'Create account',
                    variant: PhantomButtonVariant.secondary,
                    expand: true,
                    onPressed: () => context.push('/register'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
