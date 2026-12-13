enum MemberRole {
  owner('owner', 'Owner'),
  entryOperator('entry_operator', 'Bill entry'),
  viewer('viewer', 'View only');

  const MemberRole(this.wire, this.label);

  /// Value stored in Firestore.
  final String wire;

  /// Plain-language label shown in the app.
  final String label;

  static MemberRole fromWire(Object? v) =>
      MemberRole.values.firstWhere((r) => r.wire == v, orElse: () => MemberRole.viewer);
}

/// Per-member permission flags (owner always has all of them).
class MemberPermission {
  static const confirmPayments = 'canConfirmPayments';
  static const recordReturns = 'canRecordReturns';
  static const recordDiscounts = 'canRecordDiscounts';
  static const quickAddParty = 'canQuickAddParty';

  static const labels = <String, String>{
    confirmPayments: 'Can confirm payments',
    recordReturns: 'Can record goods returned',
    recordDiscounts: 'Can record cash discounts',
    quickAddParty: 'Can add new parties',
  };

  /// Starting permissions per role (plan decisions Q4-Q6). The rules accept only these four keys.
  static Map<String, bool> defaultsFor(MemberRole role) => switch (role) {
        MemberRole.owner => {
            confirmPayments: true,
            recordReturns: true,
            recordDiscounts: true,
            quickAddParty: true,
          },
        MemberRole.entryOperator => {
            confirmPayments: false,
            recordReturns: true,
            recordDiscounts: false,
            quickAddParty: true,
          },
        MemberRole.viewer => {
            confirmPayments: false,
            recordReturns: false,
            recordDiscounts: false,
            quickAddParty: false,
          },
      };
}

class Membership {
  const Membership({
    required this.uid,
    required this.businessId,
    required this.businessName,
    required this.role,
    required this.active,
    required this.permissions,
    this.displayName,
    this.email,
  });

  final String uid;
  final String businessId;
  final String businessName;
  final MemberRole role;
  final bool active;
  final Map<String, bool> permissions;
  final String? displayName;
  final String? email;

  bool get isOwner => role == MemberRole.owner;

  bool can(String permission) =>
      isOwner || (role != MemberRole.viewer && permissions[permission] == true);

  factory Membership.fromMap(String businessId, Map<String, dynamic> d) {
    final perms = <String, bool>{};
    final raw = d['permissions'];
    if (raw is Map) {
      raw.forEach((k, v) => perms['$k'] = v == true);
    }
    return Membership(
      uid: d['uid'] as String? ?? '',
      businessId: businessId,
      businessName: d['businessName'] as String? ?? 'Business',
      role: MemberRole.fromWire(d['role']),
      active: d['active'] == true,
      permissions: perms,
      displayName: d['displayName'] as String?,
      email: d['email'] as String?,
    );
  }
}
