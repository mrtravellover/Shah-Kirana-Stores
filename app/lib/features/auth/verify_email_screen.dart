import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import 'auth_errors.dart';

/// Email must be verified before joining or creating a business
/// (invites are matched to the exact, verified email address).
class VerifyEmailScreen extends ConsumerWidget {
  const VerifyEmailScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider).value;
    final theme = Theme.of(context);

    Future<void> checkNow() async {
      final u = FirebaseAuth.instance.currentUser;
      if (u == null) return;
      await u.reload();
      await u.getIdToken(true); // fresh token carries email_verified for the server
      ref.invalidate(authUserProvider);
      if (!(FirebaseAuth.instance.currentUser?.emailVerified ?? false) && context.mounted) {
        showSnack(context, 'Not verified yet. Open the link in the email, then tap again.');
      }
    }

    Future<void> resend() async {
      try {
        await FirebaseAuth.instance.currentUser?.sendEmailVerification();
        if (context.mounted) showSnack(context, 'Verification email sent again.');
      } catch (e) {
        if (context.mounted) showSnack(context, authErrorMessage(e));
      }
    }

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Icon(Icons.mark_email_unread_outlined, size: 56, color: theme.colorScheme.primary),
                const SizedBox(height: 12),
                Text('Check your email', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 12),
                Text(
                  'We sent a link to\n${user?.email ?? ''}\n\nOpen it to confirm this is your email, then come back here.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 28),
                BusyButton(label: "I've opened the link. Continue", onPressed: checkNow),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: resend, child: const Text('Send the email again')),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () => FirebaseAuth.instance.signOut(),
                  child: const Text('Use a different account'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
