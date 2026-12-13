import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/sign_in_screen.dart';
import '../../features/auth/verify_email_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/more/members_screen.dart';
import '../../features/more/more_screen.dart';
import '../../features/parties/parties_screen.dart';
import '../../features/parties/party_form_screen.dart';
import '../../features/parties/party_import_screen.dart';
import '../../features/shell/app_shell.dart';
import '../../features/shell/coming_soon_screen.dart';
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
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: Routes.home, builder: (_, _) => const HomeScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: Routes.entry,
              builder: (_, _) => const ComingSoonScreen(
                title: 'Bill Entry',
                icon: Icons.edit_note,
                message: 'Bulk bill entry arrives in the next update (Milestone 2).',
              ),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: Routes.dues,
              builder: (_, _) => const ComingSoonScreen(
                title: 'Pending Bills',
                icon: Icons.receipt_long,
                message: 'Pending bills and payments arrive in Milestones 2 and 4.',
              ),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: Routes.parties,
              builder: (_, _) => const PartiesScreen(),
              routes: [
                GoRoute(path: 'new', builder: (_, _) => const PartyFormScreen()),
                GoRoute(path: 'import', builder: (_, _) => const PartyImportScreen()),
                GoRoute(
                  path: 'p/:id',
                  builder: (_, s) => PartyFormScreen(
                    key: ValueKey(s.pathParameters['id']),
                    partyId: s.pathParameters['id'],
                  ),
                ),
              ],
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: Routes.more,
              builder: (_, _) => const MoreScreen(),
              routes: [
                GoRoute(path: 'members', builder: (_, _) => const MembersScreen()),
              ],
            ),
          ]),
        ],
      ),
    ],
  );
});
