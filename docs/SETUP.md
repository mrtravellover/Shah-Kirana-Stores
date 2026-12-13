# Local development setup

## Toolchain (installed in M0, 13 Dec 2026)

| Tool | Location / version |
|---|---|
| Flutter | `C:\dev\flutter` (stable 3.50.3, Dart 3.14.3), on the user PATH |
| Git | `C:\Program Files\Git` (2.56.1) |
| Node | 24.x (rules tests only) |
| Firebase CLI | 15.x |
| Java (for emulators/Gradle) | `C:\Program Files\Android\Android Studio\jbr` (not on PATH) |

Before running emulators or Gradle in a new PowerShell window:

```powershell
$env:JAVA_HOME = 'C:\Program Files\Android\Android Studio\jbr'; $env:Path = "$env:JAVA_HOME\bin;$env:Path"
```

### Still to do by you (needed before building an APK, not before coding)

1. Android Studio → **SDK Manager → SDK Tools** → tick **Android SDK Command-line Tools (latest)** → Apply.
2. Read and accept the Android SDK licences:

```powershell
flutter doctor --android-licenses
```

`flutter doctor` also reports Visual Studio missing. Ignore that: it's only for Windows desktop apps.

## Project layout

```text
app/            Flutter app (Android)
legacy-blaze-functions/  old Cloud Functions backend, NOT deployed (free Spark plan, see ADR-2R)
rules-tests/    Firestore Security Rules tests (emulator): on Spark the rules ARE the backend
firestore.rules, firestore.indexes.json, firebase.json
.firebaserc     points at "demo-vendor-ledger" (emulator-only project ID)
docs/           ARCHITECTURE_PLAN.md, this file
```

## Everyday commands (from `vendor-ledger\`)

```powershell
firebase emulators:start --project demo-vendor-ledger
```

The Emulator UI is at http://127.0.0.1:4000.

```powershell
firebase emulators:exec --only firestore --project demo-vendor-ledger "npm --prefix rules-tests run test:raw"
```

```powershell
cd app; flutter analyze; flutter test
```

## Running the app against the emulators on a phone (from M1)

1. Start the emulators with `--host 0.0.0.0` reachable on your LAN (configured in M1).
2. Run the app with your PC's LAN IP:

```powershell
cd app; flutter run --dart-define=USE_EMULATOR=true --dart-define=EMULATOR_HOST=192.168.1.10
```

## Real Firebase project: `shah-kirana-stores` (free Spark plan)

Chosen on 13 Dec 2026. No Blaze and no Cloud Functions: every write is checked by
`firestore.rules` (ADR-2R). One-time setup, done in the console as the project owner:

1. **Authentication** → Get started → Sign-in method → **Email/Password** → Enable.
2. **Firestore Database** → Create database → location **asia-south1 (Mumbai)**, production mode.
   The location can never be changed later.
3. Sign the Firebase CLI in to the owner account: `firebase login:add`, then `firebase login:use <owner email>`.
4. Deploy rules and indexes (functions are no longer part of `firebase.json`):

```powershell
firebase deploy --only firestore --project shah-kirana-stores
```

5. Register the Android app with `flutterfire configure --project=shah-kirana-stores` in `app/`.
   The generated `google-services.json` and `firebase_options*.dart` are git-ignored.

Free-plan limits: 50,000 reads, 20,000 writes and 20,000 deletes per day, and 1 GiB stored.
That is far more than this business needs. There are no scheduled backups on Spark, so use the
owner's export in the app.

Never commit service-account keys, `.env` files or real config. The Admin SDK key is not
needed by the app at all.

## Logins (no self sign-up)

The website has no "Create account" button. Only people you add can sign in:

1. Firebase console → **Authentication → Users → Add user**: enter their email and a temporary password.
2. They open the site and sign in. The first time, the site emails them a confirmation link; they open it and tap **Continue**.
3. Owner only, first time: create the business. Then **More → Members and access → Invite** each other person by the same email.
4. The invited person signs in and accepts the invitation.

Someone who has a login but no invitation sees no business data: firestore.rules only let members read a business.
To also block account creation through the Firebase API itself, turn off **Authentication → Settings → User actions → Enable create (sign-up)**.

## Parties

Parties tab: search, add, edit (owner), switch off (owner; history is kept, nothing is deleted).
**Import parties from Excel** (owner): first sheet, heading row with a party-name column; ACCOUNT, IFSC, BANK, GST
columns are read if present. "NAME - CITY" is split into name and city. Rows already in the list are skipped,
so importing the same file twice is safe. Bank details are stored in `parties/{id}/private/bank` and only the owner can read them.

## Bills (M2)

- **Entry tab:** "Many parties" (Bulk Entry) or "One party". Enter moves to the next field; Enter on the amount starts a new row.
  Typing is kept on the phone until saved. Save All checks every row (party, amount more than zero, at most 2 decimals),
  warns about a repeated bill number for the same party, and saves in one go. Tapping Save twice does not make two copies.
- **Add one bill** (Home, or a party's page), **Pending Bills** (Dues tab), party ledger, and bill detail with **Correct** and **Reverse**.
- With no internet the bills wait on the phone ("Waiting to sync") and are sent automatically when back online.
- **The bill rules must be deployed before bills can be saved on the live site:**
  `firebase deploy --only firestore -P prod --account <owner account>`

## Goods returned and credits (M3)

- On a bill: **Goods returned** (owner, or bill entry with "Can record goods returned") and **Other credit** (owner only,
  e.g. rate difference). Amount cannot be more than what is still due; a short note is required; the vendor's
  credit-note number is optional. Both need an internet connection.
- The party page has a **Goods returned** button that asks which bill.
- Mistakes: open the bill and press **Reverse** next to the return or credit (reason required). The amount is due again.
- **Full ledger** on a party page: choose the year (Apr–Mar by default), calendar year or dates, and filter by type or bill number.
- These need the updated rules deployed: `firebase deploy --only firestore -P prod --account <owner account>`.

