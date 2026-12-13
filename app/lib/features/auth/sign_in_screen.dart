import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import 'auth_errors.dart';

/// Email + password sign-in and account creation (PRD §3, recommended setup).
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _creating = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _error = null);
    if (!_form.currentState!.validate()) return;
    final auth = FirebaseAuth.instance;
    try {
      if (_creating) {
        final cred = await auth.createUserWithEmailAndPassword(
            email: _email.text.trim(), password: _password.text);
        await cred.user!.updateDisplayName(_name.text.trim());
        await cred.user!.sendEmailVerification();
        await cred.user!.reload();
      } else {
        await auth.signInWithEmailAndPassword(email: _email.text.trim(), password: _password.text);
      }
      // The router moves on automatically when the session changes.
    } catch (e) {
      if (mounted) setState(() => _error = authErrorMessage(e));
    }
  }

  Future<void> _forgotPassword() async {
    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'Type your email above first, then tap "Forgot password".');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) showSnack(context, 'If this email has an account, a reset link has been sent.');
    } catch (e) {
      if (mounted) setState(() => _error = authErrorMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Icon(Icons.menu_book_rounded, size: 56, color: theme.colorScheme.primary),
                    const SizedBox(height: 12),
                    Text('Vendor Ledger',
                        textAlign: TextAlign.center, style: theme.textTheme.headlineMedium),
                    const SizedBox(height: 4),
                    Text(_creating ? 'Create your account' : 'Sign in to continue',
                        textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
                    const SizedBox(height: 28),
                    if (_creating) ...[
                      TextFormField(
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        autofillHints: const [AutofillHints.name],
                        decoration: const InputDecoration(labelText: 'Your name'),
                        validator: (v) =>
                            (v ?? '').trim().length < 2 ? 'Please enter your name' : null,
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(labelText: 'Email'),
                      validator: (v) =>
                          (v ?? '').trim().contains('@') ? null : 'Please enter your email',
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _password,
                      obscureText: !_showPassword,
                      textInputAction: TextInputAction.done,
                      autofillHints: [_creating ? AutofillHints.newPassword : AutofillHints.password],
                      onFieldSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        helperText: _creating ? 'At least 8 characters' : null,
                        suffixIcon: IconButton(
                          tooltip: _showPassword ? 'Hide password' : 'Show password',
                          icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
                          onPressed: () => setState(() => _showPassword = !_showPassword),
                        ),
                      ),
                      validator: (v) {
                        if ((v ?? '').isEmpty) return 'Please enter your password';
                        if (_creating && v!.length < 8) return 'Use at least 8 characters';
                        return null;
                      },
                    ),
                    const SizedBox(height: 20),
                    if (_error != null) ...[ErrorBox(_error!), const SizedBox(height: 16)],
                    BusyButton(
                      label: _creating ? 'Create account' : 'Sign in',
                      onPressed: _submit,
                    ),
                    const SizedBox(height: 8),
                    if (!_creating)
                      TextButton(onPressed: _forgotPassword, child: const Text('Forgot password?')),
                    TextButton(
                      onPressed: () => setState(() {
                        _creating = !_creating;
                        _error = null;
                      }),
                      child: Text(_creating
                          ? 'I already have an account. Sign in'
                          : 'New here? Create an account'),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
