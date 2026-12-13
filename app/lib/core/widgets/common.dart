import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/bills/drafts.dart';
import '../session/session.dart';

/// true = some network available. Used only for the status chip; the real test
/// of "saved" is always the server's reply.
final onlineProvider = StreamProvider<bool>((ref) async* {
  final c = Connectivity();
  bool isOnline(List<ConnectivityResult> r) => r.any((x) => x != ConnectivityResult.none);
  yield isOnline(await c.checkConnectivity());
  yield* c.onConnectivityChanged.map(isOnline);
});

/// "Online" / "Offline" / "Waiting to sync (n)" chip. Text plus icon, never colour alone (PRD §12).
class SyncChip extends ConsumerWidget {
  const SyncChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(onlineProvider).value ?? true;
    final outbox = ref.watch(outboxProvider);
    final scheme = Theme.of(context).colorScheme;
    if (outbox.waiting.isNotEmpty) {
      final n = outbox.billCount;
      return Semantics(
        label: 'Waiting to sync $n bills',
        child: ActionChip(
          avatar: Icon(outbox.sending ? Icons.sync : Icons.cloud_upload_outlined, size: 18),
          label: Text('Waiting to sync ($n)'),
          onPressed: online ? () => ref.read(outboxProvider.notifier).flush() : null,
        ),
      );
    }
    return Semantics(
      label: online ? 'Online' : 'Offline',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: online ? const Color(0xFFE3F2E6) : scheme.errorContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (online)
            Container(
              width: 9,
              height: 9,
              decoration: const BoxDecoration(color: Color(0xFF1E7A3C), shape: BoxShape.circle),
            )
          else
            Icon(Icons.cloud_off, size: 18, color: scheme.onErrorContainer),
          const SizedBox(width: 8),
          Text(online ? 'Online' : 'Offline',
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: online ? const Color(0xFF1E6B34) : scheme.onErrorContainer)),
        ]),
      ),
    );
  }
}

/// App bar that always names the current business (PRD §10: avoid entries in the wrong business).
class WorkspaceAppBar extends ConsumerWidget implements PreferredSizeWidget {
  const WorkspaceAppBar({super.key, required this.title, this.showBack = false});

  final String title;
  final bool showBack;

  bool get _hasTitle => title.isNotEmpty;

  @override
  Size get preferredSize => Size.fromHeight(_hasTitle ? 85 : 69);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(sessionProvider).membership;
    final businessName = ref.watch(currentBusinessNameProvider).value ?? m?.businessName ?? '';
    final theme = Theme.of(context);
    final name = Row(children: [
      Icon(Icons.storefront_outlined, size: _hasTitle ? 20 : 24, color: theme.colorScheme.primary),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          businessName,
          overflow: TextOverflow.ellipsis,
          style: _hasTitle
              ? theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w700)
              : const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: Color(0xFF16323D)),
        ),
      ),
    ]);
    return AppBar(
      toolbarHeight: _hasTitle ? 84 : 68,
      backgroundColor: theme.scaffoldBackgroundColor,
      surfaceTintColor: Colors.transparent,
      automaticallyImplyLeading: showBack,
      titleSpacing: showBack ? 0 : 20,
      title: _hasTitle
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [name, const SizedBox(height: 2), Text(title, style: theme.textTheme.titleLarge)],
            )
          : name,
      actions: const [SyncChip(), SizedBox(width: 16)],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Divider(height: 1, thickness: 1.5, color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
        ),
      ),
    );
  }
}

/// Inline error message box.
class ErrorBox extends StatelessWidget {
  const ErrorBox(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: s.errorContainer, borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.error_outline, color: s.onErrorContainer),
        const SizedBox(width: 10),
        Expanded(child: Text(message, style: TextStyle(fontSize: 16, color: s.onErrorContainer))),
      ]),
    );
  }
}

/// Filled button that shows a spinner while [onPressed] runs and blocks double taps.
class BusyButton extends StatefulWidget {
  const BusyButton({super.key, required this.label, required this.onPressed, this.icon});

  final String label;
  final IconData? icon;
  final Future<void> Function()? onPressed;

  @override
  State<BusyButton> createState() => _BusyButtonState();
}

class _BusyButtonState extends State<BusyButton> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy || widget.onPressed == null) return;
    setState(() => _busy = true);
    try {
      await widget.onPressed!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final child = _busy
        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
        : Text(widget.label);
    final onPressed = widget.onPressed == null || _busy ? null : _run;
    return widget.icon == null || _busy
        ? FilledButton(onPressed: onPressed, child: child)
        : FilledButton.icon(onPressed: onPressed, icon: Icon(widget.icon), label: child);
  }
}

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message, style: const TextStyle(fontSize: 16))));
}
