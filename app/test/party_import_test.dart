import 'package:flutter_test/flutter_test.dart';
import 'package:vendor_ledger/core/routing/route_decision.dart';
import 'package:vendor_ledger/core/session/session.dart';
import 'package:vendor_ledger/features/parties/party_import.dart';
import 'package:vendor_ledger/features/parties/party_model.dart';

void main() {
  // Same layout as the shop's sheet; values are made up.
  const header = ['S.NO', 'NAME OF PARTY & CITY', 'ACCOUNT NO.', 'IFSC', 'BANK', 'GST NO.'];

  group('planPartyImport', () {
    test('splits "NAME - CITY", cleans codes, keeps leading zeros', () {
      final plan = planPartyImport([
        header,
        ['1', 'TEST STORES - RATLAM', '012345678901', ' sbin0000123 ', 'SBI', '23abcde1234f1z5'],
      ], {});
      final r = plan.rows.single;
      expect(r.name, 'TEST STORES');
      expect(r.city, 'RATLAM');
      expect(r.bank.accountNumber, '012345678901');
      expect(r.bank.ifsc, 'SBIN0000123');
      expect(r.bank.bankName, 'SBI');
      expect(r.gstin, '23ABCDE1234F1Z5');
      expect(r.canImport, isTrue);
      expect(r.rowNumber, 2);
    });

    test('names without a city stay whole; blank cells are fine', () {
      final plan = planPartyImport([
        header,
        ['2', 'SAMPLE AGRO PROTEINS', '', '', '', ''],
      ], {});
      expect(plan.rows.single.name, 'SAMPLE AGRO PROTEINS');
      expect(plan.rows.single.city, '');
      expect(plan.ready, hasLength(1));
    });

    test('numbers stored by Excel as 3.6547218986E10 become digits', () {
      final plan = planPartyImport([
        header,
        ['3', 'NUMERIC ACCOUNT', '3.6547218986E10', 'SBIN0000123', 'SBI', ''],
        ['4', 'FLOAT ACCOUNT', '36547218986.0', 'SBIN0000123', 'SBI', ''],
      ], {});
      expect(plan.rows[0].bank.accountNumber, '36547218986');
      expect(plan.rows[1].bank.accountNumber, '36547218986');
    });

    test('bad GST / IFSC / account rows are flagged, not imported', () {
      final plan = planPartyImport([
        header,
        ['5', 'BAD GST', '', '', '', '23ABCDE1234F1Z55'],
        ['6', 'BAD IFSC', '1234567', 'SBI123', 'SBI', ''],
        ['7', 'BAD ACCOUNT', '12AB', 'SBIN0000123', 'SBI', ''],
        ['8', 'GOOD ONE', '', '', '', ''],
      ], {});
      expect(plan.withProblems.map((r) => r.name), ['BAD IFSC', 'BAD ACCOUNT']);
      expect(plan.ready.map((r) => r.name), ['BAD GST', 'GOOD ONE']);
      // A wrong GST does not block the party: it is added with GST blank, and flagged.
      expect(plan.withWarnings.single.gstin, '');
      expect(plan.withWarnings.single.warnings.single, contains('16 characters'));
    });

    test('duplicates (already saved or repeated in file) are skipped', () {
      final plan = planPartyImport([
        header,
        ['1', 'OLD PARTY - INDORE', '', '', '', ''],
        ['2', 'NEW PARTY', '', '', '', ''],
        ['3', 'new party', '', '', '', ''],
      ], {'old party'});
      expect(plan.duplicates.map((r) => r.rowNumber), [2, 4]);
      expect(plan.ready.map((r) => r.name), ['NEW PARTY']);
    });

    test('rows with only a serial number are ignored; missing name column is reported', () {
      expect(planPartyImport([header, ['9', '', '', '', '', '']], {}).rows, isEmpty);
      expect(planPartyImport([
        ['A', 'B'],
        ['1', '2'],
      ], {}).missingColumns, ['party name']);
    });

    test('a separate CITY column is used as-is', () {
      final plan = planPartyImport([
        ['PARTY NAME', 'CITY', 'GST'],
        ['HYPHEN - NAME CO', 'UJJAIN', ''],
      ], {});
      expect(plan.rows.single.name, 'HYPHEN - NAME CO');
      expect(plan.rows.single.city, 'UJJAIN');
    });
  });

  group('PartyRules', () {
    test('match the server rules', () {
      expect(PartyRules.gstError('23ABCDE1234F1Z5'), isNull);
      expect(PartyRules.gstError('23ABCDE1234F1Z'), isNotNull);
      expect(PartyRules.ifscError('BARB0RATLAM'), isNull);
      expect(PartyRules.ifscError('BARB1RATLAM'), isNotNull);
      expect(PartyRules.accountError('05040400000026'), isNull);
      expect(PartyRules.accountError('12345'), isNotNull);
      expect(PartyRules.nameError('A'), isNotNull);
    });
  });

  group('party routes', () {
    test('import screen is owner-only; others go back to Parties', () {
      expect(decideRedirect(SessionKind.ready, isOwner: false, location: Routes.partyImport), Routes.parties);
      expect(decideRedirect(SessionKind.ready, isOwner: true, location: Routes.partyImport), isNull);
      expect(decideRedirect(SessionKind.ready, isOwner: false, location: Routes.partyNew), isNull);
      expect(decideRedirect(SessionKind.ready, isOwner: false, location: Routes.party('x')), isNull);
    });
  });
}
