import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/firebase/app_action.dart';
import '../../core/routing/route_decision.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import 'party_model.dart';
import 'party_repository.dart';

/// Add a party ([partyId] null) or view/edit one. Only the owner edits and sees bank
/// details; others see the details read-only.
class PartyFormScreen extends ConsumerStatefulWidget {
  const PartyFormScreen({super.key, this.partyId});
  final String? partyId;

  @override
  ConsumerState<PartyFormScreen> createState() => _PartyFormScreenState();
}

class _PartyFormScreenState extends ConsumerState<PartyFormScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _city = TextEditingController();
  final _gst = TextEditingController();
  final _phone = TextEditingController();
  final _notes = TextEditingController();
  final _account = TextEditingController();
  final _ifsc = TextEditingController();
  final _bankName = TextEditingController();
  final _holder = TextEditingController();
  bool _active = true;
  bool _filled = false;
  bool _bankLoaded = false;
  BankDetails _bankBefore = const BankDetails();
  String? _error;

  bool get _isNew => widget.partyId == null;

  @override
  void dispose() {
    for (final c in [_name, _city, _gst, _phone, _notes, _account, _ifsc, _bankName, _holder]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fill(Party p) {
    if (_filled) return;
    _filled = true;
    _name.text = p.name;
    _city.text = p.city;
    _gst.text = p.gstin;
    _phone.text = p.phone;
    _notes.text = p.notes;
    _active = p.active;
  }

  Future<void> _loadBank(String b) async {
    if (_bankLoaded || _isNew) return;
    _bankLoaded = true;
    try {
      final bank = await ref.read(partyRepositoryProvider).bankDetails(b, widget.partyId!);
      if (!mounted) return;
      setState(() {
        _bankBefore = bank;
        _account.text = bank.accountNumber;
        _ifsc.text = bank.ifsc;
        _bankName.text = bank.bankName;
        _holder.text = bank.accountHolder;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e is AppActionError ? e.message : 'Could not load bank details.');
    }
  }

  BankDetails get _bankNow => BankDetails(
        accountNumber: PartyRules.account(_account.text),
        ifsc: PartyRules.code(_ifsc.text),
        bankName: PartyRules.clean(_bankName.text),
        accountHolder: PartyRules.clean(_holder.text),
      );

  bool _sameBank(BankDetails a, BankDetails b) =>
      a.accountNumber == b.accountNumber && a.ifsc == b.ifsc && a.bankName == b.bankName && a.accountHolder == b.accountHolder;

  Future<void> _save(String b, bool isOwner, Party? before) async {
    setState(() => _error = null);
    if (!_form.currentState!.validate()) return;
    final repo = ref.read(partyRepositoryProvider);
    try {
      if (before == null) {
        await repo.add(b,
            name: _name.text,
            city: _city.text,
            gstin: _gst.text,
            phone: _phone.text,
            notes: _notes.text,
            bank: isOwner ? _bankNow : null);
        if (mounted) showSnack(context, 'Party added.');
      } else {
        await repo.update(b, before,
            name: _name.text,
            city: _city.text,
            gstin: _gst.text,
            phone: _phone.text,
            notes: _notes.text,
            active: _active,
            bank: _bankNow,
            bankChanged: !_sameBank(_bankNow, _bankBefore));
        if (mounted) showSnack(context, 'Changes saved.');
      }
      if (mounted) context.go(Routes.parties);
    } catch (e) {
      if (mounted) setState(() => _error = e is AppActionError ? e.message : 'Could not save. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(sessionProvider).membership;
    final b = m?.businessId;
    final isOwner = m?.isOwner ?? false;
    final theme = Theme.of(context);

    Party? party;
    if (!_isNew) {
      final all = ref.watch(partiesProvider);
      if (all.isLoading && !all.hasValue) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      party = all.value?.where((p) => p.id == widget.partyId).firstOrNull;
      if (party == null) {
        return Scaffold(
          appBar: const WorkspaceAppBar(title: 'Party', showBack: true),
          body: const Padding(padding: EdgeInsets.all(16), child: ErrorBox('This party was not found.')),
        );
      }
      _fill(party);
      if (isOwner && b != null) _loadBank(b);
    }
    final editable = _isNew || isOwner;

    Widget field(TextEditingController c, String label,
            {String? Function(String)? check,
            TextInputType? keyboard,
            TextCapitalization caps = TextCapitalization.characters,
            List<TextInputFormatter>? formatters,
            int maxLines = 1,
            String? helper}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: TextFormField(
            controller: c,
            readOnly: !editable,
            keyboardType: keyboard,
            textCapitalization: caps,
            inputFormatters: formatters,
            maxLines: maxLines,
            decoration: InputDecoration(labelText: label, helperText: editable ? helper : null),
            validator: check == null ? null : (v) => check(v ?? ''),
          ),
        );

    return Scaffold(
      appBar: WorkspaceAppBar(title: _isNew ? 'Add party' : (editable ? 'Edit party' : 'Party'), showBack: true),
      body: b == null
          ? const SizedBox.shrink()
          : Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  field(_name, 'Party name *', check: PartyRules.nameError),
                  field(_city, 'City', check: PartyRules.cityError),
                  field(_gst, 'GST number', check: PartyRules.gstError, helper: 'Optional. 15 characters.'),
                  field(_phone, 'Phone', check: PartyRules.phoneError, keyboard: TextInputType.phone),
                  field(_notes, 'Notes',
                      check: PartyRules.notesError, caps: TextCapitalization.sentences, maxLines: 3),
                  if (isOwner) ...[
                    const SizedBox(height: 8),
                    Row(children: [
                      Icon(Icons.lock_outline, size: 20, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      Text('Bank details (only you can see these)', style: theme.textTheme.titleMedium),
                    ]),
                    const SizedBox(height: 12),
                    field(_account, 'Account number',
                        check: PartyRules.accountError,
                        keyboard: TextInputType.number,
                        formatters: [FilteringTextInputFormatter.digitsOnly]),
                    field(_ifsc, 'IFSC', check: PartyRules.ifscError, helper: 'Like SBIN0001234'),
                    field(_bankName, 'Bank name',
                        check: (v) => PartyRules.clean(v).length > 60 ? 'Bank name is too long' : null),
                    field(_holder, 'Account holder name',
                        check: (v) => PartyRules.clean(v).length > 80 ? 'Name is too long' : null),
                  ],
                  if (!_isNew && isOwner)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Party is active'),
                      subtitle: Text(_active
                          ? 'Shown in lists and bill entry'
                          : 'Switched off: hidden from bill entry. Its history is kept.'),
                      value: _active,
                      onChanged: (v) => setState(() => _active = v),
                    ),
                  const SizedBox(height: 12),
                  if (_error != null) ...[ErrorBox(_error!), const SizedBox(height: 12)],
                  if (editable)
                    BusyButton(
                      label: _isNew ? 'Add party' : 'Save changes',
                      icon: Icons.check,
                      onPressed: () => _save(b, isOwner, party),
                    )
                  else
                    Text('Only the owner can change party details.',
                        textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
    );
  }
}
