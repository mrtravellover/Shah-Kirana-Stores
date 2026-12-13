# Legacy: Cloud Functions backend (Blaze plan only)

Not deployed. The owner chose the free Spark plan on 13 Dec 2026, so Firestore Security
Rules enforce every write instead (docs/ARCHITECTURE_PLAN.md, ADR-2R).

Kept for reference in case the project ever moves to Blaze. `src/domain/money.ts` is the
TypeScript twin of `app/lib/core/money/money.dart`; both pass `shared/ledger-vectors.json`.
Run `npm install` here before using it again.
