import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'membership.dart';

/// Overridden in main() with the loaded instance.
final sharedPrefsProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPrefsProvider must be overridden'),
);

final authUserProvider = StreamProvider<User?>((ref) => FirebaseAuth.instance.userChanges());

/// All of the signed-in user's memberships (active and inactive), live.
final membershipsProvider = StreamProvider<List<Membership>>((ref) {
  final uid = ref.watch(authUserProvider.select((u) => u.value?.uid));
  if (uid == null) return Stream.value(const []);
  return FirebaseFirestore.instance
      .collectionGroup('members')
      .where('uid', isEqualTo: uid)
      .snapshots(includeMetadataChanges: true)
      // An empty answer from the offline cache only means "not known yet": treating it
      // as "no businesses" would bounce a returning user to the picker on app start.
      // A non-empty cached answer is used, so the app still opens offline.
      .where((s) => !(s.metadata.isFromCache && s.docs.isEmpty))
      .map((s) => [
            for (final doc in s.docs)
              Membership.fromMap(doc.reference.parent.parent!.id, doc.data()),
          ]..sort((a, b) => a.businessName.toLowerCase().compareTo(b.businessName.toLowerCase())));
});

/// The business the user last chose on this device.
class SelectedBusiness extends Notifier<String?> {
  static const _key = 'selectedBusinessId';

  @override
  String? build() => ref.watch(sharedPrefsProvider).getString(_key);

  Future<void> select(String? businessId) async {
    final prefs = ref.read(sharedPrefsProvider);
    if (businessId == null) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, businessId);
    }
    state = businessId;
  }
}

final selectedBusinessProvider = NotifierProvider<SelectedBusiness, String?>(SelectedBusiness.new);

/// True while the user has deliberately opened the business picker ("Switch business").
class PickerRequested extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final pickerRequestedProvider = NotifierProvider<PickerRequested, bool>(PickerRequested.new);

/// Live name of the open business (authoritative; the copy on member docs is only
/// used by the business picker, where the business doc may not be readable).
final currentBusinessNameProvider = StreamProvider<String?>((ref) {
  final id = ref.watch(sessionProvider.select((s) => s.membership?.businessId));
  if (id == null) return Stream.value(null);
  return FirebaseFirestore.instance
      .doc('businesses/$id')
      .snapshots()
      .map((d) => d.data()?['name'] as String?);
});

enum SessionKind { loading, signedOut, needsVerification, noWorkspace, ready }

class SessionStatus {
  const SessionStatus(this.kind, {this.user, this.membership, this.memberships = const [], this.error});

  final SessionKind kind;
  final User? user;

  /// The active workspace membership when [kind] is ready.
  final Membership? membership;
  final List<Membership> memberships;
  final String? error;

  bool get isOwner => membership?.isOwner ?? false;
}

/// Pure decision used by [sessionProvider]; unit-tested.
SessionStatus resolveSession({
  required bool authLoading,
  required bool signedIn,
  User? user,
  required bool emailVerified,
  required bool membershipsLoading,
  required List<Membership> memberships,
  required String? selectedBusinessId,
  String? membershipsError,
}) {
  if (authLoading) return const SessionStatus(SessionKind.loading);
  if (!signedIn) return const SessionStatus(SessionKind.signedOut);
  if (!emailVerified) return SessionStatus(SessionKind.needsVerification, user: user);
  if (membershipsLoading) return SessionStatus(SessionKind.loading, user: user);
  final active = memberships.where((m) => m.active).toList();
  Membership? chosen;
  for (final m in active) {
    if (m.businessId == selectedBusinessId) chosen = m;
  }
  if (chosen == null && selectedBusinessId == null && active.length == 1) chosen = active.single;
  if (chosen == null) {
    return SessionStatus(SessionKind.noWorkspace,
        user: user, memberships: memberships, error: membershipsError);
  }
  return SessionStatus(SessionKind.ready, user: user, membership: chosen, memberships: memberships);
}

final sessionProvider = Provider<SessionStatus>((ref) {
  final auth = ref.watch(authUserProvider);
  final user = auth.value;
  final members = ref.watch(membershipsProvider);
  return resolveSession(
    authLoading: auth.isLoading && !auth.hasValue,
    signedIn: user != null,
    user: user,
    emailVerified: user?.emailVerified ?? false,
    membershipsLoading: members.isLoading && !members.hasValue,
    memberships: members.value ?? const [],
    selectedBusinessId: ref.watch(selectedBusinessProvider),
    membershipsError: members.hasError ? 'Could not load your businesses.' : null,
  );
});
