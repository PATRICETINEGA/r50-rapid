#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "XcodeGen is required. Install it with: brew install xcodegen" >&2
  exit 1
fi

python3 "$ROOT/scripts/generate-icon.py"
xcodegen generate
xcodebuild \
  -project R50Rapid.xcodeproj \
  -scheme R50Rapid \
  -sdk iphoneos \
  -configuration Release \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP_PATH="build/Build/Products/Release-iphoneos/R50Rapid.app"
rm -rf Payload R50Rapid-unsigned.ipa
mkdir -p Payload
cp -R "$APP_PATH" Payload/R50Rapid.app
zip -r R50Rapid-unsigned.ipa Payload
echo "Wrote $ROOT/R50Rapid-unsigned.ipa"
