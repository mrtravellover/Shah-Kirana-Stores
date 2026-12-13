import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/firebase/app_action.dart';
import '../../core/money/money.dart';
import '../../core/routing/route_decision.dart';
import '../../core/session/membership.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import '../parties/party_model.dart';
import '../parties/party_repository.dart';
import 'adjustment_model.dart';
import 'adjustment_screen.dart';
import 'bill_model.dart';
import 'bill_repository.dart';
import 'entry_draft.dart';

/// Who may reverse or correct [bill] (mirrors firestore.rules reverseOk).
bool canChangeBill(Membership? m, Bill bill) =>
    m != null &&
    bill.untouched &&
    (m.isOwner || (m.role == MemberRole.entryOperator && bill.createdBy == m.uid));

class BillDetailScreen extends ConsumerWidget {
  const BillDetailScreen({super.key, required this.billId});
  final String billId;

  Future<void> _reverse(BuildContext context, WidgetRef ref, Bill bill) async {
    final reason = await showDialog<String>(context: context, builder: (_) => const _ReasonDialog());
    if (reason == null) return;
    final b = ref.read(sessionProvider).membership!.businessId;
    try {
      await ref.read(billRepositoryProvider).reverse(b, bill, reason);
      if (context.mounted) showSnack(context, '${bill.label} reversed. It no longer counts as due.');
    } catch (e) {
      if (context.mounted) showSnack(context, e is AppActionError ? e.message : 'Could not reverse the bill.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(sessionProvider).membership;
    final bill = ref.watch(billProvider(billId));
    final parties = {for (final p in ref.watch(partiesProvider).value ?? const <Party>[]) p.id: p};
    final names = ref.watch(memberNamesProvider).value ?? const {};
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: const WorkspaceAppBar(title: 'Bill', showBack: true),
      body: bill.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Padding(padding: EdgeInsets.all(16), child: ErrorBox('Could not load this bill.')),
        data: (b) {
          if (b == null) {
            return const Padding(padding: EdgeInsets.all(16), child: ErrorBox('This bill was not found.'));
          }
          final party = parties[b.partyId];
          Widget row(String label, String value, {bool strong = false}) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 130, child: Text(label, style: t.bodyMedium)),
                  Expanded(child: Text(value, style: strong ? t.titleMedium : t.bodyLarge)),
                ]),
              );
          final canChange = canChangeBill(m, b);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(party?.name ?? 'Unknown party', style: t.titleLarge)),
                      _StatusChip(bill: b),
                    ]),
                    const SizedBox(height: 8),
                    row('Bill No.', b.billNumber.isEmpty ? '(none)' : b.billNumber),
                    row('Date', formatBusinessDate(b.billDate)),
                    if (b.description.isNotEmpty) row('Description', b.description),
                    row('Amount', formatPaise(b.originalPaise), strong: true),
                    if (b.returnedPaise > 0) row('Goods returned', '− ${formatPaise(b.returnedPaise)}'),
                    if (b.discountedPaise > 0) row('Cash discount', '− ${formatPaise(b.discountedPaise)}'),
                    if (b.creditedPaise > 0) row('Credit', '− ${formatPaise(b.creditedPaise)}'),
                    if (b.paidPaise > 0) row('Paid', '− ${formatPaise(b.paidPaise)}'),
                    if (!b.isReversed) row('Remaining', formatPaise(b.remainingPaise), strong: true),
                    row('Entered by', names[b.createdBy] ?? 'A member'),
                    if (b.createdAt != null) row('Entered on', formatBusinessDate(todayInIndia(b.createdAt))),
                    if (b.duplicateReason.isNotEmpty) row('Saved as duplicate', b.duplicateReason),
                  ]),
                ),
              ),
              if (b.isReversed)
                Card(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Reversed', style: t.titleMedium),
                      if (b.reversedAt != null) row('On', formatBusinessDate(todayInIndia(b.reversedAt))),
                      if (b.reversedBy != null) row('By', names[b.reversedBy] ?? 'A member'),
                      row('Reason', b.reversalReason ?? ''),
                      if (b.replacedByBillId != null)
                        TextButton.icon(
                          onPressed: () => context.push(Routes.bill(b.replacedByBillId!)),
                          icon: const Icon(Icons.arrow_forward),
                          label: const Text('Open the corrected bill'),
                        ),
                    ]),
                  ),
                ),
              BillAdjustmentsCard(bill: b),
              if (b.replacesBillId != null)
                TextButton.icon(
                  onPressed: () => context.push(Routes.bill(b.replacesBillId!)),
                  icon: const Icon(Icons.history),
                  label: const Text('This bill corrects an earlier one: open it'),
                ),
              const SizedBox(height: 8),
              if (b.isOpen && canRecord(m, AdjKind.goodsReturn)) ...[
                FilledButton.icon(
                  onPressed: () => context.push(Routes.billReturn(b.id)),
                  icon: const Icon(Icons.assignment_return_outlined),
                  label: const Text('Goods returned'),
                ),
                const SizedBox(height: 8),
              ],
              if (b.isOpen && canRecord(m, AdjKind.credit)) ...[
                OutlinedButton.icon(
                  onPressed: () => context.push(Routes.billCredit(b.id)),
                  icon: const Icon(Icons.price_change_outlined),
                  label: const Text('Other credit (rate difference etc.)'),
                ),
                const SizedBox(height: 8),
              ],
              if (canChange) ...[
                FilledButton.tonalIcon(
                  onPressed: () => context.push(Routes.billCorrect(b.id)),
                  icon: const Icon(Icons.edit),
                  label: const Text('Correct this bill'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _reverse(context, ref, b),
                  icon: const Icon(Icons.undo),
                  label: const Text('Reverse (cancel) this bill'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Bills are never deleted. Correcting keeps the old bill as "Reversed" and saves the corrected one, '
                  'linked to each other.',
                  style: t.bodyMedium,
                ),
              ] else if (!b.isReversed && m != null && m.role != MemberRole.viewer)
                Text(
                  b.untouched
                      ? 'Only the owner, or the person who entered it, can correct this bill.'
                      : 'Returns or credits are recorded against this bill. To correct or reverse the bill, '
                          'reverse those first.',
                  style: t.bodyMedium,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.bill});
  final Bill bill;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, icon) = switch (bill.status) {
      'settled' => (const Color(0xFFE6F4EA), const Color(0xFF1E6B34), Icons.check_circle),
      'reversed' => (const Color(0xFFEDEDED), const Color(0xFF444444), Icons.undo),
      'partial' => (const Color(0xFFFFF4E0), const Color(0xFF8A5A00), Icons.timelapse),
      _ => (const Color(0xFFFFE9E6), const Color(0xFF9C2A1A), Icons.schedule),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 16, color: fg),
        const SizedBox(width: 4),
        Text(bill.statusLabel, style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog();

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _c = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Reverse this bill?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('It stays in the history marked "Reversed" and stops counting as due.'),
          const SizedBox(height: 12),
          TextField(
            controller: _c,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: 'Reason (required)', errorText: _error),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final r = cleanText(_c.text);
              if (r.length < 3) {
                setState(() => _error = 'Write a short reason');
                return;
              }
              Navigator.pop(context, r.length > 200 ? r.substring(0, 200).trim() : r);
            },
            child: const Text('Reverse bill'),
          ),
        ],
      );
}

/// Correct a bill: shows the old values; saving reverses the old bill and saves the new one.
class CorrectBillScreen extends ConsumerStatefulWidget {
  const CorrectBillScreen({super.key, required this.billId});
  final String billId;

  @override
  ConsumerState<CorrectBillScreen> createState() => _CorrectBillScreenState();
}

class _CorrectBillScreenState extends ConsumerState<CorrectBillScreen> {
  final _billNo = TextEditingController();
  final _desc = TextEditingController();
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  String? _partyId;
  String? _date;
  bool _filled = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_billNo, _desc, _amount, _reason]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fill(Bill b) {
    if (_filled) return;
    _filled = true;
    _partyId = b.partyId;
    _date = b.billDate;
    _billNo.text = b.billNumber;
    _desc.text = b.description;
    final rupees = b.originalPaise ~/ 100;
    final p = b.originalPaise % 100;
    _amount.text = p == 0 ? '$rupees' : '$rupees.${'$p'.padLeft(2, '0')}';
  }

  Future<void> _save(Bill old) async {
    setState(() => _error = null);
    final draft = EntryDraft(mode: EntryMode.single, entryDate: _date!, rows: [
      DraftRow(partyId: _partyId, billNumber: _billNo.text, description: _desc.text, amountText: _amount.text),
    ]);
    final errors = rowErrors(draft, draft.rows.single);
    if (cleanText(_reason.text).length < 3) errors.add('Write why it is being corrected');
    if (errors.isNotEmpty) {
      setState(() => _error = errors.join('\n'));
      return;
    }
    final same = _partyId == old.partyId &&
        cleanBillNumber(_billNo.text) == old.billNumber &&
        cleanText(_desc.text) == old.description &&
        _date == old.billDate &&
        parseRupeesToPaise(_amount.text) == old.originalPaise;
    if (same) {
      setState(() => _error = 'Nothing was changed.');
      return;
    }
    final b = ref.read(sessionProvider).membership!.businessId;
    try {
      final newId = await ref.read(billRepositoryProvider).correct(b, old,
          partyId: _partyId!,
          billNumber: _billNo.text,
          description: _desc.text,
          date: _date!,
          amountText: _amount.text,
          reason: _reason.text);
      if (!mounted) return;
      showSnack(context, 'Bill corrected. The old one is kept as Reversed.');
      context.pushReplacement(Routes.bill(newId));
    } catch (e) {
      setState(() => _error = e is AppActionError ? e.message : 'Could not save the correction.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final bill = ref.watch(billProvider(widget.billId));
    final parties = [for (final p in ref.watch(partiesProvider).value ?? const <Party>[]) if (p.active) p];
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: const WorkspaceAppBar(title: 'Correct bill', showBack: true),
      body: bill.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Padding(padding: EdgeInsets.all(16), child: ErrorBox('Could not load this bill.')),
        data: (b) {
          if (b == null || !canChangeBill(ref.watch(sessionProvider).membership, b)) {
            return const Padding(padding: EdgeInsets.all(16), child: ErrorBox('This bill cannot be corrected.'));
          }
          _fill(b);
          if (!parties.any((p) => p.id == _partyId)) _partyId = null;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Was: ${b.label} · ${formatBusinessDate(b.billDate)} · ${formatPaise(b.originalPaise)}', style: t.bodyLarge),
              const SizedBox(height: 16),
              DropdownMenu<String>(
                initialSelection: _partyId,
                expandedInsets: EdgeInsets.zero,
                enableFilter: true,
                enableSearch: true,
                label: const Text('Party'),
                dropdownMenuEntries: [for (final p in parties) DropdownMenuEntry(value: p.id, label: p.displayName)],
                onSelected: (v) => setState(() => _partyId = v),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  final (y, m, d) = parseBusinessDate(_date!);
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: DateTime(y, m, d),
                    firstDate: DateTime(2015),
                    lastDate: DateTime.now().add(const Duration(days: 60)),
                  );
                  if (picked != null) setState(() => _date = businessDate(picked));
                },
                icon: const Icon(Icons.event),
                label: Text('Date: ${formatBusinessDate(_date!)}'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _billNo,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Bill No.'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _desc,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Description'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                decoration: const InputDecoration(labelText: '₹ Amount'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _reason,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Why is it being corrected? (required)'),
              ),
              const SizedBox(height: 16),
              if (_error != null) ...[ErrorBox(_error!), const SizedBox(height: 12)],
              BusyButton(label: 'Save correction', icon: Icons.check, onPressed: () => _save(b)),
            ],
          );
        },
      ),
    );
  }
}
