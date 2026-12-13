import '../session/session.dart';

class Routes {
  static const loading = '/loading';
  static const signIn = '/sign-in';
  static const verifyEmail = '/verify-email';
  static const workspace = '/workspace';
  static const home = '/home';
  static const entry = '/entry';
  static const dues = '/dues';
  static const entryOne = '/entry/one';
  static String duesParty(String id) => '/dues/p/$id';
  static const parties = '/parties';
  static const partyNew = '/parties/new';
  static const partyImport = '/parties/import';
  static String party(String id) => '/parties/p/$id';
  static String partyEdit(String id) => '/parties/p/$id/edit';
  static String bill(String id) => '/bill/$id';
  static String billCorrect(String id) => '/bill/$id/correct';
  static String billReturn(String id) => '/bill/$id/return';
  static String billCredit(String id) => '/bill/$id/credit';
  static const more = '/more';
  static const members = '/more/members';

  /// Routes only the owner may open. The server enforces the same rules.
  static const ownerOnly = {members, partyImport};
}

/// Where the router should send the user, or null to stay. Pure and unit-tested.
///
/// [pickerRequested] is true only when the user chose "Switch business"; otherwise a
/// visit to the picker caused by a transient startup state is left as soon as the
/// session is ready.
String? decideRedirect(
  SessionKind kind, {
  required bool isOwner,
  required String location,
  bool pickerRequested = false,
}) {
  String? goIfNot(String target) => location == target ? null : target;

  switch (kind) {
    case SessionKind.loading:
      return goIfNot(Routes.loading);
    case SessionKind.signedOut:
      return goIfNot(Routes.signIn);
    case SessionKind.needsVerification:
      return goIfNot(Routes.verifyEmail);
    case SessionKind.noWorkspace:
      return goIfNot(Routes.workspace);
    case SessionKind.ready:
      if (location == Routes.loading || location == Routes.signIn || location == Routes.verifyEmail) {
        return Routes.home;
      }
      if (location == Routes.workspace && !pickerRequested) return Routes.home;
      if (!isOwner && location == Routes.partyImport) return Routes.parties;
      if (!isOwner && Routes.ownerOnly.contains(location)) return Routes.more;
      return null;
  }
}
