// Money and ledger math. Integer paise only; never floating point.
// Mirrored in app/lib/core/money/money.dart; both must pass shared/ledger-vectors.json.

/** Largest single amount accepted: ₹1,000 crore. */
export const MAX_PAISE = 1_000_000_000_000;

export type MoneyErrorCode =
  | "empty"
  | "invalid"
  | "too_many_decimals"
  | "too_large"
  | "invalid_date"
  | "over_settled"
  | "exceeds_remaining"
  | "not_integer";

export class MoneyError extends Error {
  constructor(public readonly code: MoneyErrorCode, message?: string) {
    super(message ?? code);
    this.name = "MoneyError";
  }
}

export function isValidPaise(n: unknown): n is number {
  return typeof n === "number" && Number.isSafeInteger(n) && n >= 0 && n <= MAX_PAISE;
}

export function assertPaise(n: unknown, label = "amount"): number {
  if (!isValidPaise(n)) throw new MoneyError("not_integer", `${label} must be a whole number of paise`);
  return n;
}

/**
 * Parse user-typed rupees ("1,12,000.50", "₹ 500", "49500.5") into paise without floats.
 * Returns 0 for "0"; callers decide whether zero is allowed.
 */
export function parseRupeesToPaise(input: string): number {
  let s = input.trim();
  if (s.startsWith("₹")) s = s.slice(1).trim();
  if (s.length === 0) throw new MoneyError("empty");
  s = s.replace(/,/g, "");
  const m = /^(\d*)(?:\.(\d*))?$/.exec(s);
  if (!m) throw new MoneyError("invalid");
  const whole = m[1] ?? "";
  const frac = m[2] ?? "";
  if (whole.length === 0 && frac.length === 0) throw new MoneyError("invalid");
  if (frac.length > 2) throw new MoneyError("too_many_decimals");
  if (whole.replace(/^0+/, "").length > 11) throw new MoneyError("too_large");
  const paise = Number(whole || "0") * 100 + Number((frac + "00").slice(0, 2));
  if (paise > MAX_PAISE) throw new MoneyError("too_large");
  return paise;
}

/** Indian digit grouping: 1,23,45,678 */
function groupIndian(digits: string): string {
  if (digits.length <= 3) return digits;
  const last3 = digits.slice(-3);
  let rest = digits.slice(0, -3);
  const parts: string[] = [];
  while (rest.length > 2) {
    parts.unshift(rest.slice(-2));
    rest = rest.slice(0, -2);
  }
  if (rest.length > 0) parts.unshift(rest);
  return `${parts.join(",")},${last3}`;
}

/** ₹1,12,000.00 ; negative → -₹500.00 */
export function formatPaise(paise: number): string {
  if (!Number.isSafeInteger(paise)) throw new MoneyError("not_integer");
  const neg = paise < 0;
  const abs = Math.abs(paise);
  const rupees = Math.floor(abs / 100);
  const p = abs % 100;
  return `${neg ? "-" : ""}₹${groupIndian(String(rupees))}.${String(p).padStart(2, "0")}`;
}

const DATE_RE = /^(\d{4})-(\d{2})-(\d{2})$/;

/** Validates a business date string "YYYY-MM-DD" (real calendar date). */
export function parseBusinessDate(date: string): { y: number; m: number; d: number } {
  const match = DATE_RE.exec(date);
  if (!match) throw new MoneyError("invalid_date");
  const y = Number(match[1]);
  const m = Number(match[2]);
  const d = Number(match[3]);
  if (m < 1 || m > 12 || d < 1) throw new MoneyError("invalid_date");
  const leap = (y % 4 === 0 && y % 100 !== 0) || y % 400 === 0;
  const dim = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1];
  if (d > dim) throw new MoneyError("invalid_date");
  return { y, m, d };
}

/** Indian financial year label, e.g. "2026-27" (1 April to 31 March by default). */
export function financialYear(date: string, startMonth = 4): string {
  const { y, m } = parseBusinessDate(date);
  const start = m >= startMonth ? y : y - 1;
  return `${start}-${String((start + 1) % 100).padStart(2, "0")}`;
}

/** Suggested percentage cash discount, rounded half-up to whole rupees. bp = basis points (1% = 100). */
export function suggestPercentDiscount(amountPaise: number, basisPoints: number): number {
  assertPaise(amountPaise);
  if (!Number.isSafeInteger(basisPoints) || basisPoints < 0 || basisPoints > 10000) {
    throw new MoneyError("invalid", "basis points must be 0..10000");
  }
  // rupees = amountPaise * bp / 10000 / 100, rounded half up; BigInt avoids overflow.
  const num = BigInt(amountPaise) * BigInt(basisPoints);
  const rupees = (num + 500_000n) / 1_000_000n;
  return Number(rupees * 100n);
}

export function billRemaining(a: {
  original: number;
  returned: number;
  discounted: number;
  credited: number;
  paid: number;
}): number {
  for (const [k, v] of Object.entries(a)) assertPaise(v, k);
  const r = a.original - a.returned - a.discounted - a.credited - a.paid;
  if (r < 0) throw new MoneyError("over_settled");
  return r;
}

export type BillStatus = "open" | "partial" | "settled" | "reversed";

export function billStatus(original: number, remaining: number, reversed: boolean): BillStatus {
  if (reversed) return "reversed";
  if (remaining < 0 || remaining > original) throw new MoneyError("invalid");
  if (remaining === 0) return "settled";
  if (remaining === original) return "open";
  return "partial";
}

/**
 * Split one combined discount across bills in proportion to their remaining amounts.
 * Whole rupees per bill; leftover (rupees and paise) goes to bills with the most spare
 * capacity, ties to the earliest bill. Never exceeds any bill's remaining amount.
 */
export function splitDiscount(totalPaise: number, remainings: number[]): number[] {
  assertPaise(totalPaise);
  remainings.forEach((r) => assertPaise(r));
  const sum = remainings.reduce((a, b) => a + b, 0);
  if (totalPaise > sum) throw new MoneyError("exceeds_remaining");
  if (totalPaise === 0 || sum === 0) return remainings.map(() => 0);
  const totalRupees = BigInt(Math.floor(totalPaise / 100));
  const bigSum = BigInt(sum);
  const shares = remainings.map((r) => Number((totalRupees * BigInt(r)) / bigSum) * 100);
  let leftover = totalPaise - shares.reduce((a, b) => a + b, 0);
  const order = remainings
    .map((r, i) => ({ i, cap: r - shares[i] }))
    .sort((a, b) => b.cap - a.cap || a.i - b.i);
  for (const { i, cap } of order) {
    if (leftover === 0) break;
    const give = Math.min(leftover, cap);
    shares[i] += give;
    leftover -= give;
  }
  return shares;
}

/** Key for duplicate bill-number detection: trimmed, single-spaced, upper-case. */
export function billNumberKey(billNumber: string): string {
  return billNumber.trim().replace(/\s+/g, " ").toUpperCase();
}

/** Key for party-name matching: trimmed, single-spaced, lower-case. */
export function nameKey(name: string): string {
  return name.trim().replace(/\s+/g, " ").toLowerCase();
}
