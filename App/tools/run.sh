#!/usr/bin/env bash
# Builds the app and opens it, for trying out sync without iCloud:
#
#   run.sh mac              on this Mac
#   run.sh mac Second       once more on this Mac, as a second device
#   run.sh iphone           in an iPhone simulator, as another device
#   run.sh ipad             in an iPad simulator, as another device
#   run.sh reset            deletes these libraries, with every photo in them,
#                           and what they shared
#
# Needs Xcode 26 or newer. More arguments go to the app, such as
# `run.sh mac main -library sample`.
set -euo pipefail
cd "$(dirname "$0")/.."

id="com.j23n.localgallery.next"
products="$PWD/build/DerivedData/Build/Products"
# Where the devices meet instead of in iCloud.
store="/Users/Shared/LocalGallery Test"

build() {
    if ! command -v xcodegen >/dev/null 2>&1; then
        export PATH="$HOME/.local/bin:$PATH"
        command -v xcodegen >/dev/null 2>&1 || ../scripts/install_xcodegen.sh
    fi
    xcodegen --quiet --spec ../project.yml
    mkdir -p build
    echo "Building. The first time takes a few minutes."
    # In whole modules like `make test-app`, or both leave their own copy of a symbol in
    # the build folder and the app doesn't link.
    if ! xcodebuild build -project ../LocalGallery.xcodeproj -scheme LocalGallery -destination "$1" \
        -derivedDataPath build/DerivedData SWIFT_COMPILATION_MODE=wholemodule DEVELOPMENT_TEAM= >build/run.log 2>&1; then
        grep "error:" build/run.log | sort -u | head -20 || true
        echo "It didn't build. The whole log is in App/build/run.log." >&2
        exit 1
    fi
}

# The newest simulator whose name starts with "$1".
pick_simulator() {
    xcrun simctl list devices available -j | python3 -c '
import json, sys
kind = sys.argv[1]
devices = [d for r, ds in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds]
# Not the folding iPhone, which has two screens.
print(next((d["udid"] for d in reversed(devices) if d["name"].startswith(kind) and "Duo" not in d["name"]), ""))' "$1"
}

# Xcode 27 shows the simulators in Device Hub, older ones in Simulator.
show_simulators() {
    local xcode
    xcode="$(xcode-select -p)"
    open "$xcode/../Applications/DeviceHub.app" 2>/dev/null ||
        open "$xcode/Applications/Simulator.app" 2>/dev/null ||
        echo "The app is in the simulator, but its window didn't open. Open Device Hub or Simulator from Xcode." >&2
}

command="${1:-}"
[[ $# -gt 0 ]] && shift
case "$command" in
mac)
    profile="${1:-main}"
    [[ $# -gt 0 ]] && shift
    build "platform=macOS"
    # -n opens another copy when one runs already.
    open -n "$products/Debug/LocalGallery.app" --args -profile "$profile" -store "$store" "$@"
    ;;
iphone | ipad)
    kind="iPhone"
    [[ "$command" == ipad ]] && kind="iPad"
    device="$(pick_simulator "$kind")"
    if [[ -z "$device" ]]; then
        echo "There's no $kind simulator. Add one in Xcode, in Window > Devices and Simulators." >&2
        exit 1
    fi
    build "platform=iOS Simulator,id=$device"
    xcrun simctl bootstatus "$device" -b >/dev/null
    show_simulators
    xcrun simctl install "$device" "$products/Debug-iphonesimulator/LocalGallery.app"
    xcrun simctl launch --terminate-running-process "$device" "$id" -store "$store" "$@"
    ;;
reset)
    if pgrep -x LocalGallery >/dev/null; then
        echo "Quit LocalGallery first, on the Mac and in the simulator." >&2
        exit 1
    fi
    libraries="$HOME/Library/Application Support/LocalGallery Test"
    if [[ -d "$libraries" ]]; then
        echo "This deletes these libraries on this Mac, with every photo in them, and those in the simulators:"
        for library in "$libraries"/*/; do
            [[ -d "$library" ]] && echo "  $(basename "$library"), $(du -sh "$library" | cut -f1)"
        done
        read -r -p "Type delete to go on: " answer || true
        [[ "${answer:-}" == delete ]] || { echo "Nothing was deleted."; exit 1; }
    fi
    rm -rf "$store" "$libraries"
    for kind in iPhone iPad; do
        device="$(pick_simulator "$kind")"
        [[ -n "$device" ]] && xcrun simctl uninstall "$device" "$id" 2>/dev/null || true
    done
    echo "The libraries are gone."
    ;;
*)
    sed -n '2,12p' tools/run.sh | cut -c3-
    exit 2
    ;;
esac
