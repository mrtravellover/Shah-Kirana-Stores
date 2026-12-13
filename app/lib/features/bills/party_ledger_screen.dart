import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money/money.dart';
import '../../core/routing/route_decision.dart';
import '../../core/session/membership.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import '../parties/party_repository.dart';
import 'bill_model.dart';
import 'bill_repository.dart';
import 'ledger.dart';

/// One party: amount due, unpaid bills (oldest first) and the full ledger with a running balance.
class PartyLedgerScreen extends ConsumerStatefulWidget {
  const PartyLedgerScreen({super.key, required this.partyId});
  final String partyId;

  @override
  ConsumerState<PartyLedgerScreen> createState() => _PartyLedgerScreenState();
}

class _PartyLedgerScreenState extends ConsumerState<PartyLedgerScreen> {
  bool _ledger = false;

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(sessionProvider).membership;
    final party = ref.watch(partiesProvider).value?.where((p) => p.id == widget.partyId).firstOrNull;
    final bills = ref.watch(partyBillsProvider(widget.partyId));
    final t = Theme.of(context).textTheme;
    final canEnter = m != null && m.role != MemberRole.viewer;
    final location = GoRouterState.of(context).matchedLocation;
    final editRoute = location.startsWith(Routes.parties) ? Routes.partyEdit(widget.partyId) : null;

    return Scaffold(
      appBar: WorkspaceAppBar(title: party?.name ?? 'Party', showBack: true),
      floatingActionButton: canEnter && (party?.active ?? false)
          ? FloatingActionButton.extended(
              onPressed: () => context.push('${Routes.entryOne}?party=${widget.partyId}'),
              icon: const Icon(Icons.note_add_outlined),
              label: const Text('Add bill'),
            )
          : null,
      body: bills.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Padding(padding: EdgeInsets.all(16), child: ErrorBox('Could not load this party\'s bills.')),
        data: (all) {
          final open = all.where((b) => b.isOpen).toList()..sort((a, b) => a.billDate.compareTo(b.billDate));
          final due = open.fold<int>(0, (s, b) => s + b.remainingPaise);
          final lines = partyLedger(all);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if ((party?.city ?? '').isNotEmpty) Text(party!.city, style: t.bodyMedium),
                    Text('Amount due', style: t.bodyLarge),
                    Text(formatPaise(due), style: t.headlineMedium),
                    Text('${open.length} unpaid bill${open.length == 1 ? '' : 's'}'
                        '${open.isEmpty ? '' : ' · oldest ${formatBusinessDate(open.first.billDate)}'}'),
                    if (party != null && !party.active)
                      const Padding(padding: EdgeInsets.only(top: 6), child: Text('This party is switched off.')),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, children: [
                      if (editRoute != null)
                        OutlinedButton.icon(
                          onPressed: () => context.go(editRoute),
                          icon: Icon(m?.isOwner ?? false ? Icons.edit : Icons.info_outline),
                          label: Text(m?.isOwner ?? false ? 'Edit party details' : 'Party details'),
                        ),
                    ]),
                  ]),
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Unpaid bills')),
                  ButtonSegment(value: true, label: Text('Full ledger')),
                ],
                selected: {_ledger},
                onSelectionChanged: (s) => setState(() => _ledger = s.first),
              ),
              const SizedBox(height: 8),
              if (!_ledger) ...[
                if (open.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text('No unpaid bills.', textAlign: TextAlign.center, style: t.bodyLarge),
                  ),
                for (final b in open) BillTile(bill: b),
              ] else ...[
                if (lines.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text('No bills yet.', textAlign: TextAlign.center, style: t.bodyLarge),
                  ),
                for (final l in lines.reversed) _LedgerTile(line: l),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// A bill in a list: number, date, description, original and remaining amount, status as text.
class BillTile extends StatelessWidget {
  const BillTile({super.key, required this.bill, this.partyName});
  final Bill bill;
  final String? partyName;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final b = bill;
    return Card(
      child: ListTile(
        title: Text(partyName ?? b.label),
        subtitle: Text([
          if (partyName != null) b.label,
          formatBusinessDate(b.billDate),
          if (b.description.isNotEmpty) b.description,
          b.statusLabel,
        ].join(' · ')),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(formatPaise(b.isReversed ? b.originalPaise : b.remainingPaise),
              style: t.titleMedium?.copyWith(decoration: b.isReversed ? TextDecoration.lineThrough : null)),
          if (b.remainingPaise != b.originalPaise && !b.isReversed)
            Text('of ${formatPaise(b.originalPaise)}', style: t.bodySmall),
        ]),
        onTap: () => context.push(Routes.bill(b.id)),
      ),
    );
  }
}

class _LedgerTile extends StatelessWidget {
  const _LedgerTile({required this.line});
  final LedgerLine line;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final b = line.bill;
    final title = line.isReversal ? 'Reversed: ${b.label}' : b.label;
    return Card(
      child: ListTile(
        dense: true,
        title: Text(title),
        subtitle: Text([
          formatBusinessDate(line.date),
          if (line.isReversal && (b.reversalReason ?? '').isNotEmpty) b.reversalReason!,
          if (!line.isReversal && b.description.isNotEmpty) b.description,
          if (!line.isReversal && b.isReversed) 'Reversed later',
        ].join(' · ')),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('${line.amountPaise >= 0 ? '+' : '−'}${formatPaise(line.amountPaise.abs())}', style: t.titleSmall),
          Text('Balance ${formatPaise(line.balancePaise)}', style: t.bodySmall),
        ]),
        onTap: () => context.push(Routes.bill(b.id)),
      ),
    );
  }
}
