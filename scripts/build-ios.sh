#!/usr/bin/env bash
# Builds the Yash Clinic iPhone app.
#
#   ./scripts/build-ios.sh              unsigned .ipa (sideload with AltStore or Sideloadly)
#   ./scripts/build-ios.sh --signed     App Store / TestFlight .ipa (needs an Apple team)
#
# Run it on a Mac with Xcode and Flutter installed. The unsigned build is the one
# you can hand to a phone without a paid Apple developer account: AltStore or
# Sideloadly re-signs it with the owner's own Apple ID.
set -euo pipefail
cd "$(dirname "$0")/../app"

MODE="${1:-unsigned}"
VERSION="$(grep -m1 '^version:' pubspec.yaml | awk '{print $2}' | cut -d+ -f1)"
OUT="$(cd .. && pwd)/dist"
mkdir -p "$OUT"

command -v flutter >/dev/null || { echo "Flutter not found. Install it from https://docs.flutter.dev/get-started/install/macos"; exit 1; }
xcodebuild -version >/dev/null 2>&1 || { echo "Xcode not found. Install Xcode from the App Store and run: sudo xcodebuild -license accept"; exit 1; }

echo "==> flutter pub get"
flutter pub get

echo "==> pod install"
(cd ios && pod install --repo-update)

echo "==> building the iPhone app"
flutter build ios --release --no-codesign

if [ "$MODE" = "--signed" ]; then
  echo "==> archiving for the App Store (needs APPLE_TEAM_ID and a provisioning profile)"
  : "${APPLE_TEAM_ID:?set APPLE_TEAM_ID, for example export APPLE_TEAM_ID=ABCDE12345}"
  cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>teamID</key><string>${APPLE_TEAM_ID}</string>
  <key>uploadSymbols</key><true/>
  <key>destination</key><string>export</string>
</dict>
</plist>
PLIST
  xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
    -archivePath "$OUT/YashClinic.xcarchive" -destination 'generic/platform=iOS' \
    DEVELOPMENT_TEAM="$APPLE_TEAM_ID" -allowProvisioningUpdates archive
  xcodebuild -exportArchive -archivePath "$OUT/YashClinic.xcarchive" \
    -exportOptionsPlist "$OUT/ExportOptions.plist" -exportPath "$OUT/export" -allowProvisioningUpdates
  IPA="$(find "$OUT/export" -name '*.ipa' | head -1)"
else
  echo "==> packing an unsigned .ipa"
  WORK="$(mktemp -d)"
  mkdir -p "$WORK/Payload"
  cp -R build/ios/iphoneos/Runner.app "$WORK/Payload/"
  (cd "$WORK" && zip -qry "$OUT/yash-clinic-$VERSION-unsigned.ipa" Payload)
  IPA="$OUT/yash-clinic-$VERSION-unsigned.ipa"
fi

[ -f "$IPA" ] || { echo "Build finished but no .ipa was produced"; exit 1; }
echo "==> done: $IPA ($(du -h "$IPA" | cut -f1))"
echo "    install on an iPhone with AltStore or Sideloadly (unsigned), or upload to TestFlight (signed)"
