import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/firebase/app_action.dart';
import '../../core/routing/route_decision.dart';
import '../bills/adjustment_model.dart';
import '../bills/bill_model.dart';
import '../bills/ledger.dart';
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
          if (session.isOwner)
            _Tile(
              icon: Icons.health_and_safety_outlined,
              title: 'Check data',
              subtitle: 'Confirm every bill adds up',
              onTap: () => _checkData(context, m!.businessId),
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

/// Owner's data health check: reads every bill, return and credit once and checks the figures add up.
Future<void> _checkData(BuildContext context, String businessId) async {
  List<String>? problems;
  int count = 0;
  String? error;
  try {
    final snap = await runAction(() => FirebaseFirestore.instance
        .collection('businesses/$businessId/bills')
        .get(const GetOptions(source: Source.server)));
    final bills = [for (final d in snap.docs) Bill.fromMap(d.id, d.data())];
    final adjustments = <Adjustment>[];
    for (final kind in AdjKind.values) {
      final s = await runAction(() => FirebaseFirestore.instance
          .collection('businesses/$businessId/${kind.collection}')
          .get(const GetOptions(source: Source.server)));
      adjustments.addAll([for (final d in s.docs) Adjustment.fromMap(kind, d.id, d.data())]);
    }
    count = bills.length;
    problems = checkBills(bills, adjustments);
  } catch (e) {
    error = e is AppActionError ? e.message : 'Could not run the check.';
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(error != null ? 'Check failed' : problems!.isEmpty ? 'All good' : 'Problems found'),
      content: SingleChildScrollView(
        child: Text(error ??
            (problems!.isEmpty
                ? 'Checked $count bills with their returns and credits. Every amount adds up.'
                : 'Checked $count bills.\n\n${problems.join('\n')}')),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
    ),
  );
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
