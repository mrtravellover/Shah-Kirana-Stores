// Money and ledger math. Integer paise only; never double.
// Mirrors functions/src/domain/money.ts; both must pass shared/ledger-vectors.json.
// The server is the authority; this copy powers previews, validation and display.

/// Largest single amount accepted: ₹1,000 crore.
const int maxPaise = 1000000000000;

class MoneyException implements Exception {
  const MoneyException(this.code, [this.message]);

  /// One of: empty, invalid, too_many_decimals, too_large, invalid_date,
  /// over_settled, exceeds_remaining, not_integer.
  final String code;
  final String? message;

  @override
  String toString() => 'MoneyException($code${message == null ? '' : ': $message'})';
}

bool isValidPaise(int n) => n >= 0 && n <= maxPaise;

int _assertPaise(int n, [String label = 'amount']) {
  if (!isValidPaise(n)) {
    throw MoneyException('not_integer', '$label must be a whole number of paise');
  }
  return n;
}

final RegExp _amountRe = RegExp(r'^(\d*)(?:\.(\d*))?$');

/// Parse user-typed rupees ("1,12,000.50", "₹ 500") into paise without doubles.
int parseRupeesToPaise(String input) {
  var s = input.trim();
  if (s.startsWith('₹')) s = s.substring(1).trim();
  if (s.isEmpty) throw const MoneyException('empty');
  s = s.replaceAll(',', '');
  final m = _amountRe.firstMatch(s);
  if (m == null) throw const MoneyException('invalid');
  final whole = m.group(1) ?? '';
  final frac = m.group(2) ?? '';
  if (whole.isEmpty && frac.isEmpty) throw const MoneyException('invalid');
  if (frac.length > 2) throw const MoneyException('too_many_decimals');
  if (whole.replaceFirst(RegExp(r'^0+'), '').length > 11) {
    throw const MoneyException('too_large');
  }
  final paise = int.parse(whole.isEmpty ? '0' : whole) * 100 +
      int.parse('${frac}00'.substring(0, 2));
  if (paise > maxPaise) throw const MoneyException('too_large');
  return paise;
}

/// Like [parseRupeesToPaise] but returns null instead of throwing.
int? tryParseRupeesToPaise(String input) {
  try {
    return parseRupeesToPaise(input);
  } on MoneyException {
    return null;
  }
}

String _groupIndian(String digits) {
  if (digits.length <= 3) return digits;
  final last3 = digits.substring(digits.length - 3);
  var rest = digits.substring(0, digits.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '${parts.join(',')},$last3';
}

/// ₹1,12,000.00 ; negative → -₹500.00
String formatPaise(int paise) {
  final neg = paise < 0;
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final p = abs % 100;
  return '${neg ? '-' : ''}₹${_groupIndian('$rupees')}.${'$p'.padLeft(2, '0')}';
}

final RegExp _dateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Validates a business date string "YYYY-MM-DD" and returns (y, m, d).
(int, int, int) parseBusinessDate(String date) {
  final match = _dateRe.firstMatch(date);
  if (match == null) throw const MoneyException('invalid_date');
  final y = int.parse(match.group(1)!);
  final m = int.parse(match.group(2)!);
  final d = int.parse(match.group(3)!);
  if (m < 1 || m > 12 || d < 1) throw const MoneyException('invalid_date');
  final leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
  const dim = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  final max = m == 2 && leap ? 29 : dim[m - 1];
  if (d > max) throw const MoneyException('invalid_date');
  return (y, m, d);
}

/// Business date for a DateTime, as "YYYY-MM-DD" (uses the date parts as given).
String businessDate(DateTime dt) =>
    '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

/// Indian financial year label, e.g. "2026-27".
String financialYear(String date, {int startMonth = 4}) {
  final (y, m, _) = parseBusinessDate(date);
  final start = m >= startMonth ? y : y - 1;
  return '$start-${((start + 1) % 100).toString().padLeft(2, '0')}';
}

/// Suggested percentage discount rounded half-up to whole rupees. 1% = 100 basis points.
int suggestPercentDiscount(int amountPaise, int basisPoints) {
  _assertPaise(amountPaise);
  if (basisPoints < 0 || basisPoints > 10000) {
    throw const MoneyException('invalid', 'basis points must be 0..10000');
  }
  final num = BigInt.from(amountPaise) * BigInt.from(basisPoints);
  final rupees = (num + BigInt.from(500000)) ~/ BigInt.from(1000000);
  return (rupees * BigInt.from(100)).toInt();
}

int billRemaining({
  required int original,
  required int returned,
  required int discounted,
  required int credited,
  required int paid,
}) {
  for (final v in [original, returned, discounted, credited, paid]) {
    _assertPaise(v);
  }
  final r = original - returned - discounted - credited - paid;
  if (r < 0) throw const MoneyException('over_settled');
  return r;
}

enum BillStatus { open, partial, settled, reversed }

BillStatus billStatus(int original, int remaining, bool reversed) {
  if (reversed) return BillStatus.reversed;
  if (remaining < 0 || remaining > original) throw const MoneyException('invalid');
  if (remaining == 0) return BillStatus.settled;
  if (remaining == original) return BillStatus.open;
  return BillStatus.partial;
}

/// Split one combined discount across bills in proportion to their remaining amounts.
/// Whole rupees per bill; leftover goes to bills with the most spare capacity
/// (ties to the earliest bill). Never exceeds any bill's remaining amount.
List<int> splitDiscount(int totalPaise, List<int> remainings) {
  _assertPaise(totalPaise);
  for (final r in remainings) {
    _assertPaise(r);
  }
  final sum = remainings.fold<int>(0, (a, b) => a + b);
  if (totalPaise > sum) throw const MoneyException('exceeds_remaining');
  if (totalPaise == 0 || sum == 0) return List.filled(remainings.length, 0);
  final totalRupees = BigInt.from(totalPaise ~/ 100);
  final bigSum = BigInt.from(sum);
  final shares = [
    for (final r in remainings) (totalRupees * BigInt.from(r) ~/ bigSum).toInt() * 100,
  ];
  var leftover = totalPaise - shares.fold<int>(0, (a, b) => a + b);
  final order = List<int>.generate(remainings.length, (i) => i)
    ..sort((a, b) {
      final c = (remainings[b] - shares[b]).compareTo(remainings[a] - shares[a]);
      return c != 0 ? c : a.compareTo(b);
    });
  for (final i in order) {
    if (leftover == 0) break;
    final cap = remainings[i] - shares[i];
    final give = leftover < cap ? leftover : cap;
    shares[i] += give;
    leftover -= give;
  }
  return shares;
}

final RegExp _ws = RegExp(r'\s+');

/// Duplicate-detection key for a bill number: trimmed, single-spaced, upper-case.
String billNumberKey(String billNumber) => billNumber.trim().replaceAll(_ws, ' ').toUpperCase();

/// Matching key for party names: trimmed, single-spaced, lower-case.
String nameKey(String name) => name.trim().replaceAll(_ws, ' ').toLowerCase();
