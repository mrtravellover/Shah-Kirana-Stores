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

const _ink = Color(0xFF16323D); // headings
const _muted = Color(0xFF4A5A62); // secondary text
const _cardBorder = Color(0xFFD5DEE3);

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final m = session.membership;
    final theme = Theme.of(context);
    final name = (m?.displayName ?? session.user?.displayName ?? '').split(' ').first;
    final isOwner = session.isOwner;
    final canEnter = m != null && m.role != MemberRole.viewer;

    return Scaffold(
      appBar: const WorkspaceAppBar(title: 'Home'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(name.isEmpty ? 'Welcome' : 'Welcome, $name', style: theme.textTheme.headlineSmall),
          if (m != null) Text('You are signed in as: ${m.role.label}', style: theme.textTheme.bodyLarge),
          const SizedBox(height: 20),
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
            onTap: () => context.go(Routes.entry),
          ),
          _QuickAction(
            icon: Icons.receipt_long,
            label: 'Pending Bills',
            onTap: () => context.go(Routes.dues),
          ),
          if (isOwner)
            _QuickAction(
              icon: Icons.payments_outlined,
              label: 'Prepare Payment',
              onTap: () => context.go(Routes.dues),
    final dues = ref.watch(duesProvider).value ?? const [];
    final totalDue = dues.fold<int>(0, (s, d) => s + d.duePaise);
    final today = (ref.watch(todaysBillsProvider).value ?? const <Bill>[]).where((b) => !b.isReversed).toList();
    final todayTotal = today.fold<int>(0, (s, b) => s + b.originalPaise);
    final recent = ref.watch(recentBillsProvider).value ?? const <Bill>[];
    final parties = {for (final p in ref.watch(partiesProvider).value ?? const <Party>[]) p.id: p};

    final greeting = <Widget>[
      Text(
        name.isEmpty ? 'Welcome' : 'Welcome, $name',
        style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w700, color: _ink, height: 1.15),
      ),
      const SizedBox(height: 4),
      Text(
        m?.role == MemberRole.viewer ? 'You can view everything (view only).' : 'What would you like to do?',
        style: const TextStyle(fontSize: 16, color: _muted),
      ),
      const SizedBox(height: 18),
    ];
    final main = <Widget>[
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _StatCard(
                label: 'Total due',
                value: formatPaise(totalDue),
                sub: '${dues.length} part${dues.length == 1 ? 'y' : 'ies'} with dues',
                onTap: () => context.go(Routes.dues),
              ),
            ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                Icon(Icons.info_outline, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Totals (amount payable, bills today, payments) will show here once bill entry is added in the next update.',
                    style: TextStyle(fontSize: 16),
                  ),
                ),
              ]),
            const SizedBox(width: 12),
            Expanded(
              child: _StatCard(label: 'Bills today', value: '${today.length}', sub: '${formatPaise(todayTotal)} entered'),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      if (canEnter) _PrimaryAction(onTap: () => context.go(Routes.entry)),
      const SizedBox(height: 22),
      const _SectionTitle('Quick actions'),
      const SizedBox(height: 10),
      if (canEnter) ...[
        _ActionCard(
          icon: Icons.post_add_outlined,
          title: 'Add one bill',
          subtitle: "Enter a single party's bill",
          onTap: () => context.go(Routes.entryOne),
        ),
        const SizedBox(height: 12),
      ],
      _ActionCard(
        icon: Icons.event_note_outlined,
        title: 'Pending bills',
        subtitle: 'See what we still owe each party',
        onTap: () => context.go(Routes.dues),
      ),
    ];
    final recentSection = <Widget>[
      const _SectionTitle('Recent bills'),
      const SizedBox(height: 10),
      if (recent.isEmpty)
        const _EmptyRecent()
      else
        for (final b in recent)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: BillTile(bill: b, partyName: parties[b.partyId]?.name ?? 'Unknown party'),
          ),
        ],
    ];

    return Scaffold(
      appBar: const WorkspaceAppBar(title: ''),
      body: LayoutBuilder(
        builder: (context, c) {
          if (c.maxWidth < 860) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
              children: [...greeting, ...main, const SizedBox(height: 24), ...recentSection],
            );
          }
          // Laptop: actions on the left, recent bills on the right.
          return ListView(
            padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
            children: [
              ...greeting,
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 11, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: main)),
                  const SizedBox(width: 28),
                  Expanded(
                    flex: 9,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: recentSection),
                  ),
                ],
              ),
            ],
          );
        },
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
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  final IconData icon;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: _ink));
}

ShapeBorder get _cardShape => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: _cardBorder, width: 1.5),
    );

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value, required this.sub, this.onTap});
  final String label;
  final String? sublabel;
  final bool primary;
  final String value;
  final String sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: _cardShape,
      child: InkWell(
        customBorder: _cardShape,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Color(0xFF2E3E45))),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: _ink)),
              ),
              const SizedBox(height: 6),
              Text(sub, style: const TextStyle(fontSize: 14, color: _muted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrimaryAction extends StatelessWidget {
  const _PrimaryAction({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const fg = Colors.white;
    return Material(
      color: const Color(0xFF1A6E89),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 96),
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
          child: Row(
            children: [
              const Icon(Icons.receipt_long_outlined, size: 34, color: fg),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("Enter today's bills", style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: fg)),
                    const SizedBox(height: 4),
                    Text('Add several bills at once', style: TextStyle(fontSize: 15, color: fg.withValues(alpha: 0.9))),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 30, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({required this.icon, required this.title, required this.subtitle, required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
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
    return Material(
      color: Colors.white,
      shape: _cardShape,
      child: InkWell(
        customBorder: _cardShape,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 80),
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
          child: Row(
            children: [
              Icon(icon, size: 32, color: scheme.primary),
              const SizedBox(width: 18),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label,
                      style: TextStyle(fontSize: primary ? 22 : 19, fontWeight: FontWeight.w700, color: fg)),
                  if (sublabel != null)
                    Text(sublabel!, style: TextStyle(fontSize: 16, color: fg.withValues(alpha: 0.85))),
                ]),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _ink)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: const TextStyle(fontSize: 15, color: _muted)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: fg),
            ]),
              const Icon(Icons.chevron_right, size: 28, color: Color(0xFF2E3E45)),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyRecent extends StatelessWidget {
  const _EmptyRecent();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 24, 16, 24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _cardBorder, width: 1.5),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(color: Color(0xFFE6F0F3), shape: BoxShape.circle),
            child: Icon(Icons.description_outlined, size: 26, color: scheme.primary),
          ),
          const SizedBox(width: 16),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('No bills yet', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _ink)),
                SizedBox(height: 4),
                Text('New bills will appear here.', style: TextStyle(fontSize: 15, color: _muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
