import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money/money.dart';
import '../../core/routing/route_decision.dart';
import '../../core/session/membership.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import '../bills/dues_screen.dart';
import 'party_model.dart';
import 'party_repository.dart';

/// Party list with search. Owner: add, edit, import from Excel. Bill entry with
/// "Can add new parties": add. Everyone in the business can view.
class PartiesScreen extends ConsumerStatefulWidget {
  const PartiesScreen({super.key});

  @override
  ConsumerState<PartiesScreen> createState() => _PartiesScreenState();
}

class _PartiesScreenState extends ConsumerState<PartiesScreen> {
  final _search = TextEditingController();
  String _query = '';
  bool _showInactive = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(Party p) {
    if (!_showInactive && !p.active) return false;
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return p.name.toLowerCase().contains(q) ||
        p.city.toLowerCase().contains(q) ||
        p.gstin.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(sessionProvider).membership;
    final isOwner = m?.isOwner ?? false;
    final canAdd = m?.can(MemberPermission.quickAddParty) ?? false;
    final parties = ref.watch(partiesProvider);
    final dues = {for (final d in ref.watch(duesProvider).value ?? const []) d.partyId: d.duePaise};
    final theme = Theme.of(context);

    return Scaffold(
      appBar: const WorkspaceAppBar(title: 'Parties'),
      floatingActionButton: canAdd
          ? FloatingActionButton.extended(
              onPressed: () => context.go(Routes.partyNew),
              icon: const Icon(Icons.add),
              label: const Text('Add party'),
            )
          : null,
      body: parties.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Padding(
          padding: const EdgeInsets.all(16),
          child: ErrorBox('Could not load parties. Check your internet and try again.'),
        ),
        data: (all) {
          final list = all.where(_matches).toList();
          final inactive = all.where((p) => !p.active).length;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              TextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v.trim()),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  labelText: 'Search name, city or GST',
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(() {
                            _search.clear();
                            _query = '';
                          }),
                        ),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: Text('${all.length - inactive} active'
                      '${inactive > 0 ? ', $inactive switched off' : ''}',
                      style: theme.textTheme.bodyMedium),
                ),
                if (inactive > 0)
                  FilterChip(
                    label: const Text('Show switched off'),
                    selected: _showInactive,
                    onSelected: (v) => setState(() => _showInactive = v),
                  ),
              ]),
              if (isOwner) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => context.go(Routes.partyImport),
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Import parties from Excel'),
                ),
              ],
              const SizedBox(height: 8),
              if (all.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text(
                    isOwner
                        ? 'No parties yet. Import your Excel list or add them one by one.'
                        : 'No parties yet.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge,
                  ),
                )
              else if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text('No party matches "$_query".',
                      textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
                ),
              for (final p in list)
                Card(
                  child: ListTile(
                    leading: CircleAvatar(child: Text(p.name.isEmpty ? '?' : p.name[0])),
                    title: Text(p.name),
                    subtitle: Text([
                      if (p.city.isNotEmpty) p.city,
                      if (p.gstin.isNotEmpty) 'GST ${p.gstin}',
                      if (!p.active) 'Switched off',
                    ].join('  ·  ')),
                    trailing: (dues[p.id] ?? 0) == 0
                        ? const Icon(Icons.chevron_right)
                        : Text(formatPaise(dues[p.id]!), style: theme.textTheme.titleMedium),
                    onTap: () => context.go(Routes.party(p.id)),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
