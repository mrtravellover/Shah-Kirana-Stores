import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/firebase/app_action.dart';
import '../../core/import/xlsx_reader.dart';
import '../../core/routing/route_decision.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import 'party_import.dart';
import 'party_repository.dart';

/// Owner: pick an Excel file, check every row, then add the good ones.
/// Nothing is saved until "Add N parties" is tapped.
class PartyImportScreen extends ConsumerStatefulWidget {
  const PartyImportScreen({super.key});

  @override
  ConsumerState<PartyImportScreen> createState() => _PartyImportScreenState();
}

class _PartyImportScreenState extends ConsumerState<PartyImportScreen> {
  ImportPlan? _plan;
  String? _fileName;
  String? _error;
  int? _saved;
  bool _saving = false;

  Future<void> _pick(String b) async {
    setState(() {
      _error = null;
      _plan = null;
      _saved = null;
    });
    try {
      final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['xlsx']);
      if (file == null) return;
      final rows = readFirstSheet(await file.readAsBytes());
      final existing = await ref.read(partyRepositoryProvider).existingNameKeys(b);
      final plan = planPartyImport(rows, existing);
      setState(() {
        _fileName = file.name;
        _plan = plan;
        if (plan.missingColumns.isNotEmpty) {
          _error = 'Could not find a "Party name" column in the first sheet.';
        }
      });
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = e is AppActionError ? e.message : 'Could not read that file.');
    }
  }

  Future<void> _import(String b) async {
    final ready = _plan!.ready;
    setState(() {
      _saving = true;
      _error = null;
      _saved = 0;
    });
    try {
      await ref.read(partyRepositoryProvider).importParties(b, ready,
          onProgress: (n) => mounted ? setState(() => _saved = n) : null);
      if (!mounted) return;
      showSnack(context, '${ready.length} parties added.');
      context.go(Routes.parties);
    } catch (e) {
      if (mounted) setState(() => _error = e is AppActionError ? e.message : 'Import stopped. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = ref.watch(sessionProvider).membership?.businessId;
    final theme = Theme.of(context);
    final plan = _plan;

    return Scaffold(
      appBar: const WorkspaceAppBar(title: 'Import parties', showBack: true),
      body: b == null
          ? const SizedBox.shrink()
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Choose an Excel (.xlsx) file. The first sheet needs a heading row with a party name '
                  'column. Account number, IFSC, bank and GST columns are read if present. '
                  '"NAME - CITY" is split into name and city.',
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _saving ? null : () => _pick(b),
                  icon: const Icon(Icons.folder_open),
                  label: Text(_fileName == null ? 'Choose Excel file' : 'Choose a different file'),
                ),
                if (_fileName != null) ...[
                  const SizedBox(height: 8),
                  Text('File: $_fileName', style: theme.textTheme.bodyMedium),
                ],
                const SizedBox(height: 16),
                if (_error != null) ...[ErrorBox(_error!), const SizedBox(height: 16)],
                if (plan != null && plan.missingColumns.isEmpty) ...[
                  _Summary(plan: plan),
                  const SizedBox(height: 16),
                  if (plan.ready.isNotEmpty)
                    BusyButton(
                      label: _saving
                          ? 'Saving ${_saved ?? 0} of ${plan.ready.length}...'
                          : 'Add ${plan.ready.length} parties',
                      icon: Icons.check,
                      onPressed: _saving ? null : () => _import(b),
                    ),
                  const SizedBox(height: 16),
                  for (final r in plan.withProblems)
                    _RowCard(
                      row: r,
                      color: theme.colorScheme.errorContainer,
                      note: 'Will be skipped: ${r.problems.join('; ')}',
                    ),
                  for (final r in plan.withWarnings)
                    _RowCard(
                      row: r,
                      color: theme.colorScheme.tertiaryContainer,
                      note: 'Will be added. ${r.warnings.join(' ')}',
                    ),
                  for (final r in plan.duplicates)
                    _RowCard(row: r, note: 'Already in your list (or repeated in the file): skipped'),
                  for (final r in plan.ready)
                    if (r.warnings.isEmpty) _RowCard(row: r),
                ],
              ],
            ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.plan});
  final ImportPlan plan;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${plan.rows.length} rows found', style: t.titleMedium),
          const SizedBox(height: 6),
          Text('Ready to add: ${plan.ready.length}', style: t.bodyLarge),
          if (plan.withWarnings.isNotEmpty)
            Text('Added with a blank GST (check these): ${plan.withWarnings.length}', style: t.bodyLarge),
          if (plan.duplicates.isNotEmpty) Text('Already added (skipped): ${plan.duplicates.length}', style: t.bodyLarge),
          if (plan.withProblems.isNotEmpty)
            Text('Need fixing (skipped): ${plan.withProblems.length}', style: t.bodyLarge),
          if (plan.withProblems.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('You can fix those rows in Excel and import again, or add them by hand later.',
                style: t.bodyMedium),
          ],
        ]),
      ),
    );
  }
}

class _RowCard extends StatelessWidget {
  const _RowCard({required this.row, this.note, this.color});
  final ImportRow row;
  final String? note;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final bank = row.bank;
    final lines = [
      if (row.city.isNotEmpty) row.city,
      if (row.gstin.isNotEmpty) 'GST ${row.gstin}',
      if (!bank.isEmpty) [bank.bankName, bank.ifsc, _masked(bank.accountNumber)].where((s) => s.isNotEmpty).join(' · '),
      ?note,
    ];
    return Card(
      color: color,
      child: ListTile(
        leading: Text('${row.rowNumber}'),
        title: Text(row.name.isEmpty ? '(no name)' : row.name),
        subtitle: lines.isEmpty ? null : Text(lines.join('\n')),
      ),
    );
  }

  static String _masked(String acc) => acc.length <= 4 ? acc : 'A/c ••${acc.substring(acc.length - 4)}';
}
