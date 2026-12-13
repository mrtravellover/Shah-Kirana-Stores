import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import 'auth_errors.dart';

/// Email must be verified before joining or creating a business
/// (invites are matched to the exact, verified email address).
///
/// Logins are created by the owner in the Firebase console, which does not send a
/// confirmation email, so this screen sends one the first time it opens for a user.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  /// Users this app session already sent a link to (avoids re-sending on every rebuild).
  static final _sentTo = <String>{};
  String _status = 'Sending a confirmation link...';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoSend());
  }

  Future<void> _autoSend() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    if (_sentTo.contains(u.uid)) {
      setState(() => _status = 'We sent a link to');
      return;
    }
    _sentTo.add(u.uid);
    await _send(quiet: true);
  }

  Future<void> _send({bool quiet = false}) async {
    try {
      await FirebaseAuth.instance.currentUser?.sendEmailVerification();
      if (!mounted) return;
      setState(() => _status = 'We sent a link to');
      if (!quiet) showSnack(context, 'Confirmation email sent.');
    } catch (e) {
      if (!mounted) return;
      // Usually "too many requests" because a link was sent a moment ago: the earlier link still works.
      setState(() => _status = 'A link was sent to');
      if (!quiet) showSnack(context, authErrorMessage(e));
    }
  }

  Future<void> _checkNow() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    await u.reload();
    await u.getIdToken(true); // fresh token carries email_verified for the server
    ref.invalidate(authUserProvider);
    if (!(FirebaseAuth.instance.currentUser?.emailVerified ?? false) && mounted) {
      showSnack(context, 'Not confirmed yet. Open the link in the email, then tap again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authUserProvider).value;
    final theme = Theme.of(context);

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
                Text('Confirm your email', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 12),
                Text(
                  '$_status\n${user?.email ?? ''}\n\nOpen it to confirm this is your email, then come back here. '
                  'Check the Spam folder if you do not see it.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 28),
                BusyButton(label: "I've opened the link. Continue", onPressed: _checkNow),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: () => _send(), child: const Text('Send the email again')),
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
