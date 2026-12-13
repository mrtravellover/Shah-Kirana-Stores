import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/sign_in_screen.dart';
import '../../features/auth/verify_email_screen.dart';
import '../../features/bills/adjustment_model.dart';
import '../../features/bills/adjustment_screen.dart';
import '../../features/bills/bill_detail_screen.dart';
import '../../features/bills/dues_screen.dart';
import '../../features/bills/entry_screen.dart';
import '../../features/bills/party_ledger_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/more/members_screen.dart';
import '../../features/more/more_screen.dart';
import '../../features/parties/parties_screen.dart';
import '../../features/parties/party_form_screen.dart';
import '../../features/parties/party_import_screen.dart';
import '../../features/shell/app_shell.dart';
import '../../features/workspace/workspace_screen.dart';
import '../session/session.dart';
import 'route_decision.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(sessionProvider, (_, _) => refresh.value++);
  ref.listen(pickerRequestedProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: Routes.loading,
    refreshListenable: refresh,
    redirect: (context, state) {
      final s = ref.read(sessionProvider);
      return decideRedirect(
        s.kind,
        isOwner: s.isOwner,
        location: state.matchedLocation,
        pickerRequested: ref.read(pickerRequestedProvider),
      );
    },
    routes: [
      GoRoute(
        path: Routes.loading,
        builder: (_, _) => const Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
      GoRoute(path: Routes.signIn, builder: (_, _) => const SignInScreen()),
      GoRoute(path: Routes.verifyEmail, builder: (_, _) => const VerifyEmailScreen()),
      GoRoute(path: Routes.workspace, builder: (_, _) => const WorkspaceScreen()),
      // Bill pages open on top of any tab (pushed), so Back returns to where you were.
      GoRoute(
        path: '/bill/:id',
        builder: (_, s) => WidePage(
          maxWidth: 820,
          child: BillDetailScreen(key: ValueKey(s.pathParameters['id']), billId: s.pathParameters['id']!),
        ),
        routes: [
          GoRoute(
            path: 'correct',
            builder: (_, s) => WidePage(maxWidth: 820, child: CorrectBillScreen(billId: s.pathParameters['id']!)),
          ),
          GoRoute(
            path: 'return',
            builder: (_, s) => WidePage(
              maxWidth: 820,
              child: AdjustmentScreen(billId: s.pathParameters['id']!, kind: AdjKind.goodsReturn),
            ),
          ),
          GoRoute(
            path: 'credit',
            builder: (_, s) => WidePage(
              maxWidth: 820,
              child: AdjustmentScreen(billId: s.pathParameters['id']!, kind: AdjKind.credit),
            ),
          ),
        ],
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.home, builder: (_, _) => const HomeScreen())],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.entry,
                builder: (_, _) => const EntryScreen(),
                routes: [
                  GoRoute(
                    path: 'one',
                    builder: (_, s) => EntryScreen(
                      key: ValueKey('one-${s.uri.queryParameters['party']}'),
                      single: true,
                      presetPartyId: s.uri.queryParameters['party'],
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.dues,
                builder: (_, _) => const DuesScreen(),
                routes: [
                  GoRoute(
                    path: 'p/:id',
                    builder: (_, s) => PartyLedgerScreen(
                      key: ValueKey('dues-${s.pathParameters['id']}'),
                      partyId: s.pathParameters['id']!,
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.parties,
                builder: (_, _) => const PartiesScreen(),
                routes: [
                  GoRoute(path: 'new', builder: (_, _) => const PartyFormScreen()),
                  GoRoute(path: 'import', builder: (_, _) => const PartyImportScreen()),
                  GoRoute(
                    path: 'p/:id',
                    builder: (_, s) => PartyLedgerScreen(
                      key: ValueKey('party-${s.pathParameters['id']}'),
                      partyId: s.pathParameters['id']!,
                    ),
                    routes: [
                      GoRoute(
                        path: 'edit',
                        builder: (_, s) =>
                            PartyFormScreen(key: ValueKey(s.pathParameters['id']), partyId: s.pathParameters['id']),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.more,
                builder: (_, _) => const MoreScreen(),
                routes: [GoRoute(path: 'members', builder: (_, _) => const MembersScreen())],
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
