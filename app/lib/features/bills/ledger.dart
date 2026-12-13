import 'adjustment_model.dart';
import 'bill_model.dart';

/// What one party owes, built from its open bills.
class PartyDue {
  PartyDue(this.partyId);
  final String partyId;
  int duePaise = 0;
  int openBills = 0;
  String? oldestDate;
}

/// Groups open bills by party, largest amount due first.
List<PartyDue> duesByParty(Iterable<Bill> bills) {
  final map = <String, PartyDue>{};
  for (final b in bills) {
    if (!b.isOpen || b.remainingPaise <= 0) continue;
    final d = map.putIfAbsent(b.partyId, () => PartyDue(b.partyId));
    d.duePaise += b.remainingPaise;
    d.openBills++;
    if (d.oldestDate == null || b.billDate.compareTo(d.oldestDate!) < 0) d.oldestDate = b.billDate;
  }
  final list = map.values.toList()
    ..sort((a, b) {
      final c = b.duePaise.compareTo(a.duePaise);
      return c != 0 ? c : a.partyId.compareTo(b.partyId);
    });
  return list;
}

/// Kinds of ledger lines (also the ledger's type filter).
enum LedgerType {
  bill('Bills'),
  goodsReturn('Goods returned'),
  credit('Other credits'),
  reversal('Reversals');

  const LedgerType(this.label);
  final String label;
}

/// One line of a party's ledger. [amountPaise] is signed: + increases what we owe.
class LedgerLine {
  LedgerLine({
    required this.date,
    required this.amountPaise,
    required this.type,
    required this.bill,
    this.adjustment,
    this.isReversal = false,
    this.at,
  });
  final String date;
  final int amountPaise;
  final LedgerType type; // for a reversal line: LedgerType.reversal
  final Bill? bill; // the bill the line is about (may be null if it is not loaded)
  final Adjustment? adjustment; // set for return / credit lines and their reversals
  final bool isReversal;
  final DateTime? at; // when it was recorded (orders lines of the same date)
  int balancePaise = 0;

  String get billLabel => bill?.label ?? 'Bill';

  String get title {
    final adj = adjustment;
    if (adj == null) return isReversal ? 'Reversed: $billLabel' : billLabel;
    return isReversal ? '${adj.kind.label} reversed ($billLabel)' : '${adj.kind.label} ($billLabel)';
  }

  String get note {
    final adj = adjustment;
    if (adj == null) return isReversal ? (bill?.reversalReason ?? '') : (bill?.description ?? '');
    return isReversal ? (adj.reversalReason ?? '') : adj.note;
  }
}

/// Chronological ledger with a running balance, built from the source records:
/// bills (+), goods returned (−), other credits (−). A reversed record stays on its own date
/// and its reversal is a separate opposite line on the day it was reversed, so nothing
/// disappears from history and the final balance equals what is still due.
List<LedgerLine> partyLedger(Iterable<Bill> bills, [Iterable<Adjustment> adjustments = const []]) {
  final lines = <LedgerLine>[];
  final byId = {for (final b in bills) b.id: b};
  for (final b in bills) {
    lines.add(LedgerLine(date: b.billDate, amountPaise: b.originalPaise, type: LedgerType.bill, bill: b, at: b.createdAt));
    if (b.isReversed) {
      lines.add(LedgerLine(
        date: b.reversedAt == null ? b.billDate : todayInIndia(b.reversedAt),
        amountPaise: -b.originalPaise,
        type: LedgerType.reversal,
        bill: b,
        isReversal: true,
        at: b.reversedAt,
      ));
    }
  }
  for (final a in adjustments) {
    final bill = byId[a.billId];
    lines.add(LedgerLine(
      date: a.date,
      amountPaise: -a.amountPaise,
      type: a.kind == AdjKind.goodsReturn ? LedgerType.goodsReturn : LedgerType.credit,
      bill: bill,
      adjustment: a,
      at: a.createdAt,
    ));
    if (a.isReversed) {
      lines.add(LedgerLine(
        date: a.reversedAt == null ? a.date : todayInIndia(a.reversedAt),
        amountPaise: a.amountPaise,
        type: LedgerType.reversal,
        bill: bill,
        adjustment: a,
        isReversal: true,
        at: a.reversedAt,
      ));
    }
  }
  int ms(LedgerLine l) => l.at?.millisecondsSinceEpoch ?? 0;
  lines.sort((a, b) {
    var c = a.date.compareTo(b.date);
    if (c != 0) return c;
    // Same day: bills first, then reductions, then reversals; then in the order recorded.
    int rank(LedgerLine l) => l.isReversal ? 2 : (l.type == LedgerType.bill ? 0 : 1);
    c = rank(a).compareTo(rank(b));
    if (c != 0) return c;
    c = ms(a).compareTo(ms(b));
    return c != 0 ? c : '${a.bill?.id}${a.adjustment?.id}'.compareTo('${b.bill?.id}${b.adjustment?.id}');
  });
  var balance = 0;
  for (final l in lines) {
    balance += l.amountPaise;
    l.balancePaise = balance;
  }
  return lines;
}

/// A date range for the ledger, both ends inclusive ("YYYY-MM-DD"); null = open-ended.
class LedgerPeriod {
  const LedgerPeriod(this.label, {this.from, this.to});
  final String label;
  final String? from;
  final String? to;

  static const all = LedgerPeriod('All time');

  /// Indian financial year, e.g. fy('2026-27') = 1 Apr 2026 .. 31 Mar 2027.
  factory LedgerPeriod.fy(String fy) {
    final start = int.parse(fy.substring(0, 4));
    return LedgerPeriod('FY $fy', from: '$start-04-01', to: '${start + 1}-03-31');
  }

  factory LedgerPeriod.calendarYear(int year) => LedgerPeriod('Jan–Dec $year', from: '$year-01-01', to: '$year-12-31');

  bool contains(String date) => (from == null || date.compareTo(from!) >= 0) && (to == null || date.compareTo(to!) <= 0);
}

/// The ledger for a period, with optional type and bill-number filters.
class LedgerView {
  LedgerView({
    required this.openingPaise,
    required this.closingPaise,
    required this.lines,
    required this.totals,
  });

  /// Balance before the period starts (all types, ignoring filters).
  final int openingPaise;

  /// Balance at the end of the period (all types, ignoring filters).
  final int closingPaise;

  /// Lines inside the period that pass the filters. balancePaise is the true running balance.
  final List<LedgerLine> lines;

  /// Sum of the shown lines per type (signed).
  final Map<LedgerType, int> totals;
}

LedgerView viewLedger(List<LedgerLine> all,
    {LedgerPeriod period = LedgerPeriod.all, Set<LedgerType>? types, String billQuery = ''}) {
  var opening = 0;
  var closing = 0;
  final shown = <LedgerLine>[];
  final q = billQuery.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');
  for (final l in all) {
    if (period.from != null && l.date.compareTo(period.from!) < 0) {
      opening = l.balancePaise;
      closing = l.balancePaise;
      continue;
    }
    if (period.to != null && l.date.compareTo(period.to!) > 0) continue;
    closing = l.balancePaise;
    if (types != null && types.isNotEmpty && !types.contains(l.type)) continue;
    if (q.isNotEmpty && !(l.bill?.billNumber.toUpperCase().contains(q) ?? false)) continue;
    shown.add(l);
  }
  final totals = <LedgerType, int>{};
  for (final l in shown) {
    totals[l.type] = (totals[l.type] ?? 0) + l.amountPaise;
  }
  return LedgerView(openingPaise: opening, closingPaise: closing, lines: shown, totals: totals);
}

/// Data health check (owner, More screen): every bill's figures must add up, and (when the
/// returns/credits are given) each bill's returned/credited totals must equal its posted records.
/// Returns one plain-language line per problem; empty means all good.
List<String> checkBills(Iterable<Bill> bills, [Iterable<Adjustment>? adjustments]) {
  final problems = <String>[];
  final returned = <String, int>{};
  final credited = <String, int>{};
  final billIds = {for (final b in bills) b.id};
  if (adjustments != null) {
    for (final a in adjustments) {
      if (!billIds.contains(a.billId)) {
        problems.add('${a.kind.label} of ${a.date}: its bill is missing');
        continue;
      }
      if (a.isReversed) continue;
      final m = a.kind == AdjKind.goodsReturn ? returned : credited;
      m[a.billId] = (m[a.billId] ?? 0) + a.amountPaise;
    }
  }
  for (final b in bills) {
    final expected = b.originalPaise - b.returnedPaise - b.discountedPaise - b.creditedPaise - b.paidPaise;
    final name = '${b.label} (${b.billDate})';
    if (b.originalPaise <= 0) problems.add('$name: amount is not above zero');
    if (b.remainingPaise != expected) problems.add('$name: remaining does not match its returns/discounts/payments');
    if (b.remainingPaise < 0) problems.add('$name: remaining is below zero');
    final shouldBe = b.isReversed
        ? 'reversed'
        : b.remainingPaise == 0
            ? 'settled'
            : b.remainingPaise == b.originalPaise
                ? 'open'
                : 'partial';
    if (b.status != shouldBe) problems.add('$name: status "${b.status}" should be "$shouldBe"');
    if (b.isReversed && (b.reversalReason ?? '').isEmpty) problems.add('$name: reversed without a reason');
    if (adjustments != null) {
      if (b.returnedPaise != (returned[b.id] ?? 0)) problems.add('$name: goods returned total does not match its records');
      if (b.creditedPaise != (credited[b.id] ?? 0)) problems.add('$name: credits total does not match its records');
    }
  }
  return problems;
}
