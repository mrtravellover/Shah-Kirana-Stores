import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/firebase/app_action.dart';
import '../../core/money/money.dart';
import '../../core/session/session.dart';
import 'adjustment_model.dart';
import 'bill_model.dart';
import 'entry_draft.dart';

/// Goods returned / other credits. Each save or reversal is ONE transaction: the event, the
/// bill's new totals (read fresh inside the transaction) and one audit entry. firestore.rules
/// check that the bill changes by exactly the event's amount and never goes below zero;
/// rules-tests/rules.test.ts builds the same writes. Needs a connection (not queued offline).
class AdjustmentRepository {
  AdjustmentRepository(this._db, this._auth);
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  static const _uuid = Uuid();

  String get _uid {
    final u = _auth.currentUser;
    if (u == null) throw const AppActionError('Please sign in again.');
    return u.uid;
  }

  DocumentReference<Map<String, dynamic>> _bill(String b, String id) => _db.doc('businesses/$b/bills/$id');

  String _audit(Transaction tx, String b, String action, AdjKind kind, String id,
      {Object? before, Object? after, String? reason}) {
    final a = _uuid.v4();
    tx.set(_db.doc('businesses/$b/auditLogs/$a'), {
      'actorUid': _uid,
      'action': action,
      'entityType': kind.wire,
      'entityId': id,
      'before': before,
      'after': after,
      'reason': reason,
      'createdAt': FieldValue.serverTimestamp(),
    });
    return a;
  }

  Future<Bill> _freshBill(Transaction tx, String b, String billId) async {
    final snap = await tx.get(_bill(b, billId));
    if (!snap.exists) throw const AppActionError('This bill was not found.');
    return Bill.fromMap(snap.id, snap.data()!);
  }

  /// Records goods returned / an other credit against [billId]. Returns the new record's id.
  Future<String> record(String b, AdjKind kind, String billId,
      {required String amountText, required String date, required String note, String referenceNumber = ''}) {
    final id = _uuid.v4();
    return runAction(
      () => _db.runTransaction((tx) async {
        final bill = await _freshBill(tx, b, billId);
        final errors = adjustmentErrors(bill, amountText: amountText, note: note, date: date);
        if (errors.isNotEmpty) throw AppActionError(errors.first);
        final amount = parseRupeesToPaise(amountText);
        final after = billAfterAdjustment(bill, kind, amount);
        final a = _audit(tx, b, '${kind.wire}.record', kind, id,
            before: {'billId': bill.id, 'remainingPaise': bill.remainingPaise},
            after: {'amountPaise': amount, 'date': date, 'remainingPaise': after['remainingPaise']},
            reason: cleanText(note));
        tx.set(_db.doc('businesses/$b/${kind.collection}/$id'), {
          'partyId': bill.partyId,
          'billId': bill.id,
          'date': date,
          'fy': financialYear(date),
          'amountPaise': amount,
          'note': cleanText(note),
          'referenceNumber': cleanBillNumber(referenceNumber),
          'status': 'posted',
          'createdAt': FieldValue.serverTimestamp(),
          'createdBy': _uid,
          'lastAuditId': a,
        });
        tx.update(_bill(b, bill.id), {
          ...after,
          'lastEventKind': kind.wire,
          'lastEventId': id,
          'lastAuditId': a,
        });
        return id;
      }),
      denied: kind == AdjKind.credit
          ? 'Only the owner can record other credits, and the amount cannot be more than what is still due.'
          : 'You may not record goods returned, or the amount is more than what is still due.',
    );
  }

  /// Reverses a return / credit: the amount goes back onto the bill (it reopens).
  Future<void> reverse(String b, Adjustment adj, String reason) => runAction(
        () => _db.runTransaction((tx) async {
          final bill = await _freshBill(tx, b, adj.billId);
          final evRef = _db.doc('businesses/$b/${adj.kind.collection}/${adj.id}');
          final ev = await tx.get(evRef);
          if (ev.data()?['status'] != 'posted') throw const AppActionError('This was already reversed.');
          final after = billAfterAdjustment(bill, adj.kind, -adj.amountPaise);
          final why = cleanText(reason);
          final a = _audit(tx, b, '${adj.kind.wire}.reverse', adj.kind, adj.id,
              before: {'status': 'posted', 'amountPaise': adj.amountPaise},
              after: {'status': 'reversed', 'remainingPaise': after['remainingPaise']},
              reason: why);
          tx.update(evRef, {
            'status': 'reversed',
            'reversedAt': FieldValue.serverTimestamp(),
            'reversedBy': _uid,
            'reversalReason': why.length > 200 ? why.substring(0, 200).trim() : why,
            'lastAuditId': a,
          });
          tx.update(_bill(b, bill.id), {
            ...after,
            'lastEventKind': '${adj.kind.wire}_reversal',
            'lastEventId': adj.id,
            'lastAuditId': a,
          });
        }),
        denied: 'You may not reverse this. Returns: the owner or the person who recorded it. Credits: the owner.',
      );
}

final adjustmentRepositoryProvider = Provider<AdjustmentRepository>(
    (ref) => AdjustmentRepository(FirebaseFirestore.instance, FirebaseAuth.instance));

String? _biz(Ref ref) => ref.watch(sessionProvider.select((s) => s.membership?.businessId));

Stream<List<Adjustment>> _watch(Ref ref, AdjKind kind, String field, String value) {
  final b = _biz(ref);
  if (b == null) return Stream.value(const []);
  return FirebaseFirestore.instance
      .collection('businesses/$b/${kind.collection}')
      .where(field, isEqualTo: value)
      .snapshots()
      .map((s) => [for (final d in s.docs) Adjustment.fromMap(kind, d.id, d.data())]);
}

final _partyReturns = StreamProvider.autoDispose
    .family<List<Adjustment>, String>((ref, p) => _watch(ref, AdjKind.goodsReturn, 'partyId', p));
final _partyCredits = StreamProvider.autoDispose
    .family<List<Adjustment>, String>((ref, p) => _watch(ref, AdjKind.credit, 'partyId', p));
final _billReturns = StreamProvider.autoDispose
    .family<List<Adjustment>, String>((ref, id) => _watch(ref, AdjKind.goodsReturn, 'billId', id));
final _billCredits = StreamProvider.autoDispose
    .family<List<Adjustment>, String>((ref, id) => _watch(ref, AdjKind.credit, 'billId', id));

AsyncValue<List<Adjustment>> _both(AsyncValue<List<Adjustment>> a, AsyncValue<List<Adjustment>> c) {
  if (a.hasError) return AsyncValue.error(a.error!, a.stackTrace ?? StackTrace.current);
  if (c.hasError) return AsyncValue.error(c.error!, c.stackTrace ?? StackTrace.current);
  if (!a.hasValue || !c.hasValue) return const AsyncValue.loading();
  return AsyncValue.data([...a.value!, ...c.value!]);
}

/// Every return and credit of one party (live).
final partyAdjustmentsProvider = Provider.autoDispose.family<AsyncValue<List<Adjustment>>, String>(
    (ref, p) => _both(ref.watch(_partyReturns(p)), ref.watch(_partyCredits(p))));

/// Every return and credit of one bill (live), oldest first.
final billAdjustmentsProvider = Provider.autoDispose.family<AsyncValue<List<Adjustment>>, String>((ref, id) =>
    _both(ref.watch(_billReturns(id)), ref.watch(_billCredits(id)))
        .whenData((l) => l..sort((x, y) => '${x.date}${x.createdAt}'.compareTo('${y.date}${y.createdAt}'))));
