import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/firebase/app_action.dart';
import '../../core/session/session.dart';
import 'party_import.dart';
import 'party_model.dart';

/// Party writes. Each call sends atomic batches that firestore.rules check (who may write,
/// exact fields, matching audit entry). rules-tests/rules.test.ts builds the same batches.
/// Bank numbers never go into the audit log (other members can read it); the log only
/// records that bank details changed.
class PartyRepository {
  PartyRepository(this._db, this._auth);
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  static const _uuid = Uuid();

  /// Parties per batch on import: the rules may read at most 20 documents per request.
  static const importChunk = 15;

  String get _uid {
    final u = _auth.currentUser;
    if (u == null) throw const AppActionError('Please sign in again.');
    return u.uid;
  }

  CollectionReference<Map<String, dynamic>> _parties(String b) => _db.collection('businesses/$b/parties');
  DocumentReference<Map<String, dynamic>> _bank(String b, String p) => _db.doc('businesses/$b/parties/$p/private/bank');

  String _audit(WriteBatch batch, String b, String action, String partyId, {Object? before, Object? after}) {
    final id = _uuid.v4();
    batch.set(_db.doc('businesses/$b/auditLogs/$id'), {
      'actorUid': _uid,
      'action': action,
      'entityType': 'party',
      'entityId': partyId,
      'before': before,
      'after': after,
      'reason': null,
      'createdAt': FieldValue.serverTimestamp(),
    });
    return id;
  }

  Map<String, Object> _details(String name, String city, String gstin, String phone, String notes, bool active) {
    final n = PartyRules.clean(name);
    return {
      'name': n,
      'nameKey': n.toLowerCase(),
      'city': PartyRules.clean(city),
      'gstin': PartyRules.code(gstin),
      'phone': PartyRules.clean(phone),
      'notes': PartyRules.clean(notes),
      'active': active,
    };
  }

  Map<String, Object> _bankDoc(BankDetails bank, String auditId) => {
        'accountNumber': PartyRules.account(bank.accountNumber),
        'ifsc': PartyRules.code(bank.ifsc),
        'bankName': PartyRules.clean(bank.bankName),
        'accountHolder': PartyRules.clean(bank.accountHolder),
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': _uid,
        'lastAuditId': auditId,
      };

  void _addCreate(WriteBatch batch, String b, String id, Map<String, Object> details, BankDetails? bank) {
    final a = _audit(batch, b, 'party.create', id, after: {
      'name': details['name'],
      'city': details['city'],
      'gstin': details['gstin'],
      'bankDetails': bank != null && !bank.isEmpty,
    });
    batch.set(_parties(b).doc(id), {
      ...details,
      'outstandingPaise': 0,
      'openBillCount': 0,
      'createdAt': FieldValue.serverTimestamp(),
      'createdBy': _uid,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': _uid,
      'lastAuditId': a,
    });
    if (bank != null && !bank.isEmpty) batch.set(_bank(b, id), _bankDoc(bank, a));
  }

  /// Lower-case names of every party in the business (for duplicate checks).
  Future<Set<String>> existingNameKeys(String b) async {
    final snap = await runAction(() => _parties(b).get());
    return {for (final d in snap.docs) (d.data()['nameKey'] as String? ?? '')};
  }

  Future<bool> _nameTaken(String b, String name, {String? exceptId}) async {
    final snap = await runAction(
        () => _parties(b).where('nameKey', isEqualTo: PartyRules.key(name)).limit(2).get());
    return snap.docs.any((d) => d.id != exceptId);
  }

  /// Add one party. [bank] is saved only by the owner (pass null otherwise).
  Future<String> add(String b,
      {required String name,
      String city = '',
      String gstin = '',
      String phone = '',
      String notes = '',
      BankDetails? bank}) async {
    if (await _nameTaken(b, name)) {
      throw AppActionError('A party named "${PartyRules.clean(name)}" already exists.');
    }
    final id = _parties(b).doc().id;
    final batch = _db.batch();
    _addCreate(batch, b, id, _details(name, city, gstin, phone, notes, true), bank);
    await runAction(batch.commit, denied: 'You do not have permission to add parties.');
    return id;
  }

  /// Owner: change a party's details and (optionally) its bank details.
  Future<void> update(String b, Party before,
      {required String name,
      required String city,
      required String gstin,
      required String phone,
      required String notes,
      required bool active,
      BankDetails? bank,
      bool bankChanged = false}) async {
    if (PartyRules.key(name) != PartyRules.key(before.name) && await _nameTaken(b, name, exceptId: before.id)) {
      throw AppActionError('A party named "${PartyRules.clean(name)}" already exists.');
    }
    final details = _details(name, city, gstin, phone, notes, active);
    final batch = _db.batch();
    final a = _audit(batch, b, 'party.update', before.id, before: {
      'name': before.name,
      'city': before.city,
      'gstin': before.gstin,
      'phone': before.phone,
      'notes': before.notes,
      'active': before.active,
    }, after: {
      for (final e in details.entries)
        if (e.key != 'nameKey') e.key: e.value,
      'bankDetailsChanged': bankChanged,
    });
    batch.update(_parties(b).doc(before.id), {
      ...details,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': _uid,
      'lastAuditId': a,
    });
    if (bankChanged && bank != null) batch.set(_bank(b, before.id), _bankDoc(bank, a));
    await runAction(batch.commit, denied: 'Only the owner can change party details.');
  }

  /// Owner: bank details for one party (empty if none saved).
  Future<BankDetails> bankDetails(String b, String partyId) async {
    final d = await runAction(() => _bank(b, partyId).get(), denied: 'Only the owner can see bank details.');
    return BankDetails.fromMap(d.data());
  }

  /// Owner: add every ready row of [plan], [importChunk] parties per batch.
  /// [onProgress] gets the number saved so far. If a batch fails, the earlier batches stay
  /// saved; running the import again skips them as duplicates.
  Future<int> importParties(String b, List<ImportRow> rows, {void Function(int done)? onProgress}) async {
    var done = 0;
    for (var i = 0; i < rows.length; i += importChunk) {
      final chunk = rows.sublist(i, i + importChunk > rows.length ? rows.length : i + importChunk);
      final batch = _db.batch();
      for (final r in chunk) {
        _addCreate(batch, b, _parties(b).doc().id, _details(r.name, r.city, r.gstin, '', '', true), r.bank);
      }
      await runAction(batch.commit,
          denied: 'The server refused rows ${chunk.first.rowNumber}-${chunk.last.rowNumber}. '
              '$done parties were saved before this.');
      done += chunk.length;
      onProgress?.call(done);
    }
    return done;
  }
}

final partyRepositoryProvider =
    Provider<PartyRepository>((ref) => PartyRepository(FirebaseFirestore.instance, FirebaseAuth.instance));

/// Live party list of the open business, sorted by name.
final partiesProvider = StreamProvider<List<Party>>((ref) {
  final b = ref.watch(sessionProvider.select((s) => s.membership?.businessId));
  if (b == null) return Stream.value(const []);
  return FirebaseFirestore.instance
      .collection('businesses/$b/parties')
      .orderBy('nameKey')
      .snapshots()
      .map((s) => [for (final d in s.docs) Party.fromMap(d.id, d.data())]);
});
