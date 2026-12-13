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