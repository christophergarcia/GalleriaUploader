#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=fast
case "${1:-}" in
    "") ;;
    --push|--full) mode="${1#--}" ;;
    *) echo 'Usage: Scripts/verify-mac.sh [--push|--full]' >&2; exit 2 ;;
esac
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
derived="${REVIEW_MAC_DERIVED_DATA:-$HOME/Library/Caches/app-checks/DerivedData/GalleriaUploaderMac}"
if [[ "$mode" != full ]]; then
    xcodebuild -project GalleriaUploader.xcodeproj -scheme GalleriaUploaderMac -configuration Debug \
        -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
        CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES build
    exit 0
fi
out=$(mktemp -d "${TMPDIR:-/tmp}/UploaderMac-review.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
xcodebuild -project GalleriaUploader.xcodeproj -scheme GalleriaUploaderMac -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$derived-Release" CODE_SIGNING_ALLOWED=NO build
xcrun --sdk macosx swiftc -O -swift-version 5 -D GALLERIA_UI_TESTS -parse-as-library \
    Shared/*.swift Shared/Views/*.swift macOS/MenuBarPopoverView.swift \
    macOS/ShareExtension/ShareViewController.swift Tests/UI/OfflineFixture.swift \
    Tests/UI/MacReview.swift -o "$out/review"
"$out/review"
