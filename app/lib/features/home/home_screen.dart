import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money/money.dart';
import '../../core/routing/route_decision.dart';
import '../../core/session/membership.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import '../bills/bill_model.dart';
import '../bills/bill_repository.dart';
import '../bills/dues_screen.dart';
import '../bills/party_ledger_screen.dart';
import '../parties/party_model.dart';
import '../parties/party_repository.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final m = session.membership;
    final theme = Theme.of(context);
    final t = theme.textTheme;
    final name = (m?.displayName ?? session.user?.displayName ?? '').split(' ').first;
    final isOwner = session.isOwner;
    final canEnter = m != null && m.role != MemberRole.viewer;

    final dues = ref.watch(duesProvider).value ?? const [];
    final totalDue = dues.fold<int>(0, (s, d) => s + d.duePaise);
    final today = (ref.watch(todaysBillsProvider).value ?? const <Bill>[]).where((b) => !b.isReversed).toList();
    final todayTotal = today.fold<int>(0, (s, b) => s + b.originalPaise);
    final recent = ref.watch(recentBillsProvider).value ?? const <Bill>[];
    final parties = {for (final p in ref.watch(partiesProvider).value ?? const <Party>[]) p.id: p};

    return Scaffold(
      appBar: const WorkspaceAppBar(title: 'Home'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(name.isEmpty ? 'Welcome' : 'Welcome, $name', style: t.headlineSmall),
          if (m != null) Text('You are signed in as: ${m.role.label}', style: t.bodyLarge),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: _StatCard(
                label: 'Total payable',
                value: formatPaise(totalDue),
                sub: '${dues.length} part${dues.length == 1 ? 'y' : 'ies'} with dues',
                onTap: () => context.go(Routes.dues),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _StatCard(
                label: 'Bills entered today',
                value: '${today.length}',
                sub: formatPaise(todayTotal),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          if (canEnter) ...[
            _QuickAction(
              icon: Icons.post_add,
              label: 'Bulk Entry',
              sublabel: "Enter today's bills",
              primary: true,
              onTap: () => context.go(Routes.entry),
            ),
            _QuickAction(
              icon: Icons.note_add_outlined,
              label: 'Add one bill',
              onTap: () => context.go(Routes.entryOne),
            ),
          ],
          _QuickAction(
            icon: Icons.receipt_long,
            label: 'Pending Bills',
            onTap: () => context.go(Routes.dues),
          ),
          if (isOwner)
            _QuickAction(
              icon: Icons.payments_outlined,
              label: 'Prepare Payment',
              sublabel: 'Coming in the payments update',
              onTap: () => context.go(Routes.dues),
            ),
          const SizedBox(height: 8),
          Text('Recently entered', style: t.titleMedium),
          const SizedBox(height: 8),
          if (recent.isEmpty)
            Text('No bills yet.', style: t.bodyLarge)
          else
            for (final b in recent) BillTile(bill: b, partyName: parties[b.partyId]?.name ?? 'Unknown party'),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value, this.sub, this.onTap});
  final String label;
  final String value;
  final String? sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.bodyMedium),
            const SizedBox(height: 4),
            FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: t.headlineSmall)),
            if (sub != null) Text(sub!, style: t.bodyMedium),
          ]),
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.sublabel,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final String? sublabel;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = primary ? scheme.onPrimary : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: primary ? scheme.primary : Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: primary ? 88 : 68),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: primary
                ? null
                : BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
            child: Row(children: [
              Icon(icon, size: primary ? 36 : 28, color: primary ? fg : scheme.primary),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label,
                      style: TextStyle(fontSize: primary ? 22 : 19, fontWeight: FontWeight.w700, color: fg)),
                  if (sublabel != null)
                    Text(sublabel!, style: TextStyle(fontSize: 16, color: fg.withValues(alpha: 0.85))),
                ]),
              ),
              Icon(Icons.chevron_right, color: fg),
            ]),
          ),
        ),
      ),
    );
  }
}
