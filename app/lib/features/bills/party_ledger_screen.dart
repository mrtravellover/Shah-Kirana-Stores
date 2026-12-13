import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money/money.dart';
import '../../core/routing/route_decision.dart';
import '../../core/session/membership.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import '../parties/party_repository.dart';
import 'adjustment_model.dart';
import 'adjustment_repository.dart';
import 'adjustment_screen.dart';
import 'bill_model.dart';
import 'bill_repository.dart';
import 'ledger.dart';

/// One party: amount due, unpaid bills (oldest first) and the full ledger with a running
/// balance, filtered by year / date range / type / bill number.
class PartyLedgerScreen extends ConsumerStatefulWidget {
  const PartyLedgerScreen({super.key, required this.partyId});
  final String partyId;

  @override
  ConsumerState<PartyLedgerScreen> createState() => _PartyLedgerScreenState();
}

class _PartyLedgerScreenState extends ConsumerState<PartyLedgerScreen> {
  bool _ledger = false;
  late LedgerPeriod _period = LedgerPeriod.fy(financialYear(todayInIndia()));
  final Set<LedgerType> _types = {};
  String _billQuery = '';

  List<LedgerPeriod> _periodChoices() {
    final today = todayInIndia();
    final fy = financialYear(today);
    final start = int.parse(fy.substring(0, 4));
    String fyName(int s) => '$s-${'${s + 1}'.substring(2)}';
    final year = int.parse(today.substring(0, 4));
    return [
      LedgerPeriod.fy(fy),
      LedgerPeriod.fy(fyName(start - 1)),
      LedgerPeriod.calendarYear(year),
      LedgerPeriod.calendarYear(year - 1),
      LedgerPeriod.all,
    ];
  }

  Future<void> _pickPeriod() async {
    final choices = _periodChoices();
    final picked = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final p in choices)
            ListTile(
              title: Text(p.label),
              subtitle: p.from == null ? null : Text('${formatBusinessDate(p.from!)} – ${formatBusinessDate(p.to!)}'),
              trailing: p.label == _period.label ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(c, p),
            ),
          ListTile(
            leading: const Icon(Icons.date_range),
            title: const Text('Choose dates…'),
            onTap: () => Navigator.pop(c, 'custom'),
          ),
        ]),
      ),
    );
    if (picked is LedgerPeriod) setState(() => _period = picked);
    if (picked == 'custom' && mounted) {
      final r = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2015),
        lastDate: DateTime.now().add(const Duration(days: 60)),
      );
      if (r != null) {
        final from = businessDate(r.start);
        final to = businessDate(r.end);
        setState(() => _period = LedgerPeriod(
            '${formatBusinessDate(from)} – ${formatBusinessDate(to)}', from: from, to: to));
      }
    }
  }

  Future<void> _chooseBillForReturn(List<Bill> open) async {
    final bill = await showModalBottomSheet<Bill>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Which bill were the goods from?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            for (final b in open)
              ListTile(
                title: Text(b.label),
                subtitle: Text([formatBusinessDate(b.billDate), if (b.description.isNotEmpty) b.description].join(' · ')),
                trailing: Text(formatPaise(b.remainingPaise)),
                onTap: () => Navigator.pop(c, b),
              ),
          ]),
        ),
      ),
    );
    if (bill != null && mounted) context.push(Routes.billReturn(bill.id));
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(sessionProvider).membership;
    final party = ref.watch(partiesProvider).value?.where((p) => p.id == widget.partyId).firstOrNull;
    final bills = ref.watch(partyBillsProvider(widget.partyId));
    final adjs = ref.watch(partyAdjustmentsProvider(widget.partyId));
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
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      if (open.isNotEmpty && canRecord(m, AdjKind.goodsReturn))
                        FilledButton.tonalIcon(
                          onPressed: () => _chooseBillForReturn(open),
                          icon: const Icon(Icons.assignment_return_outlined),
                          label: const Text('Goods returned'),
                        ),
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
              ] else
                ...adjs.when(
                  loading: () => [const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))],
                  error: (_, _) => [const ErrorBox('Could not load returns and credits.')],
                  data: (a) => _ledgerSection(context, viewLedger(partyLedger(all, a),
                      period: _period, types: _types, billQuery: _billQuery)),
                ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _ledgerSection(BuildContext context, LedgerView v) {
    final t = Theme.of(context).textTheme;
    final filtered = _types.isNotEmpty || _billQuery.isNotEmpty;
    return [
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _pickPeriod,
            icon: const Icon(Icons.calendar_month),
            label: Text(_period.label, overflow: TextOverflow.ellipsis),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 150,
          child: TextField(
            onChanged: (s) => setState(() => _billQuery = s),
            decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), labelText: 'Bill No.'),
          ),
        ),
      ]),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 0, children: [
        for (final ty in LedgerType.values)
          FilterChip(
            label: Text(ty.label),
            selected: _types.contains(ty),
            onSelected: (on) => setState(() => on ? _types.add(ty) : _types.remove(ty)),
          ),
      ]),
      const SizedBox(height: 6),
      _BalanceRow(label: 'Opening balance', amountPaise: v.openingPaise),
      if (v.lines.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Text('Nothing in this period${filtered ? ' with these filters' : ''}.',
              textAlign: TextAlign.center, style: t.bodyLarge),
        ),
      for (final l in v.lines) _LedgerTile(line: l),
      _BalanceRow(label: 'Closing balance', amountPaise: v.closingPaise),
      if (v.totals.isNotEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Totals${filtered ? ' (shown lines)' : ''}', style: t.titleSmall),
              for (final ty in LedgerType.values)
                if (v.totals[ty] != null)
                  Row(children: [
                    Expanded(child: Text(ty.label)),
                    Text(_signed(v.totals[ty]!)),
                  ]),
            ]),
          ),
        ),
      if (filtered)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Opening, closing and "Balance" figures always include every entry.', style: t.bodySmall),
        ),
    ];
  }
}

String _signed(int p) => '${p >= 0 ? '+' : '−'}${formatPaise(p.abs())}';

class _BalanceRow extends StatelessWidget {
  const _BalanceRow({required this.label, required this.amountPaise});
  final String label;
  final int amountPaise;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(children: [
        Expanded(child: Text(label, style: t.titleSmall)),
        Text(formatPaise(amountPaise), style: t.titleSmall),
      ]),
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
    final laterReversed = !line.isReversal &&
        ((line.adjustment?.isReversed ?? false) || (line.adjustment == null && (b?.isReversed ?? false)));
    return Card(
      child: ListTile(
        dense: true,
        title: Text(line.title),
        subtitle: Text([
          formatBusinessDate(line.date),
          if (line.note.isNotEmpty) line.note,
          if (laterReversed) 'Reversed later',
        ].join(' · ')),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(_signed(line.amountPaise), style: t.titleSmall),
          Text('Balance ${formatPaise(line.balancePaise)}', style: t.bodySmall),
        ]),
        onTap: b == null ? null : () => context.push(Routes.bill(b.id)),
      ),
    );
  }
}
