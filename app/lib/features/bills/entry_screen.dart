import 'dart:async';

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
import 'bill_model.dart';
import 'bill_repository.dart';
import 'drafts.dart';
import 'entry_draft.dart';

/// Bill entry (PRD §4 "Entry"): Bulk Entry (many parties), party-first, or one bill.
/// Typing is kept on the device as a draft; Save All sends it in safe, retryable chunks.
class EntryScreen extends ConsumerStatefulWidget {
  const EntryScreen({super.key, this.single = false, this.presetPartyId});

  /// "Add one bill": one row, its own draft.
  final bool single;
  final String? presetPartyId;

  @override
  ConsumerState<EntryScreen> createState() => _EntryScreenState();
}

class _RowUi {
  _RowUi(DraftRow r)
    : party = TextEditingController(text: r.partyName),
      billNo = TextEditingController(text: r.billNumber),
      desc = TextEditingController(text: r.description),
      amount = TextEditingController(text: r.amountText),
      reason = TextEditingController(text: r.duplicateReason);
  final TextEditingController party, billNo, desc, amount, reason;
  final partyFocus = FocusNode();
  final billNoFocus = FocusNode();
  final descFocus = FocusNode();
  final amountFocus = FocusNode();
  final key = GlobalKey();

  void dispose() {
    for (final c in [party, billNo, desc, amount, reason]) {
      c.dispose();
    }
    for (final f in [partyFocus, billNoFocus, descFocus, amountFocus]) {
      f.dispose();
    }
  }
}

class _Saved {
  const _Saved({required this.rows, required this.draft, required this.totalPaise, required this.offline});
  final List<DraftRow> rows;
  final EntryDraft draft;
  final int totalPaise;
  final bool offline;
}

class _EntryScreenState extends ConsumerState<EntryScreen> {
  EntryDraft? _draft;
  String? _business;
  final _ui = <String, _RowUi>{};
  final _headerParty = TextEditingController();
  final _headerPartyFocus = FocusNode();
  final _note = TextEditingController();
  Map<String, DuplicateHit> _dups = {};
  bool _showErrors = false;
  String? _error;
  String? _progress;
  _Saved? _saved;
  Timer? _persistTimer;

  EntryMode get _mode => _draft!.mode;

  @override
  void dispose() {
    _persistTimer?.cancel();
    _flushPersist();
    for (final u in _ui.values) {
      u.dispose();
    }
    _headerParty.dispose();
    _headerPartyFocus.dispose();
    _note.dispose();
    super.dispose();
  }

  // ---------- draft load / persist ----------

  void _load(String b, EntryMode mode) {
    final store = ref.read(draftStoreProvider);
    final d = store.load(b, mode);
    if (widget.single && widget.presetPartyId != null && d.filledRows.isEmpty) {
      final p = ref.read(partiesProvider).value?.where((x) => x.id == widget.presetPartyId).firstOrNull;
      if (p != null) {
        d.rows.first
          ..partyId = p.id
          ..partyName = p.displayName;
      }
    }
    for (final u in _ui.values) {
      u.dispose();
    }
    _ui.clear();
    _draft = d;
    _business = b;
    _headerParty.text = d.partyName;
    _note.text = d.note;
    _dups = {};
    _showErrors = false;
    _error = null;
  }

  void _changed() {
    setState(() {});
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 400), _flushPersist);
  }

  void _flushPersist() {
    final d = _draft;
    final b = _business;
    if (d == null || b == null) return;
    unawaited(ref.read(draftStoreProvider).save(b, d));
  }

  _RowUi _uiFor(DraftRow r) => _ui.putIfAbsent(r.id, () => _RowUi(r));

  void _addRow({bool focus = true}) {
    final d = _draft!;
    final r = DraftRow();
    d.rows.add(r);
    _changed();
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ui = _uiFor(r);
        (_mode == EntryMode.bulk ? ui.partyFocus : ui.billNoFocus).requestFocus();
        final ctx = ui.key.currentContext;
        if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 200));
      });
    }
  }

  void _removeRow(DraftRow r) {
    final d = _draft!;
    d.rows.remove(r);
    _ui.remove(r.id)?.dispose();
    _dups.remove(r.id);
    if (d.rows.isEmpty) d.rows.add(DraftRow());
    _changed();
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Clear this entry?'),
        content: const Text('All rows typed here will be removed. Bills already saved are not affected.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Clear')),
        ],
      ),
    );
    if (ok != true) return;
    final b = _business!;
    await ref.read(draftStoreProvider).clear(b, _mode);
    setState(() => _load(b, _mode));
  }

  void _switchMode(EntryMode mode) {
    _persistTimer?.cancel();
    _flushPersist();
    setState(() => _load(_business!, mode));
  }

  Future<void> _pickDate({DraftRow? row}) async {
    final d = _draft!;
    final current = row == null ? d.entryDate : d.dateOf(row);
    final (y, m, day) = parseBusinessDate(current);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(y, m, day),
      firstDate: DateTime(2015),
      lastDate: DateTime.now().add(const Duration(days: 60)),
      helpText: row == null ? 'Entry date' : 'Date of this bill',
    );
    if (picked == null) return;
    final s = businessDate(picked);
    if (row == null) {
      d.entryDate = s;
    } else {
      row.date = s == d.entryDate ? null : s;
    }
    _changed();
  }

  // ---------- save ----------

  bool _saving = false;

  /// Save All (button or Ctrl+S). One save at a time, whichever way it was started.
  Future<void> _save(Set<String> activeIds) async {
    if (_saving) return;
    _saving = true;
    try {
      await _saveNow(activeIds);
    } finally {
      _saving = false;
    }
  }

  Future<void> _saveNow(Set<String> activeIds) async {
    final d = _draft!;
    final b = _business!;
    setState(() {
      _showErrors = true;
      _error = null;
    });
    final rows = d.filledRows;
    if (rows.isEmpty) {
      setState(() => _error = 'Type at least one bill first.');
      return;
    }
    for (final r in rows) {
      if (rowErrors(d, r, activePartyIds: activeIds).isNotEmpty) {
        setState(() => _error = 'Some rows need attention (marked ✗).');
        _scrollTo(r);
        return;
      }
    }
    final online = ref.read(onlineProvider).value ?? true;
    if (online) {
      try {
        _dups = await ref.read(billRepositoryProvider).findDuplicates(b, d);
      } catch (_) {
        _dups = {}; // the check is a convenience; saving still works without it
      }
      final unconfirmed = rows.where((r) => _dups.containsKey(r.id) && !r.duplicateAck).toList();
      if (unconfirmed.isNotEmpty) {
        setState(
          () => _error =
              'Possible duplicate bills (marked ⚠). Fix the bill number, or tick '
              '"Save duplicate anyway" with a reason.',
        );
        _scrollTo(unconfirmed.first);
        return;
      }
    }
    final (count, total) = d.totals;
    if (!online) {
      await _toOutbox(d, rows, total);
      return;
    }
    d.sending = true;
    await ref.read(draftStoreProvider).save(b, d);
    try {
      await ref
          .read(billRepositoryProvider)
          .saveDraft(
            b,
            d,
            onChunk: (done, n) => mounted && n > 1 ? setState(() => _progress = 'Saved part $done of $n...') : null,
          );
      await ref.read(draftStoreProvider).clear(b, d.mode);
      if (!mounted) return;
      setState(() {
        _progress = null;
        _saved = _Saved(rows: rows, draft: d, totalPaise: total, offline: false);
      });
      showSnack(context, '$count bill${count == 1 ? '' : 's'} saved · ${formatPaise(total)}');
    } on AppActionError catch (e) {
      if (e.code == 'timeout' || e.code == 'unavailable' || e.code == 'deadline-exceeded') {
        await _toOutbox(d, rows, total);
      } else if (mounted) {
        setState(() {
          _progress = null;
          _error = e.message;
        });
      }
    }
  }

  Future<void> _toOutbox(EntryDraft d, List<DraftRow> rows, int total) async {
    final b = _business!;
    await ref.read(outboxProvider.notifier).add(d);
    await ref.read(draftStoreProvider).clear(b, d.mode);
    if (!mounted) return;
    setState(() {
      _progress = null;
      _saved = _Saved(rows: rows, draft: d, totalPaise: total, offline: true);
    });
  }

  void _scrollTo(DraftRow r) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _ui[r.id]?.key.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), alignment: 0.1);
    });
  }

  void _startNew() {
    final b = _business!;
    final keepDate = _saved?.draft.entryDate;
    final mode = _saved?.draft.mode ?? _mode;
    setState(() {
      _saved = null;
      _load(b, mode);
      if (keepDate != null) _draft!.entryDate = keepDate;
    });
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(sessionProvider).membership;
    final b = m?.businessId;
    final parties = ref.watch(partiesProvider);
    if (b == null || parties.isLoading && !parties.hasValue) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (m!.role == MemberRole.viewer) {
      return Scaffold(
        appBar: const WorkspaceAppBar(title: 'Bill Entry'),
        body: const Padding(
          padding: EdgeInsets.all(16),
          child: ErrorBox('Your access is "View only", so you cannot enter bills. Ask the owner if you need to.'),
        ),
      );
    }
    if (_draft == null || _business != b) _load(b, widget.single ? EntryMode.single : EntryMode.bulk);
    final active = [
      for (final p in parties.value ?? const <Party>[])
        if (p.active) p,
    ];
    final activeIds = {for (final p in active) p.id};
    final canAddParty = m.can(MemberPermission.quickAddParty);
    final title = widget.single ? 'Add one bill' : 'Bill Entry';

    if (_saved != null) {
      return Scaffold(
        appBar: WorkspaceAppBar(title: title, showBack: widget.single),
        body: _SavedView(saved: _saved!, onNew: _startNew),
      );
    }

    final d = _draft!;
    final (count, total) = d.totals;
    final insideDups = duplicatesInsideDraft(d);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () => _save(activeIds),
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () => _save(activeIds),
      },
      child: Scaffold(
        appBar: WorkspaceAppBar(title: title, showBack: widget.single),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  if (!widget.single)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SegmentedButton<EntryMode>(
                        segments: const [
                          ButtonSegment(
                            value: EntryMode.bulk,
                            icon: Icon(Icons.view_list),
                            label: Text('Many parties'),
                          ),
                          ButtonSegment(value: EntryMode.party, icon: Icon(Icons.person), label: Text('One party')),
                        ],
                        selected: {d.mode},
                        onSelectionChanged: (s) => _switchMode(s.first),
                      ),
                    ),
                  _Header(
                    draft: d,
                    count: count,
                    total: total,
                    note: _note,
                    onNote: (v) {
                      d.note = v;
                      _changed();
                    },
                    onPickDate: () => _pickDate(),
                    onClear: _clearAll,
                  ),
                  if (d.mode == EntryMode.party)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: _PartyField(
                          controller: _headerParty,
                          focusNode: _headerPartyFocus,
                          parties: active,
                          canAdd: canAddParty,
                          label: 'Party for all these bills',
                          error: _showErrors && (d.partyId == null) ? 'Choose a party' : null,
                          onSelected: (p) {
                            d.partyId = p.id;
                            d.partyName = p.displayName;
                            _changed();
                            final first = d.rows.first;
                            WidgetsBinding.instance.addPostFrameCallback(
                              (_) => _uiFor(first).billNoFocus.requestFocus(),
                            );
                          },
                          onCleared: () {
                            d.partyId = null;
                            d.partyName = '';
                            _changed();
                          },
                        ),
                      ),
                    ),
                  for (var i = 0; i < d.rows.length; i++)
                    _RowCard(
                      key: ValueKey(d.rows[i].id),
                      index: i,
                      draft: d,
                      row: d.rows[i],
                      ui: _uiFor(d.rows[i]),
                      parties: active,
                      canAddParty: canAddParty,
                      showParty: d.mode == EntryMode.bulk || d.mode == EntryMode.single,
                      errors: _showErrors && !d.rows[i].isBlank
                          ? rowErrors(d, d.rows[i], activePartyIds: activeIds)
                          : const [],
                      duplicate:
                          _dups[d.rows[i].id] ??
                          (insideDups.containsKey(d.rows[i].id)
                              ? DuplicateHit(
                                  billId: '',
                                  billDate: '',
                                  amountPaise: 0,
                                  inDraftRow: insideDups[d.rows[i].id],
                                )
                              : null),
                      partyName: (id) => active.where((p) => p.id == id).firstOrNull?.displayName ?? '',
                      showReady: _showErrors,
                      isLast: i == d.rows.length - 1,
                      single: widget.single,
                      onChanged: _changed,
                      onNext: () {
                        if (widget.single) return;
                        if (i == d.rows.length - 1) {
                          _addRow();
                        } else {
                          final next = _uiFor(d.rows[i + 1]);
                          (d.mode == EntryMode.bulk ? next.partyFocus : next.billNoFocus).requestFocus();
                        }
                      },
                      onCopyParty: i == 0 || d.mode != EntryMode.bulk
                          ? null
                          : () {
                              final prev = d.rows[i - 1];
                              d.rows[i]
                                ..partyId = prev.partyId
                                ..partyName = prev.partyName;
                              _uiFor(d.rows[i]).party.text = prev.partyName;
                              _changed();
                            },
                      onPickDate: () => _pickDate(row: d.rows[i]),
                      onRemove: widget.single ? null : () => _removeRow(d.rows[i]),
                    ),
                  if (!widget.single)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => _addRow(),
                        icon: const Icon(Icons.add),
                        label: const Text('Add row'),
                      ),
                    ),
                ],
              ),
            ),
            _Footer(
              count: count,
              total: total,
              single: widget.single,
              error: _error,
              progress: _progress,
              onSave: () => _save(activeIds),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- header ----------

class _Header extends StatelessWidget {
  const _Header({
    required this.draft,
    required this.count,
    required this.total,
    required this.note,
    required this.onNote,
    required this.onPickDate,
    required this.onClear,
  });
  final EntryDraft draft;
  final int count;
  final int total;
  final TextEditingController note;
  final ValueChanged<String> onNote;
  final VoidCallback onPickDate;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onPickDate,
                    icon: const Icon(Icons.event),
                    label: Text('Date: ${formatBusinessDate(draft.entryDate)}'),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  onSelected: (v) => v == 'clear' ? onClear() : null,
                  itemBuilder: (_) => const [PopupMenuItem(value: 'clear', child: Text('Clear all rows'))],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextField(
                controller: note,
                onChanged: onNote,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Note for this entry (optional)', isDense: true),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              count == 0 ? 'No bills yet' : '$count bill${count == 1 ? '' : 's'} · ${formatPaise(total)}',
              style: t.titleMedium,
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- party search box ----------

const _newPartyId = '__new__';

class _PartyField extends ConsumerWidget {
  const _PartyField({
    required this.controller,
    required this.focusNode,
    required this.parties,
    required this.canAdd,
    required this.onSelected,
    required this.onCleared,
    this.label = 'Party',
    this.error,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final List<Party> parties;
  final bool canAdd;
  final ValueChanged<Party> onSelected;
  final VoidCallback onCleared;
  final String label;
  final String? error;

  static List<Party> match(List<Party> parties, String q) {
    final query = q.trim().toLowerCase();
    if (query.isEmpty) return parties.take(8).toList();
    int score(Party p) {
      final n = p.name.toLowerCase();
      if (n.startsWith(query)) return 0;
      if (n.split(' ').any((w) => w.startsWith(query))) return 1;
      if (n.contains(query)) return 2;
      if (p.city.toLowerCase().contains(query)) return 3;
      return 9;
    }

    final hits =
        [
          for (final p in parties)
            if (score(p) < 9) p,
        ]..sort((a, b) {
          final c = score(a).compareTo(score(b));
          return c != 0 ? c : a.name.compareTo(b.name);
        });
    return hits.take(8).toList();
  }

  Future<void> _quickAdd(BuildContext context, WidgetRef ref, String typed) async {
    final b = ref.read(sessionProvider).membership?.businessId;
    if (b == null) return;
    final created = await showDialog<Party>(
      context: context,
      builder: (_) => _QuickAddPartyDialog(businessId: b, initialName: typed),
    );
    if (created != null) {
      controller.text = created.displayName;
      onSelected(created);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RawAutocomplete<Party>(
      textEditingController: controller,
      focusNode: focusNode,
      displayStringForOption: (p) => p.displayName,
      optionsBuilder: (v) {
        final hits = match(parties, v.text);
        final typed = v.text.trim();
        final exact = parties.any((p) => p.name.toLowerCase() == typed.toLowerCase() || p.displayName == typed);
        return [...hits, if (canAdd && typed.length >= 2 && !exact) Party(id: _newPartyId, name: typed)];
      },
      onSelected: (p) {
        if (p.id == _newPartyId) {
          controller.text = '';
          _quickAdd(context, ref, p.name);
        } else {
          onSelected(p);
        }
      },
      fieldViewBuilder: (context, c, f, onSubmit) => TextField(
        controller: c,
        focusNode: f,
        textCapitalization: TextCapitalization.characters,
        textInputAction: TextInputAction.next,
        onSubmitted: (_) => onSubmit(),
        onChanged: (v) {
          if (v.trim().isEmpty) onCleared();
        },
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          prefixIcon: const Icon(Icons.storefront_outlined),
          errorText: error,
        ),
      ),
      optionsViewBuilder: (context, onSelect, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320, maxWidth: 520),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final p in options)
                  ListTile(
                    dense: true,
                    leading: Icon(p.id == _newPartyId ? Icons.add_business : Icons.storefront_outlined),
                    title: Text(p.id == _newPartyId ? 'Add new party "${p.name}"' : p.name),
                    subtitle: p.id == _newPartyId || p.city.isEmpty ? null : Text(p.city),
                    onTap: () => onSelect(p),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickAddPartyDialog extends ConsumerStatefulWidget {
  const _QuickAddPartyDialog({required this.businessId, required this.initialName});
  final String businessId;
  final String initialName;

  @override
  ConsumerState<_QuickAddPartyDialog> createState() => _QuickAddPartyDialogState();
}

class _QuickAddPartyDialogState extends ConsumerState<_QuickAddPartyDialog> {
  late final _name = TextEditingController(text: widget.initialName.toUpperCase());
  final _city = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _city.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final nameErr = PartyRules.nameError(_name.text) ?? PartyRules.cityError(_city.text);
    if (nameErr != null) {
      setState(() => _error = nameErr);
      return;
    }
    try {
      final id = await ref.read(partyRepositoryProvider).add(widget.businessId, name: _name.text, city: _city.text);
      if (!mounted) return;
      Navigator.pop(context, Party(id: id, name: PartyRules.clean(_name.text), city: PartyRules.clean(_city.text)));
    } catch (e) {
      setState(() => _error = e is AppActionError ? e.message : 'Could not add the party.');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add new party'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Party name'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _city,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'City (optional)'),
        ),
        if (_error != null) ...[const SizedBox(height: 12), ErrorBox(_error!)],
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      BusyButton(label: 'Add party', onPressed: _add),
    ],
  );
}

// ---------- one row ----------

class _RowCard extends StatelessWidget {
  const _RowCard({
    super.key,
    required this.index,
    required this.draft,
    required this.row,
    required this.ui,
    required this.parties,
    required this.canAddParty,
    required this.showParty,
    required this.errors,
    required this.duplicate,
    required this.partyName,
    required this.showReady,
    required this.isLast,
    required this.single,
    required this.onChanged,
    required this.onNext,
    required this.onCopyParty,
    required this.onPickDate,
    required this.onRemove,
  });

  final int index;
  final EntryDraft draft;
  final DraftRow row;
  final _RowUi ui;
  final List<Party> parties;
  final bool canAddParty;
  final bool showParty;
  final List<String> errors;
  final DuplicateHit? duplicate;
  final String Function(String id) partyName;
  final bool showReady;
  final bool isLast;
  final bool single;
  final VoidCallback onChanged;
  final VoidCallback onNext;
  final VoidCallback? onCopyParty;
  final VoidCallback onPickDate;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final hasOwnDate = row.date != null;

    final billNo = TextField(
      controller: ui.billNo,
      focusNode: ui.billNoFocus,
      textInputAction: TextInputAction.next,
      textCapitalization: TextCapitalization.characters,
      onChanged: (v) {
        row.billNumber = v;
        if (row.duplicateAck) row.duplicateAck = false;
        onChanged();
      },
      onSubmitted: (_) => ui.descFocus.requestFocus(),
      decoration: const InputDecoration(labelText: 'Bill No.', isDense: true),
    );
    final desc = TextField(
      controller: ui.desc,
      focusNode: ui.descFocus,
      textInputAction: TextInputAction.next,
      textCapitalization: TextCapitalization.sentences,
      onChanged: (v) {
        row.description = v;
        onChanged();
      },
      onSubmitted: (_) => ui.amountFocus.requestFocus(),
      decoration: const InputDecoration(labelText: 'Description', isDense: true),
    );
    final amount = TextField(
      controller: ui.amount,
      focusNode: ui.amountFocus,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      textInputAction: single ? TextInputAction.done : TextInputAction.next,
      onChanged: (v) {
        row.amountText = v;
        onChanged();
      },
      onSubmitted: (_) => onNext(),
      decoration: const InputDecoration(labelText: '₹ Amount', isDense: true),
    );

    final ready = showReady && !row.isBlank && errors.isEmpty && (duplicate == null || row.duplicateAck);

    return Card(
      key: ui.key,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(single ? 'Bill' : 'Row ${index + 1}', style: t.labelLarge),
                const SizedBox(width: 8),
                if (hasOwnDate)
                  ActionChip(
                    avatar: const Icon(Icons.event, size: 16),
                    label: Text(formatBusinessDate(row.date!, withYear: false)),
                    onPressed: onPickDate,
                  ),
                if (ready) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check_circle, size: 18, color: Colors.green.shade700),
                  const SizedBox(width: 4),
                  Text('Ready', style: TextStyle(color: Colors.green.shade800)),
                ],
                const Spacer(),
                PopupMenuButton<String>(
                  tooltip: 'Row actions',
                  onSelected: (v) {
                    if (v == 'copy') onCopyParty?.call();
                    if (v == 'date') onPickDate();
                    if (v == 'remove') onRemove?.call();
                  },
                  itemBuilder: (_) => [
                    if (onCopyParty != null)
                      const PopupMenuItem(value: 'copy', child: Text("Copy previous row's party")),
                    const PopupMenuItem(value: 'date', child: Text('Different date for this bill')),
                    if (onRemove != null) const PopupMenuItem(value: 'remove', child: Text('Remove row')),
                  ],
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showParty) ...[
                    _PartyField(
                      controller: ui.party,
                      focusNode: ui.partyFocus,
                      parties: parties,
                      canAdd: canAddParty,
                      onSelected: (p) {
                        row.partyId = p.id;
                        row.partyName = p.displayName;
                        if (row.duplicateAck) row.duplicateAck = false;
                        onChanged();
                        WidgetsBinding.instance.addPostFrameCallback((_) => ui.billNoFocus.requestFocus());
                      },
                      onCleared: () {
                        row.partyId = null;
                        row.partyName = '';
                        onChanged();
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  LayoutBuilder(
                    builder: (context, c) {
                      if (c.maxWidth >= 560) {
                        return Row(
                          children: [
                            Expanded(flex: 2, child: billNo),
                            const SizedBox(width: 8),
                            Expanded(flex: 5, child: desc),
                            const SizedBox(width: 8),
                            Expanded(flex: 3, child: amount),
                          ],
                        );
                      }
                      return Column(
                        children: [
                          Row(
                            children: [
                              Expanded(flex: 2, child: billNo),
                              const SizedBox(width: 8),
                              Expanded(flex: 3, child: amount),
                            ],
                          ),
                          const SizedBox(height: 8),
                          desc,
                        ],
                      );
                    },
                  ),
                  for (final e in errors)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        children: [
                          Icon(Icons.cancel, size: 18, color: scheme.error),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(e, style: TextStyle(color: scheme.error, fontSize: 15)),
                          ),
                        ],
                      ),
                    ),
                  if (duplicate != null)
                    _DuplicateBox(row: row, hit: duplicate!, ui: ui, draft: draft, onChanged: onChanged),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DuplicateBox extends StatelessWidget {
  const _DuplicateBox({
    required this.row,
    required this.hit,
    required this.ui,
    required this.draft,
    required this.onChanged,
  });
  final DraftRow row;
  final DuplicateHit hit;
  final _RowUi ui;
  final EntryDraft draft;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final number = cleanBillNumber(row.billNumber);
    final party = draft.partyNameOf(row);
    final text = hit.inDraftRow != null
        ? 'Bill $number for $party is also in row ${hit.inDraftRow}.'
        : 'Bill $number already exists for $party (${formatBusinessDate(hit.billDate)}, ${formatPaise(hit.amountPaise)}).';
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: const Color(0xFFFFF4E0), borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.warning_amber_rounded, color: Color(0xFF8A5A00)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(text, style: const TextStyle(fontSize: 15, color: Color(0xFF5C3D00))),
              ),
            ],
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: row.duplicateAck,
            onChanged: (v) {
              row.duplicateAck = v ?? false;
              onChanged();
            },
            title: const Text('Save duplicate anyway'),
          ),
          if (row.duplicateAck)
            TextField(
              controller: ui.reason,
              onChanged: (v) {
                row.duplicateReason = v;
                onChanged();
              },
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Reason (required)', isDense: true),
            ),
        ],
      ),
    );
  }
}

// ---------- footer & saved ----------

class _Footer extends StatelessWidget {
  const _Footer({
    required this.count,
    required this.total,
    required this.single,
    required this.error,
    required this.progress,
    required this.onSave,
  });
  final int count;
  final int total;
  final bool single;
  final String? error;
  final String? progress;
  final Future<void> Function() onSave;

  @override
  Widget build(BuildContext context) {
    final label = single
        ? (count == 0 ? 'Save bill' : 'Save bill · ${formatPaise(total)}')
        : 'Save All ($count bill${count == 1 ? '' : 's'} · ${formatPaise(total)})';
    return Material(
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (error != null) ...[ErrorBox(error!), const SizedBox(height: 8)],
              if (progress != null) ...[Text(progress!, textAlign: TextAlign.center), const SizedBox(height: 6)],
              if (MediaQuery.sizeOf(context).width >= 900)
                const Padding(
                  padding: EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Keyboard: Enter moves to the next box · Ctrl+S saves',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: Color(0xFF4A5A62)),
                  ),
                ),
              SizedBox(
                height: 52,
                child: BusyButton(label: label, icon: Icons.save, onPressed: onSave),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SavedView extends ConsumerWidget {
  const _SavedView({required this.saved, required this.onNew});
  final _Saved saved;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final n = saved.rows.length;
    final offline = saved.offline;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Icon(
          offline ? Icons.cloud_upload_outlined : Icons.check_circle,
          size: 64,
          color: offline ? const Color(0xFF8A5A00) : Colors.green.shade700,
        ),
        const SizedBox(height: 8),
        Text(
          offline
              ? 'Saved on this phone. Will send when online.'
              : '$n bill${n == 1 ? '' : 's'} saved · ${formatPaise(saved.totalPaise)} ✓',
          textAlign: TextAlign.center,
          style: t.headlineSmall,
        ),
        if (offline) ...[
          const SizedBox(height: 8),
          Text(
            '$n bill${n == 1 ? '' : 's'} · ${formatPaise(saved.totalPaise)} are waiting. They are not saved on the '
            'server yet; the top bar shows "Waiting to sync" until they are.',
            textAlign: TextAlign.center,
            style: t.bodyLarge,
          ),
        ],
        const SizedBox(height: 20),
        SizedBox(
          height: 52,
          child: FilledButton.icon(onPressed: onNew, icon: const Icon(Icons.add), label: const Text('Start new entry')),
        ),
        const SizedBox(height: 20),
        Text(offline ? 'Waiting to send' : 'Review these bills', style: t.titleMedium),
        const SizedBox(height: 8),
        for (final r in saved.rows)
          Card(
            child: ListTile(
              title: Text(saved.draft.partyNameOf(r)),
              subtitle: Text(
                [
                  if (cleanBillNumber(r.billNumber).isNotEmpty) 'Bill ${cleanBillNumber(r.billNumber)}',
                  formatBusinessDate(saved.draft.dateOf(r)),
                  if (cleanText(r.description).isNotEmpty) cleanText(r.description),
                ].join(' · '),
              ),
              trailing: Text(formatPaise(parseRupeesToPaise(r.amountText)), style: t.titleMedium),
              onTap: offline ? null : () => context.push(Routes.bill(r.id)),
            ),
          ),
      ],
    );
  }
}
