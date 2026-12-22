#!/usr/bin/env bash
# Builds the app and opens it, for trying out sync without iCloud:
#
#   run.sh mac              on this Mac
#   run.sh mac Second       once more on this Mac, as a second device
#   run.sh iphone           in an iPhone simulator, as another device
#   run.sh reset            deletes these test libraries and what they shared
#
# Needs Xcode 26 or newer. More arguments go to the app, such as
# `run.sh mac main -library sample`.
set -euo pipefail
cd "$(dirname "$0")/.."

id="com.j23n.localgallery.next"
products="$PWD/build/DerivedData/Build/Products"

build() {
    if ! command -v xcodegen >/dev/null 2>&1; then
        export PATH="$HOME/.local/bin:$PATH"
        command -v xcodegen >/dev/null 2>&1 || ../scripts/install_xcodegen.sh
    fi
    xcodegen --quiet
    mkdir -p build
    echo "Building. The first time takes a few minutes."
    if ! xcodebuild build -project LocalGallery.xcodeproj -scheme LocalGallery -destination "$1" \
        -derivedDataPath build/DerivedData >build/run.log 2>&1; then
        grep "error:" build/run.log | sort -u | head -20 || true
        echo "It didn't build. The whole log is in App/build/run.log." >&2
        exit 1
    fi
}

command="${1:-}"
[[ $# -gt 0 ]] && shift
case "$command" in
mac)
    profile="${1:-main}"
    [[ $# -gt 0 ]] && shift
    build "platform=macOS"
    # -n opens another copy when one runs already.
    open -n "$products/Debug/LocalGallery.app" --args -profile "$profile" "$@"
    ;;
iphone)
    name="$(../scripts/pick_ios_simulator.sh)"
    build "platform=iOS Simulator,name=$name"
    xcrun simctl bootstatus "$name" -b >/dev/null
    open -a Simulator
    xcrun simctl install "$name" "$products/Debug-iphonesimulator/LocalGallery.app"
    xcrun simctl launch --terminate-running-process "$name" "$id" "$@"
    ;;
reset)
    if pgrep -x LocalGallery >/dev/null; then
        echo "Quit LocalGallery first, on the Mac and in the simulator." >&2
        exit 1
    fi
    rm -rf "/Users/Shared/LocalGallery Test" "$HOME/Library/Application Support/LocalGallery Test"
    xcrun simctl uninstall booted "$id" 2>/dev/null || true
    echo "The test libraries are gone."
    ;;
*)
    sed -n '2,10p' tools/run.sh | cut -c3-
    exit 2
    ;;
esac
