import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/route_decision.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';

class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final m = session.membership;
    final theme = Theme.of(context);

    Future<void> signOut() async {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Sign out?'),
          content: const Text('You will need your email and password to sign in again.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sign out')),
          ],
        ),
      );
      if (ok == true) {
        await ref.read(selectedBusinessProvider.notifier).select(null);
        await FirebaseAuth.instance.signOut();
      }
    }

    return Scaffold(
      appBar: const WorkspaceAppBar(title: 'More'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person)),
              title: Text(m?.displayName ?? session.user?.displayName ?? ''),
              subtitle: Text('${session.user?.email ?? ''}\n${m?.role.label ?? ''}'),
              isThreeLine: true,
            ),
          ),
          const SizedBox(height: 16),
          if (session.isOwner)
            _Tile(
              icon: Icons.group,
              title: 'Members and access',
              subtitle: 'Invite people, set what they can do',
              onTap: () => context.go(Routes.members),
            ),
          _Tile(
            icon: Icons.swap_horiz,
            title: 'Switch business',
            subtitle: 'Open another business or create one',
            onTap: () {
              ref.read(pickerRequestedProvider.notifier).set(true);
              context.go(Routes.workspace);
            },
          ),
          _Tile(icon: Icons.logout, title: 'Sign out', onTap: signOut),
          const SizedBox(height: 24),
          Text('Search, reports, statements and backups will appear here in later updates.',
              style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.title, required this.onTap, this.subtitle});

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Card(
          child: ListTile(
            leading: Icon(icon, size: 28),
            title: Text(title),
            subtitle: subtitle == null ? null : Text(subtitle!),
            trailing: const Icon(Icons.chevron_right),
            onTap: onTap,
          ),
        ),
      );
}
