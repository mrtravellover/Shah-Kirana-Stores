import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/data/workspace_repository.dart';
import '../../core/firebase/app_action.dart';
import '../../core/routing/route_decision.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';

final myInvitesProvider = FutureProvider.autoDispose<List<PendingInvite>>((ref) async {
  ref.watch(authUserProvider.select((u) => (u.value?.uid, u.value?.emailVerified)));
  return ref.read(workspaceRepositoryProvider).myInvites();
});

/// Choose, create or join a business workspace.
class WorkspaceScreen extends ConsumerStatefulWidget {
  const WorkspaceScreen({super.key});

  @override
  ConsumerState<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends ConsumerState<WorkspaceScreen> {
  String? _pendingId;
  String? _error;

  Future<void> _open(String businessId) async {
    setState(() => _pendingId = businessId);
    await ref.read(selectedBusinessProvider.notifier).select(businessId);
    _goIfReady(ref.read(sessionProvider));
  }

  void _goIfReady(SessionStatus s) {
    if (_pendingId != null && s.kind == SessionKind.ready && s.membership?.businessId == _pendingId) {
      _pendingId = null;
      _leave();
    }
  }

  void _leave() {
    ref.read(pickerRequestedProvider.notifier).set(false);
    context.go(Routes.home);
  }

  Future<void> _accept(PendingInvite invite) async {
    setState(() => _error = null);
    try {
      await ref.read(workspaceRepositoryProvider).acceptInvite(invite);
      ref.invalidate(myInvitesProvider);
      await _open(invite.businessId);
    } on AppActionError catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _create() async {
    final name = await showDialog<String>(context: context, builder: (_) => const _CreateBusinessDialog());
    if (name == null) return;
    final businessId = const Uuid().v4(); // client-generated: a retry cannot create a second business
    setState(() => _error = null);
    try {
      await ref.read(workspaceRepositoryProvider).createBusiness(businessId, name);
      await _open(businessId);
    } on AppActionError catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider, (_, next) => _goIfReady(next));
    final session = ref.watch(sessionProvider);
    final invites = ref.watch(myInvitesProvider);
    final theme = Theme.of(context);
    final active = session.memberships.where((m) => m.active).toList();
    final removed = session.memberships.where((m) => !m.active).toList();
    final canGoBack = session.kind == SessionKind.ready;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose business'),
        automaticallyImplyLeading: false,
        leading: canGoBack
            ? IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  ref.read(pickerRequestedProvider.notifier).set(false);
                  context.go(Routes.more);
                })
            : null,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Signed in as ${session.user?.email ?? ''}', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 16),
            if (_error != null) ...[ErrorBox(_error!), const SizedBox(height: 16)],
            if (session.error != null) ...[ErrorBox(session.error!), const SizedBox(height: 16)],
            if (_pendingId != null) const LinearProgressIndicator(),
            if (active.isNotEmpty) ...[
              Text('Your businesses', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              for (final m in active)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: ListTile(
                      leading: const Icon(Icons.store, size: 32),
                      title: Text(m.businessName),
                      subtitle: Text(m.role.label),
                      trailing: session.membership?.businessId == m.businessId
                          ? const Chip(label: Text('Open now'))
                          : const Icon(Icons.chevron_right),
                      onTap: () => _open(m.businessId),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
            ],
            invites.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Checking for invitations…'),
              ),
              error: (e, _) => ErrorBox(e is AppActionError ? e.message : 'Could not check invitations.'),
              data: (list) => list.isEmpty
                  ? const SizedBox.shrink()
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text('Invitations for you', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      for (final i in list)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              Text(i.businessName, style: theme.textTheme.titleMedium),
                              Text('Invited as: ${i.role.label}', style: theme.textTheme.bodyMedium),
                              const SizedBox(height: 12),
                              BusyButton(label: 'Join ${i.businessName}', onPressed: () => _accept(i)),
                            ]),
                          ),
                        ),
                      const SizedBox(height: 16),
                    ]),
            ),
            if (active.isEmpty && (invites.value?.isEmpty ?? true))
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(
                  'You are not part of any business yet.\n\n'
                  'If you are the owner, create your business below. '
                  'Otherwise, ask the owner to invite ${session.user?.email ?? 'your email'}.',
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            for (final m in removed)
              Card(
                child: ListTile(
                  enabled: false,
                  leading: const Icon(Icons.block),
                  title: Text(m.businessName),
                  subtitle: const Text('Access turned off by the owner'),
                ),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _create,
              icon: const Icon(Icons.add_business),
              label: const Text('Create a new business'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => ref.invalidate(myInvitesProvider),
              child: const Text('Check for invitations again'),
            ),
            TextButton(
              onPressed: () {
                ref.read(pickerRequestedProvider.notifier).set(false);
                FirebaseAuth.instance.signOut();
              },
              child: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CreateBusinessDialog extends StatefulWidget {
  const _CreateBusinessDialog();

  @override
  State<_CreateBusinessDialog> createState() => _CreateBusinessDialogState();
}

class _CreateBusinessDialogState extends State<_CreateBusinessDialog> {
  final _name = TextEditingController();
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, _name.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create a business'),
      content: Form(
        key: _form,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('You will be the owner. You can invite others afterwards.'),
          const SizedBox(height: 16),
          TextFormField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Business name'),
            onFieldSubmitted: (_) => _submit(),
            validator: (v) {
              final s = (v ?? '').trim();
              if (s.length < 2) return 'Enter the business name';
              if (s.length > 80) return 'Keep it under 80 characters';
              return null;
            },
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Create')),
      ],
    );
  }
}
