import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Bottom navigation: Home · Entry · Dues · Parties · More (PRD §4).
import '../../core/session/session.dart';

/// Wider than this: laptop layout (side menu instead of bottom tabs).
const double wideBreakpoint = 900;

/// Pages never get wider than this, so lines stay readable on big screens.
const double maxPageWidth = 1080;

class _Dest {
  const _Dest(this.icon, this.label);
  final IconData icon;
  final String label;
}

const _dests = [
  _Dest(Icons.home_outlined, 'Home'),
  _Dest(Icons.description_outlined, 'Bills'),
  _Dest(Icons.payments_outlined, 'Dues'),
  _Dest(Icons.groups_outlined, 'Parties'),
  _Dest(Icons.menu, 'More'),
];

/// Phone: bottom tabs Home · Bills (entry) · Dues · Parties · More (PRD §4).
/// Laptop: the same five as a side menu, page centred at a readable width.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  void _go(int i) => shell.goBranch(i, initialLocation: i == shell.currentIndex);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= wideBreakpoint;
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            _SideMenu(selected: shell.currentIndex, onSelect: _go),
            VerticalDivider(width: 1, thickness: 1, color: Theme.of(context).colorScheme.outlineVariant),
            Expanded(child: WidePage(child: shell)),
          ],
        ),
      );
    }
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.edit_note_outlined), selectedIcon: Icon(Icons.edit_note), label: 'Entry'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Dues'),
          NavigationDestination(icon: Icon(Icons.storefront_outlined), selectedIcon: Icon(Icons.storefront), label: 'Parties'),
          NavigationDestination(icon: Icon(Icons.menu), label: 'More'),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
        ),
        child: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: _go,
          destinations: [for (final d in _dests) NavigationDestination(icon: Icon(d.icon), label: d.label)],
        ),
      ),
    );
  }
}

/// Centres [child] at [maxPageWidth] on wide screens; does nothing on phones.
class WidePage extends StatelessWidget {
  const WidePage({super.key, required this.child, this.maxWidth = maxPageWidth});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    ),
  );
}

class _SideMenu extends ConsumerWidget {
  const _SideMenu({required this.selected, required this.onSelect});
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final m = ref.watch(sessionProvider).membership;
    return Container(
      width: 240,
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(14, 22, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 22),
            child: Row(
              children: [
                Icon(Icons.menu_book_rounded, color: scheme.primary, size: 28),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Vendor Ledger',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Color(0xFF16323D)),
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < _dests.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: i == selected ? const Color(0xFFDDEBF0) : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => onSelect(i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    child: Row(
                      children: [
                        Icon(_dests[i].icon, size: 26, color: i == selected ? scheme.primary : const Color(0xFF4A5A62)),
                        const SizedBox(width: 16),
                        Text(
                          _dests[i].label,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: i == selected ? FontWeight.w700 : FontWeight.w500,
                            color: i == selected ? scheme.primary : const Color(0xFF2E3E45),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          const Spacer(),
          if (m != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                '${m.displayName ?? m.email ?? ''}\n${m.role.label}',
                style: const TextStyle(fontSize: 14, color: Color(0xFF4A5A62)),
              ),
            ),
        ],
      ),
    );
