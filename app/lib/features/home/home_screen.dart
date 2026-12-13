import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/route_decision.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final m = session.membership;
    final theme = Theme.of(context);
    final name = (m?.displayName ?? session.user?.displayName ?? '').split(' ').first;
    final isOwner = session.isOwner;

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
            ),
          ),
        ],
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
