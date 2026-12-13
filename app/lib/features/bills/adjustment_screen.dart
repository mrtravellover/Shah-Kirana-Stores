import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/firebase/app_action.dart';
import '../../core/money/money.dart';
import '../../core/session/membership.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import '../parties/party_model.dart';
import '../parties/party_repository.dart';
import 'adjustment_model.dart';
import 'adjustment_repository.dart';
import 'bill_model.dart';
import 'bill_repository.dart';
import 'entry_draft.dart';

/// May the signed-in member record this kind against bills?
bool canRecord(Membership? m, AdjKind kind) =>
    m != null && (kind == AdjKind.credit ? m.isOwner : m.can(MemberPermission.recordReturns));

/// May the signed-in member reverse [a]? (mirrors firestore.rules)
bool canReverseAdjustment(Membership? m, Adjustment a) {
  if (m == null || a.isReversed) return false;
  if (a.kind == AdjKind.credit) return m.isOwner;
  return m.isOwner || (m.can(MemberPermission.recordReturns) && a.createdBy == m.uid);
}

/// Record goods returned / other credit against one bill.
class AdjustmentScreen extends ConsumerStatefulWidget {
  const AdjustmentScreen({super.key, required this.billId, required this.kind});
  final String billId;
  final AdjKind kind;

  @override
  ConsumerState<AdjustmentScreen> createState() => _AdjustmentScreenState();
}

class _AdjustmentScreenState extends ConsumerState<AdjustmentScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _ref = TextEditingController();
  String _date = todayInIndia();
  List<String> _errors = const [];

  bool get _isReturn => widget.kind == AdjKind.goodsReturn;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _ref.dispose();
    super.dispose();
  }

  Future<void> _save(Bill bill) async {
    final errors = adjustmentErrors(bill, amountText: _amount.text, note: _note.text, date: _date);
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;
    final b = ref.read(sessionProvider).membership!.businessId;
    try {
      await ref.read(adjustmentRepositoryProvider).record(b, widget.kind, bill.id,
          amountText: _amount.text, date: _date, note: _note.text, referenceNumber: _ref.text);
      if (!mounted) return;
      showSnack(context, '${widget.kind.label} ${formatPaise(parseRupeesToPaise(_amount.text))} saved on ${bill.label}.');
      context.pop();
    } catch (e) {
      setState(() => _errors = [e is AppActionError ? e.message : 'Could not save. Check your internet and try again.']);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(sessionProvider).membership;
    final bill = ref.watch(billProvider(widget.billId));
    final parties = {for (final p in ref.watch(partiesProvider).value ?? const <Party>[]) p.id: p};
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: WorkspaceAppBar(title: widget.kind.label, showBack: true),
      body: bill.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Padding(padding: EdgeInsets.all(16), child: ErrorBox('Could not load this bill.')),
        data: (b) {
          if (b == null) return const Padding(padding: EdgeInsets.all(16), child: ErrorBox('This bill was not found.'));
          if (!canRecord(m, widget.kind)) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: ErrorBox(_isReturn
                  ? 'You may not record goods returned. Ask the owner if you need to.'
                  : 'Only the owner can record other credits.'),
            );
          }
          if (!b.isOpen) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: ErrorBox(b.isReversed ? 'This bill is reversed.' : 'Nothing is due on this bill.'),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: ListTile(
                  title: Text(parties[b.partyId]?.name ?? 'Party'),
                  subtitle: Text('${b.label} · ${formatBusinessDate(b.billDate)} · amount ${formatPaise(b.originalPaise)}'),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text('Still due', style: t.bodySmall),
                    Text(formatPaise(b.remainingPaise), style: t.titleMedium),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                decoration: InputDecoration(
                  labelText: _isReturn ? '₹ Value of goods returned' : '₹ Credit amount',
                  helperText: 'At most ${formatPaise(b.remainingPaise)}',
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  final (y, mo, d) = parseBusinessDate(_date);
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: DateTime(y, mo, d),
                    firstDate: DateTime(2015),
                    lastDate: DateTime.now().add(const Duration(days: 60)),
                  );
                  if (picked != null) setState(() => _date = businessDate(picked));
                },
                icon: const Icon(Icons.event),
                label: Text('Date: ${formatBusinessDate(_date)}'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: _isReturn ? 'What was returned? (required)' : 'Reason (required)',
                  hintText: _isReturn ? 'e.g. 2 boxes damaged' : 'e.g. rate difference',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _ref,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: "Vendor's credit note number (optional)"),
              ),
              const SizedBox(height: 16),
              if (_errors.isNotEmpty) ...[ErrorBox(_errors.join('\n')), const SizedBox(height: 12)],
              SizedBox(
                height: 52,
                child: BusyButton(
                  label: _isReturn ? 'Save goods returned' : 'Save credit',
                  icon: Icons.check,
                  onPressed: () => _save(b),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Returns and credits recorded on one bill, each with Reverse where allowed.
class BillAdjustmentsCard extends ConsumerWidget {
  const BillAdjustmentsCard({super.key, required this.bill});
  final Bill bill;

  Future<void> _reverse(BuildContext context, WidgetRef ref, Adjustment a) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => ReasonDialog(
        title: 'Reverse this ${a.kind == AdjKind.goodsReturn ? 'return' : 'credit'}?',
        body: '${formatPaise(a.amountPaise)} goes back onto ${bill.label}. The record stays in history marked "Reversed".',
        action: 'Reverse',
      ),
    );
    if (reason == null) return;
    final b = ref.read(sessionProvider).membership!.businessId;
    try {
      await ref.read(adjustmentRepositoryProvider).reverse(b, a, reason);
      if (context.mounted) showSnack(context, '${a.kind.label} reversed. ${formatPaise(a.amountPaise)} is due again.');
    } catch (e) {
      if (context.mounted) showSnack(context, e is AppActionError ? e.message : 'Could not reverse it.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(sessionProvider).membership;
    final list = ref.watch(billAdjustmentsProvider(bill.id)).value ?? const <Adjustment>[];
    final names = ref.watch(memberNamesProvider).value ?? const {};
    if (list.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Returns and credits', style: t.titleMedium),
          for (final a in list)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${a.kind.label} · ${formatPaise(a.amountPaise)}',
                  style: a.isReversed ? const TextStyle(decoration: TextDecoration.lineThrough) : null),
              subtitle: Text([
                formatBusinessDate(a.date),
                a.note,
                if (a.referenceNumber.isNotEmpty) 'Credit note ${a.referenceNumber}',
                'by ${names[a.createdBy] ?? 'a member'}',
                if (a.isReversed) 'Reversed: ${a.reversalReason ?? ''}',
              ].join(' · ')),
              trailing: canReverseAdjustment(m, a)
                  ? TextButton(onPressed: () => _reverse(context, ref, a), child: const Text('Reverse'))
                  : null,
            ),
        ]),
      ),
    );
  }
}

/// Asks for a reason (3–200 letters). Pops with the cleaned reason, or null.
class ReasonDialog extends StatefulWidget {
  const ReasonDialog({super.key, required this.title, required this.body, required this.action});
  final String title;
  final String body;
  final String action;

  @override
  State<ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<ReasonDialog> {
  final _c = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.body),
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
            child: Text(widget.action),
          ),
        ],
      );
}
