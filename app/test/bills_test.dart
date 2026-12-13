import 'package:flutter_test/flutter_test.dart';
import 'package:vendor_ledger/features/bills/bill_model.dart';
import 'package:vendor_ledger/features/bills/entry_draft.dart';
import 'package:vendor_ledger/features/bills/ledger.dart';

EntryDraft bulk(List<DraftRow> rows) => EntryDraft(mode: EntryMode.bulk, entryDate: '2026-12-13', rows: rows);

Bill bill(String id, String party, int amount,
        {String date = '2026-12-01', String status = 'open', int paid = 0, DateTime? reversedAt, String? reason}) =>
    Bill(
      id: id,
      partyId: party,
      billNumber: id,
      description: '',
      billDate: date,
      originalPaise: amount,
      paidPaise: paid,
      remainingPaise: status == 'reversed' ? amount : amount - paid,
      status: status,
      createdBy: 'u1',
      reversedAt: reversedAt,
      reversalReason: reason,
    );

void main() {
  group('rowErrors: amounts (zero, negative, empty, decimals)', () {
    String? first(String amount) {
      final d = bulk([DraftRow(partyId: 'p1', amountText: amount)]);
      final e = rowErrors(d, d.rows.single);
      return e.isEmpty ? null : e.first;
    }

    test('valid amounts', () {
      expect(first('1500'), isNull);
      expect(first('1,12,000.50'), isNull);
      expect(first('0.01'), isNull);
    });
    test('refused amounts', () {
      expect(first(''), 'Amount required');
      expect(first('0'), 'Amount must be more than zero');
      expect(first('0.00'), 'Amount must be more than zero');
      expect(first('-50'), 'Amount must be more than zero');
      expect(first('10.555'), 'Use at most 2 digits after the point');
      expect(first('12a'), startsWith('Amount should be a number'));
      expect(first('1.2.3'), startsWith('Amount should be a number'));
    });
  });

  test('party required; switched-off party refused; party-first uses the draft party', () {
    final d = bulk([DraftRow(amountText: '10')]);
    expect(rowErrors(d, d.rows.single), contains('Choose a party'));
    final d2 = bulk([DraftRow(partyId: 'old', amountText: '10')]);
    expect(rowErrors(d2, d2.rows.single, activePartyIds: {'p1'}), contains('This party is switched off'));
    final d3 = EntryDraft(mode: EntryMode.party, entryDate: '2026-12-13', partyId: 'p1', rows: [DraftRow(amountText: '10')]);
    expect(rowErrors(d3, d3.rows.single), isEmpty);
  });

  test('a duplicate saved anyway needs a reason', () {
    final d = bulk([DraftRow(partyId: 'p1', amountText: '10', duplicateAck: true)]);
    expect(rowErrors(d, d.rows.single), contains('Write a short reason for saving the duplicate'));
    d.rows.single.duplicateReason = 'Two deliveries';
    expect(rowErrors(d, d.rows.single), isEmpty);
  });

  test('blank rows are ignored; totals count valid rows only', () {
    final d = bulk([
      DraftRow(partyId: 'p1', amountText: '1,000'),
      DraftRow(),
      DraftRow(partyId: 'p2', amountText: '250.50'),
      DraftRow(partyId: 'p3', amountText: 'x'),
    ]);
    expect(d.filledRows, hasLength(3));
    expect(d.totals, (2, 125050));
  });

  test('duplicates inside the draft (same party + bill number, any spacing/case)', () {
    final d = bulk([
      DraftRow(partyId: 'p1', billNumber: 'a 101', amountText: '1'),
      DraftRow(partyId: 'p2', billNumber: 'A 101', amountText: '1'),
      DraftRow(partyId: 'p1', billNumber: ' A  101 ', amountText: '1'),
      DraftRow(partyId: 'p1', billNumber: '', amountText: '1'),
      DraftRow(partyId: 'p1', billNumber: '', amountText: '1'),
    ]);
    expect(duplicatesInsideDraft(d), {d.rows[2].id: 1});
  });

  group('planChunks (rules read limit)', () {
    test('Scenario G: 30 rows over 15 parties fit one save', () {
      final d = bulk([for (var i = 0; i < 30; i++) DraftRow(partyId: 'p${i % 15}', amountText: '1')]);
      final chunks = planChunks(d, d.rows);
      expect(chunks, hasLength(1));
      expect(chunks.single, hasLength(30));
    });
    test('16+ distinct parties split; order kept; every row once', () {
      final d = bulk([for (var i = 0; i < 40; i++) DraftRow(partyId: 'p$i', amountText: '1')]);
      final chunks = planChunks(d, d.rows);
      expect(chunks.map((c) => c.length), [15, 15, 10]);
      expect([for (final c in chunks) ...c].map((r) => r.id), d.rows.map((r) => r.id));
      for (final c in chunks) {
        expect(c.map((r) => r.partyId).toSet().length, lessThanOrEqualTo(15));
      }
    });
    test('row cap', () {
      final d = bulk([for (var i = 0; i < 450; i++) DraftRow(partyId: 'p1', amountText: '1')]);
      expect(planChunks(d, d.rows).map((c) => c.length), [200, 200, 50]);
    });
  });

  test('draft survives a JSON round trip with the same bill ids', () {
    final d = EntryDraft(mode: EntryMode.party, entryDate: '2026-12-13', partyId: 'p1', partyName: 'ABC', note: 'n', rows: [
      DraftRow(billNumber: '7', amountText: '5', date: '2026-12-10', duplicateAck: true, duplicateReason: 'ok then'),
    ])
      ..sending = true;
    final back = EntryDraft.fromJson(d.toJson());
    expect(back.draftId, d.draftId);
    expect(back.rows.single.id, d.rows.single.id);
    expect(back.mode, EntryMode.party);
    expect(back.sending, isTrue);
    expect(back.dateOf(back.rows.single), '2026-12-10');
    expect(back.rows.single.duplicateReason, 'ok then');
  });

  group('dues and ledger', () {
    test('duesByParty: open bills only, biggest first, oldest date', () {
      final dues = duesByParty([
        bill('1', 'A', 50000, date: '2026-11-02'),
        bill('2', 'A', 20000, date: '2026-10-05'),
        bill('3', 'B', 90000),
        bill('4', 'B', 10000, status: 'reversed'),
        bill('5', 'C', 10000, status: 'settled', paid: 10000),
      ]);
      expect(dues.map((d) => (d.partyId, d.duePaise, d.openBills)), [('B', 90000, 1), ('A', 70000, 2)]);
      expect(dues[1].oldestDate, '2026-10-05');
    });

    test('ledger: reversal appears as a minus line on its own date; balance stays right', () {
      final lines = partyLedger([
        bill('101', 'A', 50000, date: '2026-11-01'),
        bill('102', 'A', 20000, date: '2026-11-05', status: 'reversed',
            reversedAt: DateTime.utc(2026, 11, 10, 6), reason: 'Entered twice'),
        bill('103', 'A', 10000, date: '2026-11-08'),
      ]);
      expect(lines.map((l) => (l.date, l.amountPaise, l.balancePaise)), [
        ('2026-11-01', 50000, 50000),
        ('2026-11-05', 20000, 70000),
        ('2026-11-08', 10000, 80000),
        ('2026-11-10', -20000, 60000),
      ]);
    });

    test('checkBills finds figures that do not add up', () {
      expect(checkBills([bill('1', 'A', 100), bill('2', 'A', 100, status: 'reversed', reason: 'x')]), isEmpty);
      final bad = Bill(
          id: 'x', partyId: 'A', billNumber: '9', description: '', billDate: '2026-12-01',
          originalPaise: 100, remainingPaise: 60, status: 'open', createdBy: 'u');
      expect(checkBills([bad]), hasLength(2)); // remaining mismatch + status should be partial
    });
  });

  test('dates: display and India day boundary', () {
    expect(formatBusinessDate('2026-12-13'), '13 Dec 2026');
    expect(formatBusinessDate('2026-12-03', withYear: false), '3 Dec');
    // 20:00 UTC on 31 Mar = 01:30 IST on 1 Apr: already the new financial-year day in India.
    expect(todayInIndia(DateTime.utc(2027, 3, 31, 20)), '2027-04-01');
    expect(startOfTodayInIndia(DateTime.utc(2026, 12, 13, 10)), DateTime.utc(2026, 12, 12, 18, 30));
  });
}
