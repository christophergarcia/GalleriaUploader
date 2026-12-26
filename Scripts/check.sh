#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
seed=${GALLERIA_FUZZ_SEED:-}
case "$#:${1:-}" in
    0:) ;; # A supplied seed replays the full suite.
    1:--quick) seed= ;;
    1:--full) seed=${seed:-20261224} ;;
    *) echo "Usage: Scripts/check.sh [--quick|--full]" >&2; exit 2 ;;
esac
# Use distinct SwiftPM build plans for the two sets of test sources.
checks=HostChecks
if [ -n "$seed" ]; then checks=FuzzChecks; fi
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

# A device or Simulator build exports its SDK and compiler settings into this phase.
# Run SwiftPM with the host toolchain and a private incremental build directory.
# macOS disallows nested sandbox-exec. The Xcode script sandbox already confines
# this dependency-free package, including the SDK's @Observable macro process.
set --
if [ "${ENABLE_USER_SCRIPT_SANDBOXING:-}" = YES ]; then
    # A clean build also compiles Package.swift inside the outer Xcode sandbox.
    set -- --disable-sandbox -Xswiftc -disable-sandbox
fi
exec /usr/bin/env -i HOME="$HOME" USER="$(id -un)" PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
    TMPDIR="${TMPDIR:-/tmp}" DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}" \
    GALLERIA_FUZZ_SEED="$seed" \
    /usr/bin/xcrun --sdk macosx swift test --disable-swift-testing "$@" \
    --scratch-path "${PROJECT_TEMP_DIR:-$PWD/.build}/$checks"
