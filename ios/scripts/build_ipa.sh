#!/bin/bash
# Builds the unsigned Abra OwnTV iOS IPA on macOS.
# Invoke via: bash ios/scripts/build_ipa.sh
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "error: xcodegen is not installed (brew install xcodegen)" >&2
  exit 1
fi

# Icon is stored as base64 text in the repo (connector pushes are
# text-only); decode it into the asset catalog before generating.
mkdir -p Assets.xcassets/AppIcon.appiconset
if [ -f Assets/icon-1024.b64 ]; then
  openssl base64 -d -in Assets/icon-1024.b64 \
    -out Assets.xcassets/AppIcon.appiconset/icon-1024.png
fi
if [ ! -s Assets.xcassets/AppIcon.appiconset/icon-1024.png ]; then
  echo "error: app icon PNG missing or empty after base64 decode" >&2
  exit 1
fi

xcodegen generate

if ! command -v pod >/dev/null 2>&1; then
  echo "CocoaPods not found, installing via Homebrew..."
  brew install cocoapods
fi
echo "==> Installing MobileVLCKit via CocoaPods"
pod install

rm -rf build
mkdir -p build

echo "==> Building AbraOwnTV (Release, unsigned)"
set +e
xcodebuild \
  -workspace AbraOwnTV.xcworkspace \
  -scheme AbraOwnTV \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build 2>&1 | tee build/xcodebuild.log | tail -n 40
BUILD_STATUS=${PIPESTATUS[0]}
set -e
if [ "$BUILD_STATUS" -ne 0 ]; then
  echo "xcodebuild failed. First detailed errors:" >&2
  grep -E "error:" build/xcodebuild.log | head -n 60 >&2 || tail -n 120 build/xcodebuild.log >&2
  exit 1
fi

APP_PATH="build/DerivedData/Build/Products/Release-iphoneos/AbraOwnTV.app"
if [ ! -d "$APP_PATH" ]; then
  echo "error: built app not found at $APP_PATH" >&2
  find build/DerivedData -name "*.app" -maxdepth 6 >&2 || true
  exit 1
fi

# Verify VLC is embedded and linked directly, so the user's signing
# tool signs it together with the rest of the linked frameworks.
if [ ! -f "$APP_PATH/Frameworks/MobileVLCKit.framework/MobileVLCKit" ]; then
  echo "error: MobileVLCKit.framework is not embedded in $APP_PATH" >&2
  exit 1
fi
if ! otool -L "$APP_PATH/AbraOwnTV" | grep -q "@rpath/MobileVLCKit.framework/MobileVLCKit"; then
  echo "error: AbraOwnTV binary does not link MobileVLCKit directly" >&2
  otool -L "$APP_PATH/AbraOwnTV" >&2
  exit 1
fi
echo "==> Verified: MobileVLCKit embedded and linked directly"

# Verify actool actually compiled the app icon into Assets.car.
# A missing/ignored AppIcon slot otherwise ships silently and the
# home screen shows a blank icon.
if [ ! -f "$APP_PATH/Assets.car" ]; then
  echo "error: Assets.car missing from $APP_PATH" >&2
  exit 1
fi
ASSET_INFO="$(xcrun assetutil --info "$APP_PATH/Assets.car")"
echo "$ASSET_INFO" | head -n 80
if ! echo "$ASSET_INFO" | grep -q "AppIcon"; then
  echo "error: no AppIcon rendition found in Assets.car" >&2
  exit 1
fi
echo "==> Verified: AppIcon rendition present in Assets.car"

rm -rf build/Payload build/AbraOwnTV.ipa
mkdir -p build/Payload
cp -R "$APP_PATH" build/Payload/
(cd build && zip -qry AbraOwnTV.ipa Payload)
echo "Built build/AbraOwnTV.ipa"
ls -lh build/AbraOwnTV.ipa
