#!/usr/bin/env bash
# Run on Mac only. Produces Ad Hoc IPA for registered UDIDs.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> Flutter version (need Dart >= 3.12.2 / recent stable)"
flutter --version

echo "==> Clear Windows-generated iOS paths / old pods"
rm -f ios/Flutter/Generated.xcconfig
rm -rf ios/Flutter/ephemeral
rm -rf ios/Pods ios/Podfile.lock ios/.symlinks
rm -rf build/ios

echo "==> flutter clean + pub get"
flutter clean
flutter pub get

echo "==> CocoaPods install"
cd ios
pod install --repo-update
cd ..

echo "==> Build Ad Hoc IPA"
flutter build ipa --release --export-options-plist=ios/ExportOptions-adhoc.plist

echo ""
echo "IPA should be at:"
echo "  build/ios/ipa/*.ipa"
ls -la build/ios/ipa/*.ipa 2>/dev/null || true
