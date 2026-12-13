import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/firebase/app_action.dart';
import '../../core/money/money.dart';
import '../../core/session/session.dart';
import 'bill_model.dart';
import 'entry_draft.dart';

/// An earlier bill with the same party + bill number.
class DuplicateHit {
  const DuplicateHit({required this.billId, required this.billDate, required this.amountPaise, this.inDraftRow});
  final String billId;
  final String billDate;
  final int amountPaise;

  /// Set when the earlier one is another row of the same draft (1-based row number).
  final int? inDraftRow;
}

/// Result of saving a draft.
class SaveResult {
  const SaveResult({required this.savedBillIds, required this.totalPaise});
  final List<String> savedBillIds;
  final int totalPaise;
}

/// Bill writes. Each save chunk is ONE atomic batch: entryBatches doc + bills + one audit
/// entry. firestore.rules check every field; rules-tests/rules.test.ts builds the same batches.
class BillRepository {
  BillRepository(this._db, this._auth);
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  static const _uuid = Uuid();

  String get _uid {
    final u = _auth.currentUser;
    if (u == null) throw const AppActionError('Please sign in again.');
    return u.uid;
  }

  CollectionReference<Map<String, dynamic>> _bills(String b) => _db.collection('businesses/$b/bills');

  String _audit(WriteBatch batch, String b, String action, String entityType, String entityId,
      {Object? before, Object? after, String? reason}) {
    final id = _uuid.v4();
    batch.set(_db.doc('businesses/$b/auditLogs/$id'), {
      'actorUid': _uid,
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

  Map<String, Object?> _billDoc({
    required String partyId,
    required String billNumber,
    required String description,
    required String date,
    required int amountPaise,
    required String entryBatchId,
    required String auditId,
    bool duplicateAck = false,
    String duplicateReason = '',
    String? replacesBillId,
  }) {
    final number = cleanBillNumber(billNumber);
    return {
      'partyId': partyId,
      'billNumber': number,
      'billNumberKey': number.toUpperCase(),
      'description': cleanText(description),
      'billDate': date,
      'fy': financialYear(date),
      'originalAmountPaise': amountPaise,
      'kind': 'purchase',
      'entryBatchId': entryBatchId,
      'source': 'manual',
      'duplicateWarningAcknowledged': duplicateAck,
      'duplicateReason': duplicateAck ? cleanText(duplicateReason) : '',
      'returnedPaise': 0,
      'discountedPaise': 0,
      'creditedPaise': 0,
      'paidPaise': 0,
      'remainingPaise': amountPaise,
      'status': 'open',
      'replacesBillId': replacesBillId,
      'createdAt': FieldValue.serverTimestamp(),
      'createdBy': _uid,
      'lastAuditId': auditId,
    };
  }

  /// Adds an entry batch + its bills + one audit entry to [batch].
  void _addChunk(WriteBatch batch, String b, EntryDraft draft, List<DraftRow> rows,
      {required int index, required int count, String? replacesBillId}) {
    final entryBatchId = _uuid.v4();
    final amounts = [for (final r in rows) parseRupeesToPaise(r.amountText)];
    final total = amounts.fold<int>(0, (a, x) => a + x);
    final a = _audit(batch, b, replacesBillId == null ? 'bill.create' : 'bill.correct.create', 'entryBatch',
        entryBatchId,
        after: {'bills': rows.length, 'totalPaise': total, 'entryDate': draft.entryDate});
    batch.set(_db.doc('businesses/$b/entryBatches/$entryBatchId'), {
      'entryDate': draft.entryDate,
      'note': cleanText(draft.note),
      'rowCount': rows.length,
      'totalAmountPaise': total,
      'draftId': draft.draftId,
      'chunkIndex': index,
      'chunkCount': count,
      'status': 'committed',
      'createdAt': FieldValue.serverTimestamp(),
      'createdBy': _uid,
      'lastAuditId': a,
    });
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      batch.set(
        _bills(b).doc(r.id),
        _billDoc(
          partyId: draft.partyOf(r)!,
          billNumber: r.billNumber,
          description: r.description,
          date: draft.dateOf(r),
          amountPaise: amounts[i],
          entryBatchId: entryBatchId,
          auditId: a,
          duplicateAck: r.duplicateAck,
          duplicateReason: r.duplicateReason,
          replacesBillId: replacesBillId,
        ),
      );
    }
  }

  /// Ids (of [ids]) that already exist on the server.
  Future<Set<String>> _existing(String b, List<String> ids) async {
    final found = <String>{};
    for (var i = 0; i < ids.length; i += 30) {
      final part = ids.sublist(i, i + 30 > ids.length ? ids.length : i + 30);
      final snap = await runAction(() => _bills(b)
          .where(FieldPath.documentId, whereIn: part)
          .get(const GetOptions(source: Source.server)));
      found.addAll(snap.docs.map((d) => d.id));
    }
    return found;
  }

  /// Saves every filled row of [draft]. Safe to call again after any failure or lost reply:
  /// bills that already reached the server are recognised by their fixed ids and skipped.
  /// [onChunk] reports progress (chunks done, chunks total).
  Future<SaveResult> saveDraft(String b, EntryDraft draft, {void Function(int done, int total)? onChunk}) async {
    var rows = draft.filledRows;
    final allIds = [for (final r in rows) r.id];
    final total = rows.fold<int>(0, (s, r) => s + parseRupeesToPaise(r.amountText));
    if (draft.sending) {
      final already = await _existing(b, allIds);
      rows = rows.where((r) => !already.contains(r.id)).toList();
    }
    final chunks = planChunks(draft, rows);
    for (var i = 0; i < chunks.length; i++) {
      final batch = _db.batch();
      _addChunk(batch, b, draft, chunks[i], index: i, count: chunks.length);
      try {
        await runAction(batch.commit,
            denied: 'The server refused these bills. Check that each party is still active, then try again.');
      } on AppActionError catch (e) {
        // A refused chunk may simply be one that an earlier, unconfirmed attempt already saved.
        if (e.code != 'permission-denied') rethrow;
        final ids = [for (final r in chunks[i]) r.id];
        final already = await _existing(b, ids);
        if (already.length != ids.length) rethrow;
      }
      onChunk?.call(i + 1, chunks.length);
    }
    return SaveResult(savedBillIds: allIds, totalPaise: total);
  }

  /// Earlier bills with the same party + bill number (reversed ones don't count), plus
  /// repeats inside the draft. Rows without a bill number are not checked.
  Future<Map<String, DuplicateHit>> findDuplicates(String b, EntryDraft draft) async {
    final hits = <String, DuplicateHit>{};
    final inside = duplicatesInsideDraft(draft);
    final cache = <String, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
    for (final r in draft.filledRows) {
      final party = draft.partyOf(r);
      final key = billNumberKey(r.billNumber);
      if (party == null || key.isEmpty) continue;
      if (inside.containsKey(r.id)) {
        hits[r.id] = DuplicateHit(billId: '', billDate: '', amountPaise: 0, inDraftRow: inside[r.id]);
        continue;
      }
      final k = '$party|$key';
      final docs = cache[k] ??= (await runAction(() => _bills(b)
              .where('partyId', isEqualTo: party)
              .where('billNumberKey', isEqualTo: key)
              .limit(5)
              .get()))
          .docs;
      for (final d in docs) {
        if (d.id == r.id || d.data()['status'] == 'reversed') continue;
        hits[r.id] = DuplicateHit(
          billId: d.id,
          billDate: d.data()['billDate'] as String? ?? '',
          amountPaise: (d.data()['originalAmountPaise'] as num?)?.toInt() ?? 0,
        );
        break;
      }
    }
    return hits;
  }

  /// Reverse a bill (it stays in history, marked Reversed, and stops counting as due).
  Future<void> reverse(String b, Bill bill, String reason) async {
    final batch = _db.batch();
    final a = _audit(batch, b, 'bill.reverse', 'bill', bill.id,
        before: {'status': bill.status, 'amountPaise': bill.originalPaise}, after: {'status': 'reversed'},
        reason: cleanText(reason));
    batch.update(_bills(b).doc(bill.id), {
      'status': 'reversed',
      'reversedAt': FieldValue.serverTimestamp(),
      'reversedBy': _uid,
      'reversalReason': cleanText(reason),
      'lastAuditId': a,
    });
    await runAction(batch.commit,
        denied: 'This bill cannot be reversed: it was already reversed, something is recorded against it, '
            'or only the owner may reverse it.');
  }

  /// Correct a bill: reverse it and save the corrected bill, linked both ways, in ONE batch.
  /// Returns the new bill id.
  Future<String> correct(String b, Bill old,
      {required String partyId,
      required String billNumber,
      required String description,
      required String date,
      required String amountText,
      required String reason}) async {
    final draft = EntryDraft(mode: EntryMode.single, entryDate: date, rows: [
      DraftRow(partyId: partyId, billNumber: billNumber, description: description, amountText: amountText),
    ]);
    final row = draft.rows.single;
    final batch = _db.batch();
    final why = 'Corrected: ${cleanText(reason)}';
    final a = _audit(batch, b, 'bill.correct', 'bill', old.id,
        before: {
          'partyId': old.partyId,
          'billNumber': old.billNumber,
          'billDate': old.billDate,
          'amountPaise': old.originalPaise,
        },
        after: {
          'partyId': partyId,
          'billNumber': cleanBillNumber(billNumber),
          'billDate': date,
          'amountPaise': parseRupeesToPaise(amountText),
          'newBillId': row.id,
        },
        reason: why);
    batch.update(_bills(b).doc(old.id), {
      'status': 'reversed',
      'reversedAt': FieldValue.serverTimestamp(),
      'reversedBy': _uid,
      'reversalReason': why.length > 200 ? why.substring(0, 200).trim() : why,
      'replacedByBillId': row.id,
      'lastAuditId': a,
    });
    _addChunk(batch, b, draft, [row], index: 0, count: 1, replacesBillId: old.id);
    await runAction(batch.commit,
        denied: 'This bill cannot be corrected: something is recorded against it, '
            'or only the owner may correct it.');
    return row.id;
  }
}

final billRepositoryProvider =
    Provider<BillRepository>((ref) => BillRepository(FirebaseFirestore.instance, FirebaseAuth.instance));

String? _biz(Ref ref) => ref.watch(sessionProvider.select((s) => s.membership?.businessId));

/// All unpaid / part-paid bills of the open business (live). The Dues screen, Home totals
/// and party totals are worked out from these on the device.
final openBillsProvider = StreamProvider<List<Bill>>((ref) {
  final b = _biz(ref);
  if (b == null) return Stream.value(const []);
  return FirebaseFirestore.instance
      .collection('businesses/$b/bills')
      .where('status', whereIn: ['open', 'partial'])
      .snapshots()
      .map((s) => [for (final d in s.docs) Bill.fromMap(d.id, d.data())]);
});

/// Every bill of one party (live), for its ledger.
final partyBillsProvider = StreamProvider.autoDispose.family<List<Bill>, String>((ref, partyId) {
  final b = _biz(ref);
  if (b == null) return Stream.value(const []);
  return FirebaseFirestore.instance
      .collection('businesses/$b/bills')
      .where('partyId', isEqualTo: partyId)
      .snapshots()
      .map((s) => [for (final d in s.docs) Bill.fromMap(d.id, d.data())]);
});

final billProvider = StreamProvider.autoDispose.family<Bill?, String>((ref, id) {
  final b = _biz(ref);
  if (b == null) return Stream.value(null);
  return FirebaseFirestore.instance
      .doc('businesses/$b/bills/$id')
      .snapshots()
      .map((d) => d.exists ? Bill.fromMap(d.id, d.data()!) : null);
});

/// Bills entered today (India time), newest first.
final todaysBillsProvider = StreamProvider<List<Bill>>((ref) {
  final b = _biz(ref);
  if (b == null) return Stream.value(const []);
  return FirebaseFirestore.instance
      .collection('businesses/$b/bills')
      .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(startOfTodayInIndia()))
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((s) => [for (final d in s.docs) Bill.fromMap(d.id, d.data())]);
});

/// The 10 most recently entered bills.
final recentBillsProvider = StreamProvider<List<Bill>>((ref) {
  final b = _biz(ref);
  if (b == null) return Stream.value(const []);
  return FirebaseFirestore.instance
      .collection('businesses/$b/bills')
      .orderBy('createdAt', descending: true)
      .limit(10)
      .snapshots()
      .map((s) => [for (final d in s.docs) Bill.fromMap(d.id, d.data())]);
});

/// Member uid -> display name, for "Entered by".
final memberNamesProvider = StreamProvider<Map<String, String>>((ref) {
  final b = _biz(ref);
  if (b == null) return Stream.value(const {});
  return FirebaseFirestore.instance.collection('businesses/$b/members').snapshots().map((s) => {
        for (final d in s.docs) d.id: (d.data()['displayName'] as String? ?? d.data()['email'] as String? ?? 'Member'),
      });
});
