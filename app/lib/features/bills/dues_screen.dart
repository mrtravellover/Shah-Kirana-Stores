import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money/money.dart';
import '../../core/routing/route_decision.dart';
import '../../core/widgets/common.dart';
import '../parties/party_model.dart';
import '../parties/party_repository.dart';
import 'bill_model.dart';
import 'bill_repository.dart';
import 'ledger.dart';

/// What is owed to each party, worked out from open bills (largest first).
final duesProvider = Provider<AsyncValue<List<PartyDue>>>(
  (ref) => ref.watch(openBillsProvider).whenData(duesByParty),
);

/// Pending Bills (Dues): party list sorted by amount due, with search.
class DuesScreen extends ConsumerStatefulWidget {
  const DuesScreen({super.key});

  @override
  ConsumerState<DuesScreen> createState() => _DuesScreenState();
}

class _DuesScreenState extends ConsumerState<DuesScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final dues = ref.watch(duesProvider);
    final parties = {for (final p in ref.watch(partiesProvider).value ?? const <Party>[]) p.id: p};
    final open = ref.watch(openBillsProvider).value ?? const <Bill>[];
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: const WorkspaceAppBar(title: 'Pending Bills'),
      body: dues.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Padding(
          padding: EdgeInsets.all(16),
          child: ErrorBox('Could not load pending bills. Check your internet and try again.'),
        ),
        data: (list) {
          final total = list.fold<int>(0, (s, d) => s + d.duePaise);
          final q = _q.toLowerCase();
          // Search matches party name/city, or a bill number of one of its open bills.
          final billMatch = q.isEmpty
              ? const <String>{}
              : {for (final b in open) if (b.billNumber.toLowerCase().contains(q)) b.partyId};
          final shown = list.where((d) {
            if (q.isEmpty) return true;
            final p = parties[d.partyId];
            return (p?.name.toLowerCase().contains(q) ?? false) ||
                (p?.city.toLowerCase().contains(q) ?? false) ||
                billMatch.contains(d.partyId);
          }).toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Total payable', style: t.bodyLarge),
                    Text(formatPaise(total), style: t.headlineMedium),
                    Text('${list.length} part${list.length == 1 ? 'y' : 'ies'} · ${open.length} unpaid bill${open.length == 1 ? '' : 's'}',
                        style: t.bodyMedium),
                  ]),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                onChanged: (v) => setState(() => _q = v.trim()),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search party or bill number'),
              ),
              const SizedBox(height: 8),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text('Nothing pending. Bills you enter will show here.',
                      textAlign: TextAlign.center, style: t.bodyLarge),
                ),
              for (final d in shown)
                Card(
                  child: ListTile(
                    title: Text(parties[d.partyId]?.name ?? 'Unknown party'),
                    subtitle: Text([
                      if ((parties[d.partyId]?.city ?? '').isNotEmpty) parties[d.partyId]!.city,
                      '${d.openBills} bill${d.openBills == 1 ? '' : 's'}',
                      if (d.oldestDate != null) 'oldest ${formatBusinessDate(d.oldestDate!, withYear: false)}',
                    ].join(' · ')),
                    trailing: Text(formatPaise(d.duePaise), style: t.titleMedium),
                    onTap: () => context.go(Routes.duesParty(d.partyId)),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
