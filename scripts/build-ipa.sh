#!/usr/bin/env bash
# Builds an unsigned EmulateCam.ipa that Impactor can re-sign.
# Run on a Mac with Xcode installed:  ./scripts/build-ipa.sh
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="EmulateCam"
DERIVED="build"

rm -rf "$DERIVED"
rm -rf Payload "$APP_NAME.ipa"

xcodebuild \
  -project "$APP_NAME.xcodeproj" \
  -scheme "$APP_NAME" \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP_PATH="$DERIVED/Build/Products/Release-iphoneos/$APP_NAME.app"
test -d "$APP_PATH" || { echo "build did not produce $APP_PATH"; exit 1; }

mkdir Payload
cp -R "$APP_PATH" Payload/

# Impactor signs the app itself, so drop anything that came from our build.
rm -rf "Payload/$APP_NAME.app/_CodeSignature"
rm -f "Payload/$APP_NAME.app/embedded.mobileprovision"

zip -qry "$APP_NAME.ipa" Payload

# Sanity check against what Impactor looks for: Payload/<App>.app/Info.plist
unzip -l "$APP_NAME.ipa" | grep -q "Payload/$APP_NAME.app/Info.plist" \
  || { echo "ipa layout is wrong"; exit 1; }

echo "built $APP_NAME.ipa"
