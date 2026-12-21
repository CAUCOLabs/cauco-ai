#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/CAUCO AI/CAUCO AI.xcodeproj"
SCHEME="CAUCO AI"
DIST="$ROOT/dist"
APP="$DIST/CAUCO AI.app"
DMG="$DIST/CAUCO-AI-1.0.dmg"
STAGING="$DIST/dmg-staging"

rm -rf "$DIST"
mkdir -p "$DIST"

xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -sdk macosx -derivedDataPath "$DIST/DerivedData" \
  CONFIGURATION_BUILD_DIR="$DIST/build" build CODE_SIGNING_ALLOWED=YES

cp -R "$DIST/build/CAUCO AI.app" "$APP"
test -x "$APP/Contents/MacOS/CAUCO AI"
test -d "$APP/Contents/Resources"

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv --verbose=4 "$APP" 2>&1 | tee "$DIST/signature.txt"

mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "CAUCO AI" -srcfolder "$STAGING" -ov -format UDZO "$DMG"

rm -rf "$DIST/build" "$DIST/dmg-staging" "$DIST/DerivedData"
echo "Application: $APP"
echo "DMG: $DMG"
stat -f "App size: %z bytes" "$APP/Contents/MacOS/CAUCO AI"
stat -f "DMG size: %z bytes" "$DMG"
