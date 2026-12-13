#!/usr/bin/env bash
# Vercel build for the Vendor Ledger website (installable from Chrome).
# Vercel has no Flutter, so this fetches the pinned Flutter version, writes the Firebase web
# config from the Vercel project's Environment Variables, and builds app/build/web.
#
# Required Vercel environment variables (Project Settings > Environment Variables):
#   FIREBASE_API_KEY, FIREBASE_APP_ID, FIREBASE_MESSAGING_SENDER_ID,
#   FIREBASE_PROJECT_ID, FIREBASE_AUTH_DOMAIN, FIREBASE_STORAGE_BUCKET
set -euo pipefail

FLUTTER_VERSION="3.50.3"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

for v in FIREBASE_API_KEY FIREBASE_APP_ID FIREBASE_MESSAGING_SENDER_ID FIREBASE_PROJECT_ID FIREBASE_AUTH_DOMAIN FIREBASE_STORAGE_BUCKET; do
  if [ -z "${!v:-}" ]; then
    echo "Missing Vercel environment variable: $v" >&2
    exit 1
  fi
done

# Flutter's first run unpacks the Dart SDK with unzip.
if ! command -v unzip >/dev/null 2>&1; then
  dnf install -y unzip >/dev/null 2>&1 || yum install -y unzip >/dev/null 2>&1 || true
fi

FLUTTER_DIR="$ROOT/.flutter-sdk"
if [ ! -x "$FLUTTER_DIR/bin/flutter" ]; then
  git clone --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git "$FLUTTER_DIR"
fi
export PATH="$FLUTTER_DIR/bin:$PATH"
flutter --disable-analytics >/dev/null 2>&1 || true
flutter config --no-analytics --enable-web >/dev/null

cd "$ROOT/app"
cat > firebase-web.local.json <<EOF
{
  "FIREBASE_API_KEY": "$FIREBASE_API_KEY",
  "FIREBASE_APP_ID": "$FIREBASE_APP_ID",
  "FIREBASE_MESSAGING_SENDER_ID": "$FIREBASE_MESSAGING_SENDER_ID",
  "FIREBASE_PROJECT_ID": "$FIREBASE_PROJECT_ID",
  "FIREBASE_AUTH_DOMAIN": "$FIREBASE_AUTH_DOMAIN",
  "FIREBASE_STORAGE_BUCKET": "$FIREBASE_STORAGE_BUCKET"
}
EOF

flutter pub get
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run \
  --dart-define-from-file=firebase-web.local.json
echo "Built app/build/web"
