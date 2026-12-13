import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/data/workspace_repository.dart';
import '../../core/firebase/app_action.dart';
import '../../core/session/membership.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import '../auth/auth_errors.dart';

final _membersProvider = StreamProvider.autoDispose.family<List<Membership>, String>((ref, businessId) {
  return FirebaseFirestore.instance
      .collection('businesses/$businessId/members')
      .snapshots()
      .map((s) => [for (final d in s.docs) Membership.fromMap(businessId, d.data())]
        ..sort((a, b) => a.role.index.compareTo(b.role.index)));
});

final _invitesProvider =
    StreamProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, businessId) {
  return FirebaseFirestore.instance
      .collection('businesses/$businessId/invites')
      .where('status', isEqualTo: 'pending')
      .snapshots()
      .map((s) => [for (final d in s.docs) d.data()]);
});

/// Owner-only: invite people, change permissions, turn access off/on.
/// Every action is checked again by the Firestore security rules.
class MembersScreen extends ConsumerWidget {
  const MembersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final businessId = session.membership!.businessId;
    final members = ref.watch(_membersProvider(businessId));
    final invites = ref.watch(_invitesProvider(businessId));
    final theme = Theme.of(context);

    return Scaffold(
      appBar: const WorkspaceAppBar(title: 'Members and access', showBack: true),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _invite(context, ref, businessId),
        icon: const Icon(Icons.person_add),
        label: const Text('Invite someone', style: TextStyle(fontSize: 18)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          members.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => const ErrorBox('Could not load members.'),
            data: (list) => Column(children: [
              for (final m in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: ListTile(
                      leading: CircleAvatar(child: Icon(m.isOwner ? Icons.star : Icons.person)),
                      title: Text(m.displayName ?? m.email ?? 'Member'),
                      subtitle: Text('${m.email ?? ''}\n${m.role.label} · ${m.active ? 'Access on' : 'Access OFF'}'),
                      isThreeLine: true,
                      trailing: m.isOwner ? null : const Icon(Icons.chevron_right),
                      onTap: m.isOwner
                          ? null
                          : () => showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                showDragHandle: true,
                                builder: (_) => _MemberSheet(businessId: businessId, uid: m.uid),
                              ),
                    ),
                  ),
                ),
            ]),
          ),
          invites.maybeWhen(
            data: (list) => list.isEmpty
                ? const SizedBox.shrink()
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const SizedBox(height: 16),
                    Text('Invited, not joined yet', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    for (final i in list)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.hourglass_top),
                          title: Text('${i['email']}'),
                          subtitle: Text(MemberRole.fromWire(i['role']).label),
                          trailing: TextButton(
                            onPressed: () => _revoke(context, ref, businessId, '${i['email']}'),
                            child: const Text('Cancel invite'),
                          ),
                        ),
                      ),
                  ]),
            orElse: () => const SizedBox.shrink(),
          ),
          const SizedBox(height: 16),
          Text(
            'People you invite must sign up in this app with exactly the same email, '
            'confirm it, and then tap "Join".',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }

  Future<void> _invite(BuildContext context, WidgetRef ref, String businessId) async {
    final result = await showDialog<(String, MemberRole)>(context: context, builder: (_) => const _InviteDialog());
    if (result == null) return;
    try {
      await ref.read(workspaceRepositoryProvider).invite(
            businessId: businessId,
            businessName: ref.read(sessionProvider).membership!.businessName,
            email: result.$1,
            role: result.$2,
          );
      if (context.mounted) showSnack(context, 'Invitation saved for ${result.$1.trim().toLowerCase()}.');
    } on AppActionError catch (e) {
      if (context.mounted) showSnack(context, e.message);
    }
  }

  Future<void> _revoke(BuildContext context, WidgetRef ref, String businessId, String email) async {
    try {
      await ref.read(workspaceRepositoryProvider).revokeInvite(businessId, email);
      if (context.mounted) showSnack(context, 'Invitation cancelled.');
    } on AppActionError catch (e) {
      if (context.mounted) showSnack(context, e.message);
    }
  }
}

class _InviteDialog extends StatefulWidget {
  const _InviteDialog();

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  final _email = TextEditingController();
  final _form = GlobalKey<FormState>();
  MemberRole _role = MemberRole.entryOperator;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, (_email.text.trim(), _role));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Invite someone'),
      content: Form(
        key: _form,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextFormField(
            controller: _email,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Their email'),
            validator: (v) => RegExp(r'^[^\s@/]+@[^\s@/]+\.[^\s@/]+$').hasMatch((v ?? '').trim())
                ? null
                : 'Enter a valid email',
          ),
          const SizedBox(height: 16),
          const Text('What can they do?', style: TextStyle(fontSize: 16)),
          const SizedBox(height: 8),
          SegmentedButton<MemberRole>(
            segments: const [
              ButtonSegment(value: MemberRole.entryOperator, label: Text('Bill entry')),
              ButtonSegment(value: MemberRole.viewer, label: Text('View only')),
            ],
            selected: {_role},
            onSelectionChanged: (s) => setState(() => _role = s.first),
          ),
          const SizedBox(height: 8),
          Text(
            _role == MemberRole.entryOperator
                ? 'Can enter bills and see dues. Cannot confirm payments unless you allow it.'
                : 'Can only look at ledgers and dues.',
            style: const TextStyle(fontSize: 14),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Invite')),
      ],
    );
  }
}

/// Permissions and access for one member. Reads live data so switches reflect the server.
class _MemberSheet extends ConsumerWidget {
  const _MemberSheet({required this.businessId, required this.uid});

  final String businessId;
  final String uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(_membersProvider(businessId)).value ?? const [];
    final matches = list.where((m) => m.uid == uid);
    if (matches.isEmpty) return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
    final m = matches.first;
    final repo = ref.read(workspaceRepositoryProvider);
    final theme = Theme.of(context);

    Future<void> setPermission(String key, bool value) async {
      try {
        await repo.setPermission(businessId, m, key, value);

      } on AppActionError catch (e) {
        if (context.mounted) showSnack(context, e.message);
      }
    }

    Future<void> setActive(bool active) async {
      if (!active) {
        final confirmed = await _confirmTurnOff(context, m);
        if (!confirmed || !context.mounted) return;
      }
      try {
        await repo.setActive(businessId, m, active);
        if (context.mounted) showSnack(context, active ? 'Access turned on.' : 'Access turned off.');
      } on AppActionError catch (e) {
        if (context.mounted) showSnack(context, e.message);
      }
    }

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(m.displayName ?? m.email ?? 'Member', style: theme.textTheme.titleLarge),
          Text('${m.email ?? ''} · ${m.role.label}', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          if (m.role == MemberRole.entryOperator)
            for (final e in MemberPermission.labels.entries)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(e.value),
                value: m.permissions[e.key] == true,
                onChanged: m.active ? (v) => setPermission(e.key, v) : null,
              ),
          const SizedBox(height: 16),
          if (m.active)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
              onPressed: () => setActive(false),
              icon: const Icon(Icons.block),
              label: const Text('Turn off access'),
            )
          else
            BusyButton(label: 'Turn access back on', icon: Icons.check_circle, onPressed: () => setActive(true)),
        ]),
      ),
    );
  }

  /// Asks for the owner's password (the rules require a sign-in within 5 minutes) and confirms.
  Future<bool> _confirmTurnOff(BuildContext context, Membership m) async {
    final password = TextEditingController();
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setState) => AlertDialog(
          title: Text('Turn off access for ${m.displayName ?? m.email}?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text(
              'They will immediately lose access to this business on every phone. '
              'Everything they entered stays in the ledger. You can turn access back on later.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: password,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Your password, to confirm'),
            ),
            if (error != null) ...[const SizedBox(height: 12), ErrorBox(error!)],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final user = FirebaseAuth.instance.currentUser;
                if (user?.email == null) return;
                try {
                  await user!.reauthenticateWithCredential(
                    EmailAuthProvider.credential(email: user.email!, password: password.text),
                  );
                  await user.getIdToken(true);
                  if (c.mounted) Navigator.pop(c, true);
                } catch (e) {
                  setState(() => error = authErrorMessage(e));
                }
              },
              child: const Text('Turn off access'),
            ),
          ],
        ),
      ),
    );
    password.dispose();
    return ok == true;
  }
}
