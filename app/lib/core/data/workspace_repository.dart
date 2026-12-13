import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../firebase/app_action.dart';
import '../session/membership.dart';

/// An invitation addressed to the signed-in user.
class PendingInvite {
  const PendingInvite({
    required this.businessId,
    required this.businessName,
    required this.role,
    required this.permissions,
    required this.createdBy,
    required this.createdAt,
  });
  final String businessId;
  final String businessName;
  final MemberRole role;
  final Map<String, dynamic> permissions;
  final String createdBy;
  final Object? createdAt;
}

/// Business and membership writes. On the free Spark plan there are no server functions:
/// every method sends ONE atomic batch, and firestore.rules check it (role, exact shape,
/// matching audit entry). rules-tests/rules.test.ts builds these same batches.
class WorkspaceRepository {
  WorkspaceRepository(this._db, this._auth);
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  static const _uuid = Uuid();

  User get _me {
    final u = _auth.currentUser;
    if (u == null) throw const AppActionError('Please sign in again.');
    return u;
  }

  String get _myEmail => (_me.email ?? '').toLowerCase();

  String get _myName {
    final n = (_me.displayName ?? '').trim();
    final s = n.isNotEmpty ? n : _myEmail.split('@').first;
    return s.length > 80 ? s.substring(0, 80).trim() : s;
  }

  DocumentReference<Map<String, dynamic>> _biz(String b) => _db.doc('businesses/$b');
  DocumentReference<Map<String, dynamic>> _member(String b, String uid) => _db.doc('businesses/$b/members/$uid');
  DocumentReference<Map<String, dynamic>> _invite(String b, String email) => _db.doc('businesses/$b/invites/$email');

  /// Adds an append-only audit entry to [batch]; returns its id for `lastAuditId`.
  String _audit(WriteBatch batch, String b, String action, String entityType, String entityId,
      {Object? before, Object? after, String? reason}) {
    final id = _uuid.v4();
    batch.set(_db.doc('businesses/$b/auditLogs/$id'), {
      'actorUid': _me.uid,
      'action': action,
      'entityType': entityType,
      'entityId': entityId,
      'before': before,
      'after': after,
      'reason': reason,
      'createdAt': FieldValue.serverTimestamp(),
    });
    return id;
  }

  /// Creates a business with the caller as owner. [businessId] is generated once by the
  /// caller, so a retry after a lost reply is recognised as already done.
  Future<void> createBusiness(String businessId, String name) async {
    final me = _me;
    final batch = _db.batch();
    final a1 = _audit(batch, businessId, 'business.create', 'business', businessId, after: {'name': name});
    final a2 = _audit(batch, businessId, 'member.join', 'member', me.uid, after: {'role': 'owner'});
    batch.set(_biz(businessId), {
      'name': name,
      'currency': 'INR',
      'timezone': 'Asia/Kolkata',
      'financialYearStartMonth': 4,
      'status': 'active',
      'createdAt': FieldValue.serverTimestamp(),
      'createdBy': me.uid,
      'lastAuditId': a1,
    });
    batch.set(_member(businessId, me.uid), {
      'uid': me.uid,
      'businessId': businessId,
      'businessName': name,
      'role': MemberRole.owner.wire,
      'active': true,
      'permissions': MemberPermission.defaultsFor(MemberRole.owner),
      'email': _myEmail,
      'displayName': _myName,
      'invitedAt': null,
      'invitedBy': null,
      'joinedAt': FieldValue.serverTimestamp(),
      'lastAuditId': a2,
    });
    try {
      await runAction(batch.commit, denied: 'Could not create the business. Please confirm your email first.');
    } on AppActionError {
      if (await _alreadyMember(businessId)) return; // the first attempt did succeed
      rethrow;
    }
  }

  Future<bool> _alreadyMember(String businessId) async {
    try {
      final m = await _member(businessId, _me.uid).get(const GetOptions(source: Source.server));
      return m.exists && m.data()?['active'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Invitations waiting for the signed-in user's (verified) email.
  Future<List<PendingInvite>> myInvites() async {
    final email = _myEmail;
    if (email.isEmpty || !_me.emailVerified) return const [];
    final snap = await runAction(() => _db
        .collectionGroup('invites')
        .where('email', isEqualTo: email)
        .where('status', isEqualTo: 'pending')
        .get());
    return [
      for (final d in snap.docs)
        PendingInvite(
          businessId: d.reference.parent.parent!.id,
          businessName: d.data()['businessName'] as String? ?? 'Business',
          role: MemberRole.fromWire(d.data()['role']),
          permissions: Map<String, dynamic>.from(d.data()['permissions'] as Map? ?? const {}),
          createdBy: d.data()['createdBy'] as String? ?? '',
          createdAt: d.data()['createdAt'],
        ),
    ];
  }

  /// Joins a business. Role and permissions are copied exactly from the invite; the rules
  /// refuse anything else.
  Future<void> acceptInvite(PendingInvite invite) async {
    final me = _me;
    final b = invite.businessId;
    final batch = _db.batch();
    final a1 = _audit(batch, b, 'member.join', 'member', me.uid, after: {'role': invite.role.wire});
    final a2 = _audit(batch, b, 'member.invite.accept', 'invite', _myEmail);
    batch.set(_member(b, me.uid), {
      'uid': me.uid,
      'businessId': b,
      'businessName': invite.businessName,
      'role': invite.role.wire,
      'active': true,
      'permissions': invite.permissions,
      'email': _myEmail,
      'displayName': _myName,
      'invitedAt': invite.createdAt,
      'invitedBy': invite.createdBy,
      'joinedAt': FieldValue.serverTimestamp(),
      'lastAuditId': a1,
    });
    batch.update(_invite(b, _myEmail), {
      'status': 'accepted',
      'acceptedBy': me.uid,
      'acceptedAt': FieldValue.serverTimestamp(),
      'lastAuditId': a2,
    });
    try {
      await runAction(batch.commit,
          denied: 'This invitation is no longer valid. Ask the owner to invite you again.');
    } on AppActionError {
      if (await _alreadyMember(b)) return;
      rethrow;
    }
  }

  /// Owner: invite [email] (or refresh a pending/cancelled invite).
  Future<void> invite({
    required String businessId,
    required String businessName,
    required String email,
    required MemberRole role,
  }) async {
    final e = email.trim().toLowerCase();
    if (e == _myEmail) throw const AppActionError('You are already the owner.');
    final existing = await runAction(() =>
        _db.collection('businesses/$businessId/members').where('email', isEqualTo: e).limit(1).get());
    if (existing.docs.isNotEmpty) throw AppActionError('$e is already a member of this business.');

    final batch = _db.batch();
    final a = _audit(batch, businessId, 'member.invite', 'invite', e, after: {'role': role.wire});
    batch.set(_invite(businessId, e), {
      'email': e,
      'businessName': businessName,
      'role': role.wire,
      'permissions': MemberPermission.defaultsFor(role),
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
      'createdBy': _me.uid,
      'lastAuditId': a,
    });
    await runAction(batch.commit, denied: 'Could not save the invitation. $e may have already joined.');
  }

  /// Owner: cancel a pending invite.
  Future<void> revokeInvite(String businessId, String email) async {
    final batch = _db.batch();
    final a = _audit(batch, businessId, 'member.invite.revoke', 'invite', email);
    batch.update(_invite(businessId, email), {
      'status': 'revoked',
      'revokedAt': FieldValue.serverTimestamp(),
      'revokedBy': _me.uid,
      'lastAuditId': a,
    });
    await runAction(batch.commit, denied: 'This invitation was already used or cancelled.');
  }

  /// Owner: change a Bill-entry member's permissions. [current] is the full current map.
  Future<void> setPermission(String businessId, Membership member, String key, bool value) async {
    final next = {
      for (final k in MemberPermission.labels.keys) k: k == key ? value : member.permissions[k] == true,
    };
    await _changeMember(businessId, member.uid, {'permissions': next},
        before: {'permissions': member.permissions}, after: {'permissions': next});
  }

  /// Owner: turn a member's access on/off. Turning off needs a sign-in within 5 minutes.
  Future<void> setActive(String businessId, Membership member, bool active) =>
      _changeMember(businessId, member.uid, {'active': active},
          before: {'active': member.active},
          after: {'active': active},
          denied: active ? null : 'Please enter your password again, then retry.');

  Future<void> _changeMember(String businessId, String uid, Map<String, Object?> change,
      {Object? before, Object? after, String? denied}) async {
    final batch = _db.batch();
    final a = _audit(batch, businessId, 'member.change', 'member', uid, before: before, after: after);
    batch.update(_member(businessId, uid), {
      ...change,
      'changedAt': FieldValue.serverTimestamp(),
      'changedBy': _me.uid,
      'lastAuditId': a,
    });
    await runAction(batch.commit, denied: denied ?? 'Only the owner can change this.');
  }
}

final workspaceRepositoryProvider = Provider<WorkspaceRepository>(
  (ref) => WorkspaceRepository(FirebaseFirestore.instance, FirebaseAuth.instance),
);
