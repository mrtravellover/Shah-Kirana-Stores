# Vendor Ledger & Payment Manager: Architecture and Build Plan

Status: **Draft for approval.** No app code has been written yet.
Source: `vendor_ledger_claude_handoff.md` (PRD v1.0, 13 Dec 2026).
Date: 13 Dec 2026.

This document is the "first response" the PRD (section 16) asks for:

1. Stack and architecture decisions (ADR)
2. Firestore collections and indexes
3. Security rules and role matrix
4. Financial ledger model with worked examples
5. Screen-by-screen UX plan
6. Open decisions
7. Phased build plan with test strategy

---

## 0. What I found on this machine

| Item | State | Impact |
|---|---|---|
| `E:\New Project` | Unrelated Android projects (HomeTalk, Shah Jewellers app and others). | The new app lives in its own folder, `E:\New Project\vendor-ledger\`. Nothing existing is touched. |
| Flutter / Dart SDK | **Not installed.** | Needs to be installed before Milestone 1 UI work. |
| Android Studio + JDK (`jbr`) | Installed. `java` is not on PATH. | Use `JAVA_HOME=C:\Program Files\Android\Android Studio\jbr` for Gradle and the Firebase emulators. |
| Node.js | v24.22.1 | Fine for Cloud Functions (deployed runtime: Node 22). |
| Firebase CLI | 15.26.0 | Fine for the emulators and deploys. |
| git | Not on PATH. | Recommend installing Git for Windows so the project has version control from day one. |
| Android emulator | None installed. | Device testing happens on your phone and your father's phone, as with previous apps. |
| Firebase project | None created for this app. | Development runs fully on the **Firebase Emulator Suite** until you create real projects. I will not write fake config. |

---

## 1. Architecture decision record

### ADR-1: Flutter, Android-first

**Decision:** Flutter (stable channel), Dart 3, Material 3.

**Why:** single codebase, good form and list performance on low-end Android phones, first-party FlutterFire plugins, mature PDF (`pdf` + `printing`) and share (`share_plus`) packages. This is the PRD's recommendation and nothing here argues against it.

Key packages:

| Concern | Package |
|---|---|
| State management | `flutter_riverpod` |
| Navigation | `go_router` (bottom navigation with five tabs) |
| Firebase | `firebase_core`, `firebase_auth`, `cloud_firestore`, `cloud_functions`, `firebase_app_check`, `firebase_crashlytics` |
| Local drafts | `shared_preferences`, holding draft JSON on the device only |
| Money and date formatting | `intl` (`en_IN` grouping: ₹1,12,000.00) |
| Localisation | Flutter `gen-l10n` ARB files: English now, Hindi later |
| PDF and sharing | `pdf`, `printing`, `share_plus` (Android share sheet) |
| Connectivity banner | `connectivity_plus`, used for the banner only; the real check is whether the server call succeeds |

### ADR-2R (13 Dec 2026, replaces ADR-2): free Spark plan; Security Rules enforce every write

**Decision (owner's choice):** stay on the free **Spark** plan, with no Cloud Functions. The app writes to Firestore directly, using **batched writes and transactions**. **Firestore Security Rules are the backend**: every write is rejected unless the rules can prove it is allowed and consistent.

How the guarantees from ADR-2 are kept:

| Guarantee | How the rules enforce it on Spark |
|---|---|
| Role and permission checks happen on the backend | Every write rule reads the caller's own member document (active, role, permission flags). A role claimed by the app is never trusted. |
| No silent overwrite, no deletes | Posted records are **create-only**; `delete` is always denied. Later changes are limited to named status/link fields (`affectedKeys().hasOnly([...])`), with fixed allowed transitions (e.g. `prepared → confirmed`). |
| Complete audit log | Every write must carry a `lastAuditId`, and `existsAfter()` checks that an audit entry with the same id, the same actor and the same entity is written **in the same batch**. A write without its audit entry fails. Audit entries are create-only, stamped with `request.time` and the caller's uid. |
| Idempotency | Every record id is generated once by the app (UUID). A retry of a create finds the document already there; the rules treat that as an update and refuse it, and the app treats "already exists" as "already saved". The offline write queue reuses the same ids. |
| No over-settlement | Each bill carries `returnedPaise / discountedPaise / creditedPaise / paidPaise / remainingPaise`. A bill update must: (a) keep `remaining == original − returned − discounted − credited − paid` and `remaining ≥ 0`; (b) name the event documents that caused the change (`lastEventIds`); (c) change each total by **exactly** the amount of those events, which `getAfter()` checks are created in the same batch for the same bill and party. The event documents' rules check the reverse link, so neither half can be written alone. |
| Allocations equal the amount paid | The payment document stores `allocationIds` and `amountPaise`. Its confirm rule checks the sum of the listed allocations (`getAfter()` on each) equals the amount. |
| Fresh sign-in for sensitive actions | The rules check `request.auth.token.auth_time` is under 5 minutes old (turning off a member's access). |

**Rules limits and how the app stays inside them.** A batch may read at most 20 other documents in its rules. So:
- the confirmation of one payment is capped at **8 bills** (larger payments are split into several payments to the same party);
- bulk entry saves in **chunks of up to 15 parties**. Chunks are safe to retry because every bill id is fixed.

**What is weaker than with Cloud Functions:**
- Rules can only check what fits in their own language. Business logic such as "which bills to settle" runs in the app. The rules still guarantee the result is arithmetically consistent, allowed for that user, and audited.
- There is no server code to "recompute everything": the data health check runs in the owner's app.
- There are no scheduled backups. Backups are the owner's manual JSON/CSV export, plus an optional local backup script that can run on the home NUC.
- Disabling a member blocks all their reads and writes at once (the rules check `active` on every request). Their signed-in session is not revoked, but it can no longer do anything.

**Cost:** ₹0 on Spark. The free quota is 50,000 reads and 20,000 writes a day, far more than this business uses.

---

### ADR-2 (superseded by ADR-2R): every financial write goes through Cloud Functions; clients only read

**Original decision:** the app **reads** Firestore directly (fast, works offline from cache) but **never writes** financial data directly. Every create, post, confirm, reverse or correct action calls an HTTPS **callable Cloud Function** (2nd gen, region `asia-south1` Mumbai). Each function:

1. checks the caller's active membership, role and permission flags in Firestore, never a role sent by the client;
2. validates every amount, link and limit;
3. writes the source records, the derived summary fields, the ledger entries and the audit log in **one Firestore transaction**;
4. is **idempotent**: it uses client-generated IDs, so a retry returns the earlier result and never writes twice.

Firestore Security Rules then deny all client writes to business data. That turns "enforce roles on the backend" and "no silent overwrite" from a hope into a guarantee.

This needed the Blaze plan. The owner chose to stay on the free plan, so ADR-2R replaces it. The functions-based sections below (§3.1 "callable function" names, `reconcileBusiness`) now mean "the app's write for that action, validated by rules" and "the owner's in-app data health check".

### ADR-3: Integer paise everywhere, and business dates stored as strings

- All amounts are `int` paise in Dart and integer `number` in TypeScript, with `Number.isSafeInteger` checks (safe to ₹90 trillion). No `double` anywhere in the money path. User input is parsed from text (`"49,500.50"` → `4950050`) without going through floats.
- **Business dates** (bill date, return date, payment date) are stored as `"YYYY-MM-DD"` strings in Asia/Kolkata. This avoids midnight and time-zone bugs at the 31 March / 1 April year boundary. **Audit times** (`createdAt`, `confirmedAt`) are server timestamps.
- Each financial record stores `fy: "2026-27"`, derived on the server from the business date, so year filters are simple queries.

### ADR-4: Source records are the truth; summaries are derived and can be rebuilt

- The source of truth is: bills, purchase returns, discounts, credits, payments with `status == confirmed`, and payment allocations.
- For speed, functions keep **summary fields** inside the same transaction:
  - on each bill: `returnedPaise`, `discountedPaise`, `creditedPaise`, `paidPaise`, `remainingPaise`, `status`;
  - on each party: `outstandingPaise`, `openBillCount`, `oldestOpenBillDate`.
- An owner-only **`reconcileBusiness`** function rebuilds every summary from the source records and reports any mismatch. It runs in tests after every scenario, and can run on a schedule in production.
- A unified, append-only **`ledgerEntries`** collection holds one row per financial event (bill +, return −, discount −, credit −, payment −, reversal ±). It is written in the same transaction as the source record. It exists so a party statement with a running balance is **one query** instead of a merge of five collections. It is derived data, and the reconcile function checks it as well.

### ADR-5: Immutable posted records

Posted financial records are never edited and never deleted. Corrections work like this:

- **Reverse:** the record's `status` becomes `reversed`, with `reversedAt`, `reversedBy` and `reversalReason`. A compensating ledger entry is written. The original values stay untouched.
- **Correct:** reverse the original, then create a replacement linked both ways (`replacesId` and `replacedById`).

Only status and link fields ever change on a posted record, and only through functions, with a before/after audit log entry.

### ADR-6: Offline behaviour

- Firestore offline persistence is on, so lists, ledgers and dues stay readable without a network.
- **Bulk entry drafts** live on the device and survive the app being backgrounded or killed.
- **Save All** calls `saveEntryBatch` with a client-generated `entryBatchId` and per-row `billId`s, created once when the draft is created. If the phone is offline, the batch goes into a local **outbox** shown as "Waiting to sync", and is retried automatically when the network returns. The same IDs are reused, so a retry can never create duplicate bills.
- A batch is shown as **"Saved ✓"** only after the server replies.
- **Payment confirmation needs a connection.** The button is disabled offline, and because a callable function cannot succeed offline, the server enforces this as well.

### ADR-7: Repository layout

```text
vendor-ledger/
  app/                      Flutter app
    lib/
      core/money/           paise parsing/formatting, ledger math (pure Dart)
      core/firebase/        init, emulator wiring, function client
      features/{auth,home,entry,dues,parties,payments,statements,more}/
    test/                   unit and widget tests
  functions/                Cloud Functions (TypeScript, Node 22)
    src/domain/             pure ledger math, mirrors core/money
    src/handlers/           one file per callable function
    test/                   unit tests and emulator integration tests (scenarios A–G)
  rules-tests/              Firestore rules tests (@firebase/rules-unit-testing)
  shared/ledger-vectors.json  test cases that both the Dart and TypeScript suites must pass
  firestore.rules
  firestore.indexes.json
  firebase.json
  .firebaserc.example       placeholder project IDs, no secrets
  docs/                     this plan, setup, release checklist
```

The ledger math exists in two languages: Dart for display and previews, TypeScript as the authority. `shared/ledger-vectors.json` keeps the two from drifting apart, because both test suites must pass the same cases.

---

## 2. Firestore schema

All business data lives under `/businesses/{businessId}/…` (one workspace per business). The schema follows PRD §9.1, with the additions marked **(+)**.

### 2.1 Identity and membership

```text
/users/{uid}
  displayName, email, phone?, createdAt, disabled

/businesses/{businessId}
  name, currency:"INR", timezone:"Asia/Kolkata", financialYearStartMonth:4,
  status, createdAt, createdBy

/businesses/{b}/members/{uid}
  uid (+, needed for the collection-group query "my businesses")
  role: "owner" | "entry_operator" | "viewer"
  active: bool
  permissions (+): {
    canConfirmPayments: bool   // default false for entry_operator
    canRecordReturns:   bool   // default true for entry_operator (Q3)
    canRecordDiscounts: bool   // default false for entry_operator
    canQuickAddParty:   bool   // default true
  }
  displayName, invitedAt, joinedAt, invitedBy

/businesses/{b}/invites/{inviteId}            (+)
  email (normalised), role, permissions, status:"pending"|"accepted"|"revoked",
  createdAt, createdBy, acceptedBy?, acceptedAt?
```

### 2.2 Parties

```text
/businesses/{b}/parties/{partyId}
  name, normalizedName, shortName?, phone?, address?, notes?
  cashDiscountEnabled, defaultCashDiscountType:"percentage"|"fixed"|null,
  defaultCashDiscountValue (basis points for %, paise for fixed), cashDiscountNote?
  active
  // summaries, written only by functions (+):
  outstandingPaise, openBillCount, oldestOpenBillDate?, lastActivityAt
  createdAt, createdBy, updatedAt, updatedBy

/businesses/{b}/parties/{partyId}/private/bank      (+, owner-only read; only if Q6 = yes)
  accountName, accountNumberMasked, ifsc, bankName, note
```

Percentages are stored in **basis points** (1.5% = 150) so that percentage discounts are integer math too.

### 2.3 Bills and entry batches

```text
/businesses/{b}/bills/{billId}               // billId = client UUID, idempotent
  partyId, billNumber (as typed), billNumberKey (+, trimmed + upper-cased, for duplicate checks)
  description, billDate "YYYY-MM-DD", fy
  originalAmountPaise
  kind (+): "purchase" | "opening"           // see §4.8
  entryBatchId, source:"manual"
  duplicateWarningAcknowledged, duplicateReason?
  // summaries (+), written only by functions:
  returnedPaise, discountedPaise, creditedPaise, paidPaise, remainingPaise
  status: "open" | "partial" | "settled" | "reversed"
  pendingPaymentIds (+): [paymentId]        // prepared payments that include this bill (warning only)
  replacesBillId?, replacedByBillId?, reversedAt?, reversedBy?, reversalReason?
  createdAt, createdBy

/businesses/{b}/entryBatches/{entryBatchId}  // entryBatchId = client UUID = idempotency key
  entryDate, note?, rowCount, totalAmountPaise, billIds[], status:"committed"
  createdAt, createdBy
```

### 2.4 Adjustments

```text
/businesses/{b}/purchaseReturns/{returnId}
  partyId, billId, returnDate, fy, amountPaise, description, referenceNumber?
  status:"posted"|"reversed", createdAt, createdBy, reversal fields

/businesses/{b}/discounts/{discountId}       // created only when a payment is confirmed
  partyId, billId, paymentId (+), date, fy, amountPaise
  discountType:"cash_discount", basis (+):"party_default"|"manual", note
  status:"posted"|"reversed", createdAt, createdBy, approvedBy

/businesses/{b}/credits/{creditId}           (+)  "Other adjustment" from PRD §5.9
  partyId, billId?, date, fy, amountPaise, reason (required), referenceNumber?
  status, createdAt, createdBy, approvedBy

/businesses/{b}/openingBalances/{partyId}    // at most one per party
  partyId, amountPaise, asOfDate, note, billId (the "opening" bill it created), createdAt, createdBy
```

### 2.5 Payments

```text
/businesses/{b}/paymentBatches/{batchId}
  paymentMethod, bankAccountLabel?, notes?
  paymentIds[], expectedTotalPaise, confirmedTotalPaise, discountTotalPaise
  counts (+): {prepared, confirmed, failed, cancelled}
  status: "draft"|"ready"|"partially_confirmed"|"confirmed"|"completed_with_failures"|"failed"|"cancelled"
  createdAt, createdBy

/businesses/{b}/payments/{paymentId}         // one per party per batch
  partyId, batchId, method, status:"prepared"|"confirmed"|"failed"|"cancelled"|"reversed"
  plan (+): [{billId, paymentPaise, discountPaise, discountBasis}]   // capped at 50 bills
  expectedAmountPaise                        // sum(plan.paymentPaise)
  amountPaise?                               // actual amount, set at confirmation
  paymentDate?, utrReference?, note?, failureReason?
  confirmedAt?, confirmedBy?, idempotencyKey?
  createdAt, createdBy, reversal fields

/businesses/{b}/paymentAllocations/{allocationId}   // created only at confirmation
  paymentId, billId, partyId, amountPaise, date, fy
  status:"posted"|"reversed", createdAt, createdBy
```

A **draft** batch exists only on the device. The server sees a batch once it is prepared ("Ready to transfer").

### 2.6 Ledger projection and audit

```text
/businesses/{b}/ledgerEntries/{entryId}      (+)
  partyId, billId?, date, fy, seq (createdAt order for the same date)
  type: "bill"|"opening"|"return"|"discount"|"credit"|"payment"|"reversal"
  amountPaise (signed: + increases payable, − decreases it)
  sourceCollection, sourceId, reversesEntryId?
  billNumber?, description? (copied so a statement needs no joins)
  createdAt, createdBy

/businesses/{b}/auditLogs/{auditId}
  actorUid, action, entityType, entityId, before?, after?, reason?, requestId, createdAt
```

### 2.7 Composite indexes (`firestore.indexes.json`)

| Collection | Fields | Used by |
|---|---|---|
| bills | partyId ↑, status ↑, billDate ↑ | open bills for a party (Dues → Party) |
| bills | partyId ↑, billNumberKey ↑ | duplicate bill number check |
| bills | status ↑, billDate ↑ | all open bills, oldest first |
| bills | billNumberKey ↑, billDate ↓ | global search by bill number |
| bills | entryBatchId ↑ | "review this batch" after saving |
| ledgerEntries | partyId ↑, date ↑, seq ↑ | party ledger and statement |
| ledgerEntries | partyId ↑, fy ↑, date ↑, seq ↑ | year-wise statement |
| ledgerEntries | type ↑, date ↓ | reports (returns, discounts, payments by date) |
| payments | batchId ↑, partyId ↑ | batch detail |
| payments | status ↑, createdAt ↓ | "awaiting confirmation" on Home |
| payments | partyId ↑, status ↑, paymentDate ↓ | party payment history |
| payments | utrReference ↑ | search by UTR |
| parties | active ↑, outstandingPaise ↓ | Dues list sorted by amount |
| auditLogs | entityType ↑, entityId ↑, createdAt ↓ | history of one record |
| auditLogs | actorUid ↑, createdAt ↓ | activity by user |
| members (collection group) | uid ↑, active ↑ | "my businesses" at sign-in |

**Search:** party names are searched on the device; the list is small and cached, and partial spelling works with a contains/word-prefix match. Bill numbers use the `billNumberKey` index. Descriptions are searched within the loaded party or date range on the device. Firestore has no full-text search, and at this volume it isn't worth adding a search service.

---

## 3. Security

### 3.1 Role matrix

Defaults: ✅ allowed · ❌ denied · ⚙️ controlled by a per-member permission flag that the owner can switch on or off.

| Action (callable function) | Owner (son) | Entry operator (father) | Viewer (future accountant) |
|---|---|---|---|
| Read parties, bills, ledgers, dues, batches | ✅ | ✅ | ✅ |
| Read audit logs | ✅ | ❌ | ❌ |
| Read party bank details | ✅ | ❌ | ❌ |
| `createBusiness` (caller becomes owner) | any signed-in user | n/a | n/a |
| `inviteMember`, `setMemberActive`, `setMemberPermissions` | ✅ (fresh sign-in needed to disable a user) | ❌ | ❌ |
| `acceptInvite` | invited email only | invited email only | invited email only |
| `upsertParty`, `archiveParty` | ✅ | quick-add only ⚙️ (`canQuickAddParty`, default on) | ❌ |
| `saveEntryBatch` (bulk and party-first entry) | ✅ | ✅ | ❌ |
| `correctBill` / `reverseBill` | ✅ any bill | ✅ own bills that have **nothing** posted against them; otherwise creates a correction request for the owner | ❌ |
| `recordReturn`, `reverseReturn` | ✅ | ⚙️ (`canRecordReturns`, default **on**, Q3) | ❌ |
| `recordCredit` (other adjustment, reason required) | ✅ | ❌ | ❌ |
| Discounts (posted inside `confirmPayment`) | ✅ | ⚙️ (`canRecordDiscounts`, default off) | ❌ |
| `preparePaymentBatch`, `updatePreparedPayment`, `cancelPayment` | ✅ | ❌ | ❌ |
| `confirmPayment`, `markPaymentFailed` | ✅ | ⚙️ (`canConfirmPayments`, default **off**) | ❌ |
| `reversePayment` (bank bounced a confirmed payment) | ✅ | ❌ | ❌ |
| `setOpeningBalance` | ✅ | ❌ | ❌ |
| `reconcileBusiness`, `exportBackup`, CSV export | ✅ | ❌ | ❌ |

Every function also checks that the caller's member document exists, is `active`, and that the user is not disabled. Disabling a user does three things in one function: it sets `member.active = false`, disables the account in Firebase Auth, and revokes refresh tokens. Rules then block that user's reads immediately, and their sessions on other devices end within the one-hour token lifetime.

### 3.2 Firestore Security Rules (draft)

```js
rules_version = '2';
service cloud.firestore {
  match /databases/{db}/documents {

    function signedIn() { return request.auth != null; }
    function memberPath(b) { return /databases/$(db)/documents/businesses/$(b)/members/$(request.auth.uid); }
    function isActiveMember(b) {
      return signedIn() && exists(memberPath(b)) && get(memberPath(b)).data.active == true;
    }
    function isOwner(b) { return isActiveMember(b) && get(memberPath(b)).data.role == 'owner'; }

    // Each user can read their own profile. Writes go through functions.
    match /users/{uid} {
      allow read: if signedIn() && request.auth.uid == uid;
      allow write: if false;
    }

    // "Which businesses am I in?" (collection-group query on members, filtered to own uid)
    match /{path=**}/members/{memberUid} {
      allow read: if signedIn() && resource.data.uid == request.auth.uid;
    }

    match /businesses/{b} {
      allow read: if isActiveMember(b);
      allow write: if false;

      match /members/{uid}           { allow read: if isActiveMember(b); allow write: if false; }
      match /invites/{id}            { allow read: if isOwner(b);        allow write: if false; }
      match /auditLogs/{id}          { allow read: if isOwner(b);        allow write: if false; }
      match /parties/{p}/private/{d} { allow read: if isOwner(b);        allow write: if false; }

      match /{coll}/{id} {
        allow read: if isActiveMember(b) && coll in [
          'parties','bills','entryBatches','purchaseReturns','discounts','credits',
          'payments','paymentAllocations','paymentBatches','ledgerEntries','openingBalances'
        ];
        allow write: if false;          // every write goes through Cloud Functions
      }
    }
  }
}
```

Anything not matched is denied by default. Rules tests cover:

- a signed-out user;
- a member of business A reading business B;
- an inactive member;
- a viewer;
- the entry operator reading audit logs or bank details;
- any client write to any financial collection.

### 3.3 Other security measures

- **App Check:** Play Integrity in production, debug provider in development. Callable functions use `enforceAppCheck: true` in production.
- **No secrets in the app.** The Firebase client config is not a secret, but it goes into files generated per environment (`firebase_options_dev.dart`, `firebase_options_prod.dart`) by `flutterfire configure`. No service-account keys anywhere in the repository.
- **Sign-in method:** email and password. An invited user signs up with the exact email the owner invited, and `acceptInvite` checks `request.auth.token.email` and that the email is verified.
- **Fresh sign-in for sensitive actions:** the client asks for the password again, and the server checks that `auth_time` is less than 5 minutes old for disabling users, changing roles and transferring ownership.
- **Never stored:** banking passwords, PINs, OTPs, CVVs or card data. Bank details (if Q6 = yes) are stored with the account number **masked** to the last 4 digits by default.
- **Workspace name:** the business name is always shown in the top bar.

---

## 4. Financial ledger model

### 4.1 Signs and formula

| Event | Effect on payable | Ledger sign |
|---|---|---|
| Purchase bill / opening balance | increases | + |
| Goods returned | decreases | − |
| Cash discount (posted at payment confirmation) | decreases | − |
| Other credit (with reason) | decreases | − |
| Confirmed payment allocation | decreases | − |
| Prepared, failed or cancelled payment | **no effect** | none |
| Reversal of any of the above | the exact opposite of the original | ∓ |

```text
bill.remainingPaise = originalAmountPaise
                    − Σ posted returns on this bill
                    − Σ posted discounts on this bill
                    − Σ posted credits on this bill
                    − Σ posted allocations of CONFIRMED payments on this bill

status = reversed  if the bill is reversed
       = settled   if remaining == 0
       = partial   if 0 < remaining < original
       = open      if remaining == original

party.outstandingPaise = Σ remainingPaise of its non-reversed bills
                         (− unallocated credits, once advances exist; see §4.9)
```

### 4.2 Server-side limits that are never broken

Every adjustment or allocation function checks these inside the transaction, using fresh reads:

1. Every amount is a positive safe integer of paise.
2. The bill belongs to the same business **and** the same party as the return, discount, credit or payment.
3. The bill is not reversed.
4. **(new returns + discounts + credits + payments on the bill) ≤ bill.remainingPaise.** An over-settlement is rejected with a clear error, never clamped.
5. When a payment is confirmed: **Σ allocations == actual amount paid**. Unallocated money is rejected until the advance feature exists (§4.9).
6. A different actual amount is only accepted with `mismatchReviewed: true` **and** a revised plan from the client. The server never creates a discount or return to fill the gap.

### 4.3 Scenario A: pay only selected bills

ABC Traders: bill 101 ₹50,000 · 102 ₹20,000 · 103 ₹10,000 · 104 ₹20,000. Outstanding ₹1,00,000.

The owner ticks **only 101 and 103** (nothing is ticked by default), prepares the payment and confirms ₹60,000:

| Bill | Allocation | Remaining | Status |
|---|---|---|---|
| 101 | ₹50,000 | ₹0 | Settled |
| 102 | none | ₹20,000 | Open (untouched) |
| 103 | ₹10,000 | ₹0 | Settled |
| 104 | none | ₹20,000 | Open (untouched) |

Party outstanding: ₹40,000. One payment record, two allocation records.

### 4.4 Scenario B: cash discount and payment

Bill 101 ₹50,000. The party default of 1% suggests ₹500. The owner confirms the discount explicitly.

- The prepared plan for bill 101 is payment ₹49,500 + discount ₹500. **The bill is unchanged** (remaining ₹50,000) while the payment is only prepared.
- When the ₹49,500 payment is confirmed, the server writes, in one transaction:
  - discount ₹500 (posted);
  - allocation ₹49,500;
  - ledger entries −₹500 and −₹49,500;
  - bill remaining 50,000 − 500 − 49,500 = **₹0, Settled**.
- **Variant:** the bank shows ₹45,500 actually transferred. The app shows "Prepared ₹49,500, actual ₹45,500: review needed". The owner keeps the ₹500 discount and allocates ₹45,500, so remaining = 50,000 − 500 − 45,500 = **₹4,000, Partial**. Nothing is assumed about the missing ₹4,000. If it really is an extra discount, the owner must enter it explicitly (₹4,500 total) and confirm it.

The history shows three separate rows: Bill +₹50,000 · Cash discount −₹500 · Payment −₹49,500 (or −₹45,500).

### 4.5 Scenario C: return plus payment

Bill 105 ₹10,000. `recordReturn` posts ₹2,000 ("2 boxes returned"): remaining ₹8,000, Partial. A ₹8,000 payment is confirmed: remaining ₹0, Settled.

The ledger shows: Bill +₹10,000 · Goods returned −₹2,000 (bill 105) · Payment −₹8,000 (bill 105). A return is never labelled as a discount or a payment.

### 4.6 Scenarios D and E: partial payments, and one payment across several bills

- **D:** bill ₹50,000. A confirmed ₹20,000 payment leaves ₹30,000 (Partial). A later confirmed ₹30,000 payment leaves ₹0 (Settled). Two payments, two allocations.
- **E:** bill 201 ₹30,000 and bill 202 ₹20,000. **One** confirmed payment of ₹49,500 is allocated as ₹30,000 to 201 and ₹19,500 to 202. Bill 201 is settled; bill 202 is Partial with **₹500 remaining**. No discount is inferred.

### 4.7 Scenario F: one batch, several vendors

The batch "NEFT 13 Dec" holds three separate payment records: ABC, XYZ and PQR. Each has its own **Confirm** / **Failed** buttons; there is no "mark batch done" button.

ABC and PQR are confirmed and XYZ is marked failed:

- only ABC's and PQR's bills reduce;
- XYZ's bills keep their full remaining amount, and their pending-payment tag is cleared so they can be paid again;
- the batch status is derived from the counts: **"Completed with failures (2 paid, 1 failed)"**, never "Confirmed".

### 4.8 Opening balances (old paper ledger)

`setOpeningBalance(party, ₹X, asOf)` creates one bill with `kind: "opening"` and `billNumber: "Opening balance"`, dated the as-of date. It goes through the same payment and allocation path as any bill, so the old balance can be paid off normally. It appears once in the ledger as "Opening balance", never as both a balance and a transaction. If the paper ledger has bill-wise detail, enter those bills as normal bills dated in the past instead.

### 4.9 Vendor advances (MVP+, designed for now, built later)

When built, the payment plan gains an `unallocatedPaise` part. It posts as a `credit` record with `billId: null` and a "payment advance" reason. It reduces the party's **net** payable but no bill. The party screen then shows three figures: **Open bills ₹A · Advance/credit ₹B · Net payable ₹A−B**. Later, `allocateCredit` moves it onto specific bills. Until this is built, functions reject any unallocated amount.

### 4.10 Reversals

| Reversal | Allowed when | Effect |
|---|---|---|
| `reversePayment` (bank bounced or returned the money) | the payment is confirmed | Payment → reversed. Its allocations → reversed. **Discounts posted with it are reversed too**, because the discount depended on the payment. Bills reopen by those amounts. A reason is required. |
| `reverseReturn` / credit reversal | the record is posted | Removes that amount from the bill's reductions (the bill's remaining amount goes back up). |
| `reverseBill` | the bill has **no** posted returns, discounts, credits or allocations | Bill → reversed and dropped from outstanding. If anything is posted against it, that must be reversed first. The app lists exactly what. |

Every reversal writes a compensating ledger entry. The running balance stays correct, and the original row stays visible with a "Reversed" tag.

### 4.11 Rounding

- A percentage discount suggestion = `round_half_up(remaining × bp / 10000)` to whole **rupees**, because vendors quote round figures. It is only a suggestion, the user can edit it, and it is never posted automatically.
- Splitting a combined discount across several bills (Q4) is done on the device: in proportion to each bill's remaining amount, in whole rupees, with any leftover paise on the largest bill. It is shown to the user before confirming, and posted as one discount record per bill.

---

## 5. UX plan: screen by screen

Global rules:

- business name in the top bar, plus a sync chip (`Offline` / `Waiting to sync (2)` / `Synced`);
- 18sp+ body text and 56dp tap targets;
- ₹ with Indian digit grouping, and dates as `13 Dec 2026`;
- status always shown as text **and** colour;
- financial actions open a confirm sheet that lists the amounts.

### Bottom navigation: Home · Entry · Dues · Parties · More

**Home**

- Cards: Total payable · Parties with dues · Bills entered today (count and ₹) · Payments confirmed today · Batches awaiting confirmation (tap → list) · Recent activity (last 10 ledger entries).
- Large quick actions:
  - for the father: **Bulk Entry** (largest) · Add one bill · View dues;
  - for the son: also **Prepare payment**.

**Entry → Bulk Entry (default)**, the father's main screen:

- **Header:** entry date (defaults to today; tap to change) · optional batch note · "7 bills · ₹1,12,000".
- **Rows:** a phone is too narrow for a five-column spreadsheet, so each row is a compact **two-line card** that keeps spreadsheet keyboard flow:
  `[ Party ▾ (autocomplete) ................................ ]`
  `[ Bill No. ] [ Description ............ ] [ ₹ Amount ]`
  On tablets and wide screens it becomes a true one-line grid. The date is shown on a row only when it differs from the batch date ("📅 12 Dec", tap to change).
- **Keyboard order:** choosing a party → Bill No. → Description → Amount (numeric keypad) → **Next** adds a new row and focuses Party.
- **Row actions** (⋮): Copy previous row's party · Remove row.
- **Each row shows** ✓ ready, ⚠ "Bill 101 already exists for ABC Traders (12 Nov, ₹50,000)" with **Save duplicate anyway** + reason, or ✗ "Amount required".
- **Sticky footer:** **Save All (7 bills · ₹1,12,000)**. It validates everything first and scrolls to the first problem.
- **After saving:** "7 bills saved · ₹1,12,000 ✓" with *Review these bills* and *Start new entry*. When offline: "Saved on this phone, will send when online", and it never says "Saved ✓" until the server confirms.
- Clearing a draft asks for confirmation. Drafts survive the app being closed.
- Tested with 30+ rows on a small phone; the list is lazily built so it stays smooth.

**Entry → Party-first mode** (switch at the top): pick the party once, then add rows of Bill No. / Description / Amount / Date. It uses the same Save All path and the same idempotency.

**Entry → Add one bill:** the same as above with a single row.

**Dues** (Pending Bills):

- Party list sorted by amount due: name · ₹ due · "3 bills" · "oldest 2 Oct". Search box. Due date is shown only if one was entered.
- Tap a party to see its open bills with **checkboxes, all unticked**. Each shows: Bill No · date · Original · Returned · Discount · Paid · **Remaining**, and a "In payment list (prepared)" tag if one exists.
- The **owner** sees the button **Prepare payment for N selected bills**.

**Prepare Payment** (settlement editor, owner):

- For each selected bill: Remaining · Cash discount (suggested from the party default, with a "Suggested" label; edit; must be ticked "Apply discount") · Pay now (defaults to remaining − discount, editable for a partial payment) · New remaining.
- If the bill has a return still to record, the owner uses **Record goods returned** first; the editor never creates returns.
- Totals for the party: payment ₹ · discount ₹.
- **Add another party to this list** is how a multi-vendor batch is built.
- Choose the method (NEFT/RTGS/IMPS/UPI/Cash/Cheque/Other) and an optional bank label, then **Create payment list**.

**Payment list (batch) detail:**

- Per-party cards with planned amounts, and a Share/Export transfer list (vendor, bill numbers, discounts, net amount, method, grand total; bank details only if Q6 = yes).
- Each card has **✓ Paid** and **✗ Failed** buttons:
  - **Paid** opens: actual amount (pre-filled with the plan), UTR (optional), date/time, note. If the amount differs, it goes to a **review step** where the owner re-splits the amount across bills (discounts stay as planned unless changed explicitly). It then shows a confirm sheet with the exact postings.
  - **Failed** asks for a reason. Dues are unchanged.
- **Cancel** is allowed on any card that is still prepared.

**Parties:**

- List with filter chips All · Has dues · No dues · Inactive; search by partial name.
- Party detail: outstanding · open bills · history with a year selector (FY default) · actions: Add bill · **Goods returned** · Prepare payment · **Share statement** · Edit (owner) · Archive (only allowed when nothing is outstanding; never delete).

**Bill detail:** party, bill number, description, date, original amount, returned, discount, credits, paid, **remaining**, status chip, and an event timeline (bill, each return, discount, payment, reversal, with who and when). Actions: Goods returned · Correct bill (reverse + replace) · Reverse (owner).

**Goods Returned:** party → open bill (shows its remaining amount) → amount (checked against the remaining amount on the device; the server enforces it) → reason → optional vendor credit-note number → Save.

**Statement / Share:** choose FY / calendar year / custom range → preview (opening balance, each entry with running balance, totals for purchases, returns, discounts, payments, credits, closing balance, generated date) → **Share PDF** or **Share text**, which opens the Android share sheet so the user picks WhatsApp and the contact.

**More:**

- Everyone: Search (party, bill number, UTR) · Reports (outstanding by party or bill, payments by date and method, discounts, returns, purchases by month, failed or reversed payments) · Profile / sign out.
- Owner only: Members & permissions · Invite user · Business settings · Opening balances · Export CSV / JSON backup · Activity log · Data health check (runs reconcile).

**Wording:** Bill · Payment · Goods returned · Cash discount · Pending bills · Prepare payment · Confirm payment · Share statement. The app never says "Journal voucher" or "Reconciliation" in the father's screens; it says "Data health check" in More.

**Sign-in flow:** sign in → if the user belongs to one active business, go straight in; if several, show a business picker. The workspace name is always visible. An invited user with no workspace sees "Ask the owner to invite <email>".

---

## 6. Open decisions

### Blocking: need your answer before Milestone 1

| # | Question | My recommendation |
|---|---|---|
| **Q1** | Upgrade the Firebase project to the **Blaze** plan (card on file, ₹0 expected at this volume, with a budget alert) so server-side Cloud Functions can enforce money rules? | **Yes.** Without it, financial integrity rests on client code (ADR-2). Development can start on the local emulator before you upgrade, but production needs it. |
| **Q2** | May I install the **Flutter SDK** (about 2 GB, into `C:\dev\flutter`, added to your user PATH) and **Git for Windows**? | **Yes.** Android Studio is already present for the Android toolchain. |

### Non-blocking: I'll use these defaults unless you change them

| # | Question (PRD §17) | Default |
|---|---|---|
| Q3 | Can the father record goods returns and cash discounts? | Returns **yes**, discounts **no**. Both are switchable per user. |
| Q4 | One combined discount across several bills? | Supported as a "split total discount" helper that posts one discount per bill. |
| Q5 | Opening balances needed at launch? | Supported (§4.8), and needed only if you're migrating paper balances. |
| Q6 | Store vendor bank details? | **No** in v1. The transfer list shows vendor, bills and amount. The schema is ready to add bank details later, readable by the owner only. |
| Q7 | Business name and language | Set when the workspace is created; English UI with Hindi ARB scaffolding in place. |
| Q8 | Can the father fix his own typo? | Yes, by reversing and replacing (audited) a bill of his that has nothing posted against it; otherwise a request goes to the owner. |
| Q9 | Vendor advances / unallocated payments | Designed (§4.9), built after the MVP. |
| Q10 | Firebase projects | `vendor-ledger-dev` and `vendor-ledger-prod`. Both are created by you in the console (I can't do this without your login). There's no separate staging until it's needed. |

---

## 7. Phased build plan and test strategy

Each milestone ends with the tests run and a pass/fail report. Milestones 1 to 4 run entirely against the **Firebase Emulator Suite** (Auth, Firestore, Functions), so no real project is needed yet.

| Milestone | Scope | Tests that must pass |
|---|---|---|
| **M0: Toolchain** | Install Flutter and Git; `flutter doctor`; scaffold `vendor-ledger/` (app, functions, rules, emulator config, `.firebaserc.example`, setup doc). | `flutter doctor` clean for Android; emulators start. |
| **M1: Foundation** | Money module (Dart + TS) with the shared vectors; Firebase wiring with an emulator switch; email/password sign-in; `createBusiness`, invites, membership, permissions, disable user; Firestore rules + indexes; app shell with five tabs, design system, workspace bar, sync chip. | Money parse/format/rounding unit tests (Dart + TS on the same vectors); **rules tests** (isolation, inactive member, viewer, no client writes, audit/bank owner-only); function auth tests (role and permission denials). |
| **M2: Parties and bill entry** | Party CRUD/archive/quick-add; Bulk Entry and party-first entry; device drafts and outbox; duplicate warning + override reason; idempotent `saveEntryBatch`; party ledger; bill detail; `reverseBill` / `correctBill`. | **Scenario G** (30 rows, repeated parties, saved once, retried, still 30 bills); duplicate check per party; zero, negative, empty and decimal amounts; double-tap Save; widget test of keyboard flow; reconcile after each test = no mismatches. |
| **M3: Adjustments** | Returns, credits (reason required), reversals, ledger filters (FY/calendar/custom/type/bill number), year boundary. | **Scenario C**; partial return; over-return rejected; reversal reopens bill; FY split on 31 Mar / 1 Apr; running balance equals source records. |
| **M4: Payments** | Bill selection (nothing preselected), settlement editor, party discount defaults, prepare batch (multi-vendor), per-party confirm/fail/cancel, amount-mismatch review, UTR, `reversePayment`, batch status derivation, online-only confirmation. | **Scenarios A, B (both variants), D, E, F**; prepared payment does not change dues; failed payment leaves dues unchanged; over-allocation rejected; idempotent re-confirm; father without permission is denied by the server. |
| **M5: Reports and sharing** | Home dashboard totals, reports, statements with opening/closing balance, PDF and text, share sheet, CSV export, JSON backup. | Statement totals equal the ledger; opening balance at an FY boundary; golden test of the PDF layout; backup → restore into an empty emulator → reconcile is clean. |
| **M6: Hardening and release** | Offline behaviour polish, App Check, Crashlytics, accessibility pass (large text, TalkBack labels), Hindi strings (if wanted), real dev/prod projects, deploy rules/indexes/functions, signed release APK, onboarding guide, release checklist. | Full emulator suite green; manual test script on both phones (including no network, app killed mid-save, removed user signed in on another device); security review checklist. |

**Test layers:**

1. **Pure logic:** Dart `test` + TS `vitest`, both driven by `shared/ledger-vectors.json`.
2. **Rules:** `@firebase/rules-unit-testing` against the Firestore emulator.
3. **Function integration:** each scenario A–G runs as a script against the emulators, then `reconcileBusiness` must report zero mismatches.
4. **Flutter widget tests** for Bulk Entry, the settlement editor and confirmation sheets.
5. **Manual device script** on the father's actual phone before release.

**Seed data:** a `seed:demo` script creates a workspace named **"DEMO – Sample Traders"** with parties ABC Traders, XYZ Agency and PQR Suppliers and the PRD example bills. It runs only against the emulator or a dev project, and refuses to run against a project ID containing `prod`.

---

*Next step after approval: M0 (toolchain + scaffold), then M1.*

---

## M2 as built (13 Dec 2026, free Spark plan: no Cloud Functions)

- **Save = one Firestore batch per chunk**, written by the app and checked by `firestore.rules`: the bills, one `entryBatches` doc and one audit entry. Bill ids are made on the phone when the row is typed, so a retried save writes the same ids. Rules allow create only, so a repeat is refused, and the app treats "all of these ids already exist" as saved (Scenario G: 30 rows saved, retried, still 30).
- **Chunk limit: 15 distinct parties and 200 rows per batch.** Rules may read at most 20 documents per batch; each bill reads its party once (to check it is active), plus 4 fixed reads. Measured on the emulator: 16 parties pass, 17 are refused. Larger entries are split automatically.
- **Party dues are computed on the phone from open bills** (`duesByParty`), not stored on the party. Without functions there is nothing to keep a stored total in step. `parties.outstandingPaise` stays 0 for now.
- **`ledgerEntries` is deferred.** The party ledger is built from the party's bills: a reversal shows as a minus line on the day it was reversed.
- **Reverse / correct:** the owner, or the person who entered the bill, can reverse an untouched bill (reason required). Correct = one batch that reverses the old bill and saves the new one, linked both ways (`replacedByBillId` / `replacesBillId`).
- **Offline:** a save with no connection goes to an on-phone outbox and is sent when online; the top bar shows "Waiting to sync (n)".
- **Check data** (More, owner): reads every bill and checks remaining = original − reductions and the status matches.

## M3 as built (13 Dec 2026)

- **Goods returned** (`purchaseReturns`) and **other credits** (`credits`): same fields for both: `partyId, billId, date, fy, amountPaise, note, referenceNumber, status posted|reversed, createdAt, createdBy, lastAuditId` (+ reversal fields). `date` is used for both (the plan said `returnDate` for returns).
- **One transaction per return / credit / reversal**: the record, the bill's new totals (read fresh inside the transaction) and one audit entry. The bill names the record (`lastEventKind`: return | credit | return_reversal | credit_reversal, `lastEventId`). The rules check that the record was written in this same request (`createdAt` / `reversedAt == request.time`), that the bill total changes by exactly its amount, that `remaining >= 0` (over-return refused) and that the status is right (open / partial / settled).
- **Who:** returns: owner, or bill entry with "Can record goods returned"; a return is reversed by the owner or the person who recorded it. Credits: owner only. Viewers: neither.
- A bill with any posted return or credit cannot be reversed or corrected until those are reversed (unchanged M2 rule). Reversing a return or credit reopens the bill.
- **Ledger:** built on the phone from bills + returns + credits; each reversal is its own opposite line on the day it happened. Filters: financial year (default: current), calendar year, custom dates, all time; type (bills / goods returned / other credits / reversals); bill number. Opening and closing balances always include every entry; the closing balance of "all time" equals what is still due.
- **Check data** also matches each bill's returned/credited totals against its records.
- Fixed in M3: the rules' date check now requires exactly 10 characters (`matches()` accepted `2026-12-01x`).
