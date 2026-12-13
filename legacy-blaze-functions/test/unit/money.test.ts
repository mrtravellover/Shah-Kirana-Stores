import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import {
  billNumberKey,
  billRemaining,
  billStatus,
  financialYear,
  formatPaise,
  MoneyError,
  nameKey,
  parseRupeesToPaise,
  splitDiscount,
  suggestPercentDiscount,
} from "../../src/domain/money";

// eslint-disable-next-line @typescript-eslint/no-explicit-any
const V: any = JSON.parse(readFileSync(join(__dirname, "../../../shared/ledger-vectors.json"), "utf8"));

function expectCode(fn: () => unknown, code: string) {
  try {
    fn();
  } catch (e) {
    expect(e).toBeInstanceOf(MoneyError);
    expect((e as MoneyError).code).toBe(code);
    return;
  }
  throw new Error(`expected MoneyError ${code}`);
}

describe("shared vectors", () => {
  for (const c of V.parse) {
    it(`parse ${JSON.stringify(c.in)}`, () => {
      if (c.error) expectCode(() => parseRupeesToPaise(c.in), c.error);
      else expect(parseRupeesToPaise(c.in)).toBe(c.out);
    });
  }
  for (const c of V.format) {
    it(`format ${c.paise}`, () => expect(formatPaise(c.paise)).toBe(c.out));
  }
  for (const c of V.financialYear) {
    it(`fy ${c.date}`, () => {
      if (c.error) expectCode(() => financialYear(c.date), c.error);
      else expect(financialYear(c.date)).toBe(c.out);
    });
  }
  for (const c of V.suggestPercentDiscount) {
    it(`discount ${c.amountPaise} @ ${c.basisPoints}bp`, () =>
      expect(suggestPercentDiscount(c.amountPaise, c.basisPoints)).toBe(c.out));
  }
  for (const c of V.billRemaining) {
    it(`remaining ${JSON.stringify(c)}`, () => {
      const { original, returned, discounted, credited, paid } = c;
      const f = () => billRemaining({ original, returned, discounted, credited, paid });
      if (c.error) expectCode(f, c.error);
      else expect(f()).toBe(c.out);
    });
  }
  for (const c of V.billStatus) {
    it(`status ${JSON.stringify(c)}`, () => expect(billStatus(c.original, c.remaining, c.reversed)).toBe(c.out));
  }
  for (const c of V.splitDiscount) {
    it(`split ${c.totalPaise} over ${c.remainings}`, () => {
      const f = () => splitDiscount(c.totalPaise, c.remainings);
      if (c.error) expectCode(f, c.error);
      else {
        const out = f();
        expect(out).toEqual(c.out);
        expect(out.reduce((a: number, b: number) => a + b, 0)).toBe(c.totalPaise);
      }
    });
  }
  for (const c of V.billNumberKey) {
    it(`billKey ${JSON.stringify(c.in)}`, () => expect(billNumberKey(c.in)).toBe(c.out));
  }
  for (const c of V.nameKey) {
    it(`nameKey ${JSON.stringify(c.in)}`, () => expect(nameKey(c.in)).toBe(c.out));
  }
});

describe("properties", () => {
  it("split never exceeds any bill and always sums to the total", () => {
    let seed = 42;
    const rnd = (n: number) => (seed = (seed * 1103515245 + 12345) % 2147483648) % n;
    for (let t = 0; t < 2000; t++) {
      const rem = Array.from({ length: 1 + rnd(6) }, () => rnd(10_000_000));
      const sum = rem.reduce((a, b) => a + b, 0);
      const total = sum === 0 ? 0 : rnd(sum + 1);
      const out = splitDiscount(total, rem);
      expect(out.reduce((a, b) => a + b, 0)).toBe(total);
      out.forEach((s, i) => {
        expect(s).toBeGreaterThanOrEqual(0);
        expect(s).toBeLessThanOrEqual(rem[i]);
      });
    }
  });
  it("parse(format(x)) round-trips", () => {
    for (const p of [0, 1, 99, 100, 4950050, 123456789012]) {
      expect(parseRupeesToPaise(formatPaise(p))).toBe(p);
    }
  });
});
