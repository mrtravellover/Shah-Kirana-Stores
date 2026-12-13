import 'package:flutter_test/flutter_test.dart';
import 'package:vendor_ledger/core/routing/route_decision.dart';
import 'package:vendor_ledger/core/session/membership.dart';
import 'package:vendor_ledger/core/session/session.dart';

Membership member(String id, {bool active = true, MemberRole role = MemberRole.entryOperator}) => Membership(
      uid: 'u1',
      businessId: id,
      businessName: 'Biz $id',
      role: role,
      active: active,
      permissions: const {'canRecordReturns': true, 'canConfirmPayments': false},
    );

SessionStatus resolve({
  bool authLoading = false,
  bool signedIn = true,
  bool verified = true,
  bool membersLoading = false,
  List<Membership> memberships = const [],
  String? selected,
}) =>
    resolveSession(
      authLoading: authLoading,
      signedIn: signedIn,
      emailVerified: verified,
      membershipsLoading: membersLoading,
      memberships: memberships,
      selectedBusinessId: selected,
    );

void main() {
  group('resolveSession', () {
    test('loading while auth is unknown', () {
      expect(resolve(authLoading: true).kind, SessionKind.loading);
    });
    test('signed out', () {
      expect(resolve(signedIn: false).kind, SessionKind.signedOut);
    });
    test('unverified email must verify first', () {
      expect(resolve(verified: false, memberships: [member('a')]).kind, SessionKind.needsVerification);
    });
    test('no businesses → workspace picker', () {
      expect(resolve().kind, SessionKind.noWorkspace);
    });
    test('exactly one active business opens automatically', () {
      final s = resolve(memberships: [member('a')]);
      expect(s.kind, SessionKind.ready);
      expect(s.membership!.businessId, 'a');
    });
    test('several businesses and none chosen → picker', () {
      expect(resolve(memberships: [member('a'), member('b')]).kind, SessionKind.noWorkspace);
    });
    test('chosen business opens', () {
      final s = resolve(memberships: [member('a'), member('b')], selected: 'b');
      expect(s.membership!.businessId, 'b');
    });
    test('access removed while signed in → back to picker, never auto-opens another', () {
      final s = resolve(memberships: [member('a', active: false), member('b')], selected: 'a');
      expect(s.kind, SessionKind.noWorkspace);
    });
    test('inactive-only membership is not opened', () {
      expect(resolve(memberships: [member('a', active: false)]).kind, SessionKind.noWorkspace);
    });
  });

  group('Membership.can', () {
    test('owner can do everything', () {
      expect(member('a', role: MemberRole.owner).can(MemberPermission.confirmPayments), isTrue);
    });
    test('entry operator follows flags', () {
      final m = member('a');
      expect(m.can(MemberPermission.recordReturns), isTrue);
      expect(m.can(MemberPermission.confirmPayments), isFalse);
    });
    test('viewer can do nothing even if a flag is set', () {
      expect(member('a', role: MemberRole.viewer).can(MemberPermission.recordReturns), isFalse);
    });
  });

  group('decideRedirect', () {
    test('signed out goes to sign-in from anywhere', () {
      expect(decideRedirect(SessionKind.signedOut, isOwner: false, location: Routes.home), Routes.signIn);
      expect(decideRedirect(SessionKind.signedOut, isOwner: false, location: Routes.signIn), isNull);
    });
    test('unverified goes to verify-email', () {
      expect(decideRedirect(SessionKind.needsVerification, isOwner: false, location: Routes.home),
          Routes.verifyEmail);
    });
    test('no workspace goes to picker', () {
      expect(decideRedirect(SessionKind.noWorkspace, isOwner: false, location: Routes.dues), Routes.workspace);
    });
    test('ready leaves auth screens for home', () {
      for (final l in [Routes.loading, Routes.signIn, Routes.verifyEmail]) {
        expect(decideRedirect(SessionKind.ready, isOwner: false, location: l), Routes.home);
      }
    });
    test('ready can open the picker when the user asks to switch business', () {
      expect(
          decideRedirect(SessionKind.ready, isOwner: false, location: Routes.workspace, pickerRequested: true),
          isNull);
    });
    test('picker reached during a startup glitch is left once ready', () {
      expect(decideRedirect(SessionKind.ready, isOwner: false, location: Routes.workspace), Routes.home);
    });
    test('members screen is owner-only', () {
      expect(decideRedirect(SessionKind.ready, isOwner: false, location: Routes.members), Routes.more);
      expect(decideRedirect(SessionKind.ready, isOwner: true, location: Routes.members), isNull);
    });
  });
}
