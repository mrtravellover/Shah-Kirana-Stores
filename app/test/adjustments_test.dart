import 'package:flutter_test/flutter_test.dart';
import 'package:vendor_ledger/features/bills/adjustment_model.dart';
import 'package:vendor_ledger/features/bills/bill_model.dart';
import 'package:vendor_ledger/features/bills/ledger.dart';

Bill bill(String id, int amount,
    {String date = '2026-12-01', int returned = 0, int credited = 0, String? status, String party = 'A'}) {
  final remaining = amount - returned - credited;
  return Bill(
    id: id,
    partyId: party,
    billNumber: id,
    description: '',
    billDate: date,
    originalPaise: amount,
    returnedPaise: returned,
    creditedPaise: credited,
    remainingPaise: remaining,
    status: status ?? (remaining == 0 ? 'settled' : remaining == amount ? 'open' : 'partial'),
    createdBy: 'u1',
  );
}

Adjustment adj(String id, AdjKind kind, String billId, int amount,
        {String date = '2026-12-05', bool reversed = false, DateTime? reversedAt}) =>
    Adjustment(
      id: id,
      kind: kind,
      partyId: 'A',
      billId: billId,
      date: date,
      amountPaise: amount,
      note: 'note',
      status: reversed ? 'reversed' : 'posted',
      createdBy: 'u1',
      reversedAt: reversedAt,
      reversalReason: reversed ? 'mistake' : null,
    );

/// Applies [a] to [b] the way the app (and the rules) do.
Bill apply(Bill b, AdjKind kind, int delta) {
  final m = billAfterAdjustment(b, kind, delta);
  return Bill(
    id: b.id,
    partyId: b.partyId,
    billNumber: b.billNumber,
    description: b.description,
    billDate: b.billDate,
    originalPaise: b.originalPaise,
    returnedPaise: m['returnedPaise']! as int,
    creditedPaise: m['creditedPaise']! as int,
    remainingPaise: m['remainingPaise']! as int,
    status: m['status']! as String,
    createdBy: b.createdBy,
  );
}

void main() {
  test('Scenario C (return part): ₹10,000 bill, ₹2,000 returned -> ₹8,000 remaining, Partial', () {
    final b = apply(bill('105', 1000000), AdjKind.goodsReturn, 200000);
    expect((b.returnedPaise, b.remainingPaise, b.status), (200000, 800000, 'partial'));
    // The ledger labels it as goods returned, never as a discount or payment.
    final lines = partyLedger([b], [adj('r1', AdjKind.goodsReturn, '105', 200000)]);
    expect(lines.map((l) => (l.type, l.amountPaise)), [(LedgerType.bill, 1000000), (LedgerType.goodsReturn, -200000)]);
    expect(lines.last.title, 'Goods returned (Bill 105)');
    expect(lines.last.balancePaise, 800000);
  });

  test('a full return settles the bill; reversing it reopens the bill', () {
    final settled = apply(bill('1', 50000), AdjKind.goodsReturn, 50000);
    expect((settled.remainingPaise, settled.status), (0, 'settled'));
    final reopened = apply(settled, AdjKind.goodsReturn, -50000);
    expect((reopened.returnedPaise, reopened.remainingPaise, reopened.status), (0, 50000, 'open'));
    expect(reopened.untouched, isTrue); // may now be reversed or corrected
  });

  group('adjustmentErrors', () {
    final b = bill('1', 100000, returned: 20000); // ₹800 still due
    List<String> e(String amount, {String note = 'two boxes', String date = '2026-12-13'}) =>
        adjustmentErrors(b, amountText: amount, note: note, date: date);

    test('partial and exact returns are fine', () {
      expect(e('300'), isEmpty);
      expect(e('800'), isEmpty);
      expect(e('799.99'), isEmpty);
    });
    test('over-return, zero, negative, empty, decimals, note and date are refused', () {
      expect(e('800.01'), ['More than the ₹800.00 still due on this bill']);
      expect(e('0'), ['Amount must be more than zero']);
      expect(e('-5'), ['Amount must be more than zero']);
      expect(e(''), ['Amount required']);
      expect(e('1.234'), ['Use at most 2 digits after the point']);
      expect(e('abc'), ['Amount should be a number, like 1500 or 1500.50']);
      expect(e('10', note: 'ok'), ['Write a short note (at least 3 letters)']);
      expect(e('10', date: ''), ['Choose a date']);
    });
    test('nothing can be recorded on a reversed bill', () {
      final r = Bill(
          id: 'x', partyId: 'A', billNumber: '9', description: '', billDate: '2026-12-01',
          originalPaise: 100, remainingPaise: 100, status: 'reversed', createdBy: 'u');
      expect(adjustmentErrors(r, amountText: '1', note: 'abc', date: '2026-12-13'), contains('This bill is reversed'));
    });
  });

  test('reversed return / credit: the reduction stays on its date, the reversal adds it back later', () {
    final lines = partyLedger([
      bill('1', 100000),
    ], [
      adj('r1', AdjKind.goodsReturn, '1', 30000, date: '2026-12-02', reversed: true, reversedAt: DateTime.utc(2026, 12, 10, 6)),
      adj('c1', AdjKind.credit, '1', 5000, date: '2026-12-03'),
    ]);
    expect(lines.map((l) => (l.date, l.type, l.amountPaise, l.balancePaise)), [
      ('2026-12-01', LedgerType.bill, 100000, 100000),
      ('2026-12-02', LedgerType.goodsReturn, -30000, 70000),
      ('2026-12-03', LedgerType.credit, -5000, 65000),
      ('2026-12-10', LedgerType.reversal, 30000, 95000),
    ]);
    expect(lines.last.title, 'Goods returned reversed (Bill 1)');
  });

  test('the running balance ends at what is still due (equals the source records)', () {
    final b1 = apply(apply(bill('1', 1000000), AdjKind.goodsReturn, 200000), AdjKind.credit, 50000);
    final b2 = bill('2', 300000);
    final b3 = Bill(
        id: '3', partyId: 'A', billNumber: '3', description: '', billDate: '2026-12-04',
        originalPaise: 70000, remainingPaise: 70000, status: 'reversed', createdBy: 'u',
        reversedAt: DateTime.utc(2026, 12, 6), reversalReason: 'wrong');
    final adjs = [
      adj('r1', AdjKind.goodsReturn, '1', 200000),
      adj('c1', AdjKind.credit, '1', 50000),
      adj('r0', AdjKind.goodsReturn, '2', 10000, reversed: true, reversedAt: DateTime.utc(2026, 12, 7)),
    ];
    final lines = partyLedger([b1, b2, b3], adjs);
    final due = [b1, b2, b3].where((b) => !b.isReversed).fold<int>(0, (s, b) => s + b.remainingPaise);
    expect(lines.last.balancePaise, due);
    expect(due, 750000 + 300000);
    expect(checkBills([b1, b2, b3], adjs), isEmpty);
  });

  test('checkBills catches a bill whose returned total does not match its records', () {
    final b = apply(bill('1', 100000), AdjKind.goodsReturn, 20000);
    expect(checkBills([b], []), ['Bill 1 (2026-12-01): goods returned total does not match its records']);
    expect(checkBills([b], [adj('r1', AdjKind.goodsReturn, '1', 20000)]), isEmpty);
    expect(checkBills([b], [adj('r1', AdjKind.goodsReturn, 'gone', 1)]), contains('Goods returned of 2026-12-05: its bill is missing'));
  });

  group('ledger periods and filters', () {
    // Year boundary: 31 Mar 2027 is FY 2026-27, 1 Apr 2027 is FY 2027-28.
    final lines = partyLedger([
      bill('a', 100000, date: '2026-12-15'),
      bill('b', 40000, date: '2027-03-31'),
      bill('c', 25000, date: '2027-04-01'),
    ], [
      adj('r1', AdjKind.goodsReturn, 'b', 10000, date: '2027-04-01'),
    ]);

    test('FY split on 31 Mar / 1 Apr with opening and closing balances', () {
      final fy1 = viewLedger(lines, period: LedgerPeriod.fy('2026-27'));
      expect(fy1.lines.map((l) => l.date), ['2026-12-15', '2027-03-31']);
      expect((fy1.openingPaise, fy1.closingPaise), (0, 140000));
      final fy2 = viewLedger(lines, period: LedgerPeriod.fy('2027-28'));
      expect(fy2.lines.map((l) => l.date), ['2027-04-01', '2027-04-01']);
      expect((fy2.openingPaise, fy2.closingPaise), (140000, 155000));
      expect(fy2.totals, {LedgerType.bill: 25000, LedgerType.goodsReturn: -10000});
    });

    test('calendar year, custom range, type and bill-number filters', () {
      final cal = viewLedger(lines, period: LedgerPeriod.calendarYear(2027));
      expect((cal.openingPaise, cal.lines.length, cal.closingPaise), (100000, 3, 155000));
      final custom = viewLedger(lines, period: const LedgerPeriod('custom', from: '2027-03-31', to: '2027-03-31'));
      expect(custom.lines.single.bill!.id, 'b');
      final returnsOnly = viewLedger(lines, types: {LedgerType.goodsReturn});
      expect(returnsOnly.lines.single.amountPaise, -10000);
      expect(returnsOnly.closingPaise, 155000); // the balance ignores the type filter
      final billB = viewLedger(lines, billQuery: ' b ');
      expect(billB.lines.map((l) => l.type), [LedgerType.bill, LedgerType.goodsReturn]);
    });
  });
}
