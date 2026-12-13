import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendor_ledger/core/money/money.dart';

// Runs the same shared/ledger-vectors.json cases as functions/test/unit/money.test.ts.
void main() {
  final v = jsonDecode(File('../shared/ledger-vectors.json').readAsStringSync())
      as Map<String, dynamic>;
  List<Map<String, dynamic>> cases(String k) => (v[k] as List).cast<Map<String, dynamic>>();
  List<int> ints(dynamic l) => (l as List).cast<int>();

  void expectCode(Object? Function() fn, String code) {
    expect(fn, throwsA(isA<MoneyException>().having((e) => e.code, 'code', code)));
  }

  group('parse', () {
    for (final c in cases('parse')) {
      test(jsonEncode(c['in']), () {
        if (c['error'] != null) {
          expectCode(() => parseRupeesToPaise(c['in']), c['error']);
        } else {
          expect(parseRupeesToPaise(c['in']), c['out']);
        }
      });
    }
  });

  group('format', () {
    for (final c in cases('format')) {
      test('${c['paise']}', () => expect(formatPaise(c['paise']), c['out']));
    }
  });

  group('financialYear', () {
    for (final c in cases('financialYear')) {
      test(c['date'], () {
        if (c['error'] != null) {
          expectCode(() => financialYear(c['date']), c['error']);
        } else {
          expect(financialYear(c['date']), c['out']);
        }
      });
    }
  });

  group('suggestPercentDiscount', () {
    for (final c in cases('suggestPercentDiscount')) {
      test('${c['amountPaise']} @ ${c['basisPoints']}', () {
        expect(suggestPercentDiscount(c['amountPaise'], c['basisPoints']), c['out']);
      });
    }
  });

  group('billRemaining', () {
    for (final c in cases('billRemaining')) {
      test(jsonEncode(c), () {
        int f() => billRemaining(
              original: c['original'],
              returned: c['returned'],
              discounted: c['discounted'],
              credited: c['credited'],
              paid: c['paid'],
            );
        if (c['error'] != null) {
          expectCode(f, c['error']);
        } else {
          expect(f(), c['out']);
        }
      });
    }
  });

  group('billStatus', () {
    for (final c in cases('billStatus')) {
      test(jsonEncode(c), () {
        expect(billStatus(c['original'], c['remaining'], c['reversed']).name, c['out']);
      });
    }
  });

  group('splitDiscount', () {
    for (final c in cases('splitDiscount')) {
      test('${c['totalPaise']} over ${c['remainings']}', () {
        List<int> f() => splitDiscount(c['totalPaise'], ints(c['remainings']));
        if (c['error'] != null) {
          expectCode(f, c['error']);
        } else {
          final out = f();
          expect(out, ints(c['out']));
          expect(out.fold<int>(0, (a, b) => a + b), c['totalPaise']);
        }
      });
    }
  });

  group('keys', () {
    for (final c in cases('billNumberKey')) {
      test('bill ${jsonEncode(c['in'])}', () => expect(billNumberKey(c['in']), c['out']));
    }
    for (final c in cases('nameKey')) {
      test('name ${jsonEncode(c['in'])}', () => expect(nameKey(c['in']), c['out']));
    }
  });

  test('parse(format(x)) round-trips', () {
    for (final p in [0, 1, 99, 100, 4950050, 123456789012]) {
      expect(parseRupeesToPaise(formatPaise(p)), p);
    }
  });
}
