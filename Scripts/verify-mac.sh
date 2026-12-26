#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --push ) ]]; then
    echo 'Usage: Scripts/verify-mac.sh [--push]' >&2
    exit 2
fi
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
out=$(mktemp -d "${TMPDIR:-/tmp}/UploaderMac-review.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
xcodebuild -project GalleriaUploader.xcodeproj -scheme GalleriaUploaderMac -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "${REVIEW_MAC_DERIVED_DATA:-$out/dd}" CODE_SIGNING_ALLOWED=NO build
xcrun --sdk macosx swiftc -O -swift-version 5 -D GALLERIA_UI_TESTS -parse-as-library \
    Shared/*.swift Shared/Views/*.swift macOS/MenuBarPopoverView.swift \
    macOS/ShareExtension/ShareViewController.swift Tests/UI/OfflineFixture.swift \
    Tests/UI/MacReview.swift -o "$out/review"
"$out/review" "$@"
