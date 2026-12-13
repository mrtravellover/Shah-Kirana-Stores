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

/// One line of a party's ledger: a bill (+) or the reversal of a bill (−).
class LedgerLine {
  LedgerLine({required this.date, required this.amountPaise, required this.bill, required this.isReversal});
  final String date;
  final int amountPaise; // signed: + increases payable
  final Bill bill;
  final bool isReversal;
  int balancePaise = 0;
}

/// Chronological ledger with a running balance. Reversed bills appear twice: the bill on
/// its date and the reversal on the date it was reversed, so the balance stays correct and
/// nothing disappears from history. Payments, returns and discounts join in later milestones.
List<LedgerLine> partyLedger(Iterable<Bill> bills) {
  final lines = <LedgerLine>[];
  for (final b in bills) {
    lines.add(LedgerLine(date: b.billDate, amountPaise: b.originalPaise, bill: b, isReversal: false));
    if (b.isReversed) {
      final when = b.reversedAt == null ? b.billDate : todayInIndia(b.reversedAt);
      lines.add(LedgerLine(date: when, amountPaise: -b.originalPaise, bill: b, isReversal: true));
    }
  }
  int created(LedgerLine l) => l.bill.createdAt?.millisecondsSinceEpoch ?? 0;
  lines.sort((a, b) {
    var c = a.date.compareTo(b.date);
    if (c != 0) return c;
    c = (a.isReversal ? 1 : 0).compareTo(b.isReversal ? 1 : 0);
    if (c != 0) return c;
    c = created(a).compareTo(created(b));
    return c != 0 ? c : a.bill.id.compareTo(b.bill.id);
  });
  var balance = 0;
  for (final l in lines) {
    balance += l.amountPaise;
    l.balancePaise = balance;
  }
  return lines;
}

/// Data health check (owner, More screen): every bill's figures must add up.
/// Returns one plain-language line per problem; empty means all good.
List<String> checkBills(Iterable<Bill> bills) {
  final problems = <String>[];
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
  }
  return problems;
}
