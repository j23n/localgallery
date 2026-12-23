#!/usr/bin/env bash
# Builds the app and runs its tests: `test.sh mac` or `test.sh iphone`.
# Run `xcodegen` in the repository's folder first.
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
mac) destination="platform=macOS" ;;
iphone) destination="platform=iOS Simulator,name=$(../scripts/pick_ios_simulator.sh)" ;;
*)
    echo "usage: $0 mac|iphone" >&2
    exit 2
    ;;
esac

mkdir -p build
log="build/test-$1.log"
# One compiler run for the whole target reports the errors of all files.
if ! xcodebuild test -project ../LocalGallery.xcodeproj -scheme LocalGallery -destination "$destination" \
    -derivedDataPath build/DerivedData SWIFT_COMPILATION_MODE=wholemodule DEVELOPMENT_TEAM= >"$log" 2>&1; then
    grep -E "error:|✘|failed" "$log" | sort -u | head -100 || true
    # Where the compiler was when it crashed.
    grep -E "^[0-9]+\.[[:space:]]" "$log" | cut -c1-400 | sort -u | head -20 || true
    echo "--- the end of the log"
    tail -40 "$log"
    exit 1
fi
grep -E "warning: |Test run" "$log" | sort -u | head -60 || true
