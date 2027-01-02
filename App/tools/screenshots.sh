#!/usr/bin/env bash
# Takes screenshots of the app with sample photos, into App/build/screenshots.
# Run `make test-app` first, which builds it.
set -euo pipefail
cd "$(dirname "$0")/.."

out="$PWD/build/screenshots"
products="$PWD/build/DerivedData/Build/Products"
id="com.j23n.localgallery.next"
mkdir -p "$out"

# A name for the picture, then the launch arguments.
screens=(
    "welcome|-library sample-new"
    "collections|-library sample -show collections"
    "memories|-library sample -open memories"
    "memory|-library sample -open days/2026-10-09"
    "slideshow|-library sample -open days/2026-10-09 -play YES"
    "photos|-library sample -show photos"
    "photos-by-size|-library sample -show photos -photoOrders {photos=size;}"
    "photo|-library sample -open photo:lake"
    "live|-library sample -open photo:snow"
    "live-playing|-library sample -open photo:snow -play YES"
    "editor|-library sample -open photo:lake -edit YES"
    "albums|-library sample -show album:trips -openFolders album:trips,album:coast"
    "folder|-library sample -open album:trips"
    "album|-library sample -open album:eibsee"
    "reviews|-library sample -show reviews -open reviews"
    "review-edits|-library sample -open review-lake"
    "review-details|-library sample -open review-sail"
    "review-deleted|-library sample -open review-balloons"
    "review-album|-library sample -open review-walks"
    "review-people|-library sample -open review-jonas"
    "sync|-library sample -open sync"
    "details|-library sample -open photo:lake -details YES"
    "details-tag|-library sample -open photo:lake -details YES -add tag"
    "people|-library sample -show people"
    "places|-library sample -open places"
    "places-large|-library sample-large -open places"
    "collections-large|-library sample-large -show collections"
    "albums-all|-library sample -open albums"
    "place|-library sample -open place:DE"
    "map|-library sample -open map"
    "faces|-library sample -open photo:p2 -faces YES"
    "people-found|-library sample-faces -show people"
    "people-who|-library sample-faces -show people -who YES"
    "people-contacts|-library sample-faces -show people -who YES -type l"
    "contact-link|-library sample -open person:ada -contact link"
    "contact-card|-library sample -open person:lena -contact show"
    "people-link|-library sample -open person:ada -people link"
    "people-names|-library sample-faces -show people -people on -who YES -type l"
    "person|-library sample-faces -open person:lena"
    "details-people|-library sample -open photo:p2 -details YES"
    "select|-library sample -open album:eibsee -select YES"
    "share|-library sample -open photo:lake -share 0"
    "share-waits|-library sample -open photo:lake -share 20"
    "share-several|-library sample -open album:eibsee -select YES -share 0"
    "share-several-wait|-library sample -open album:eibsee -select YES -share 3"
    "search|-library sample -show search -search Germany"
    "search-start|-library sample -show search"
    "search-filters|-library sample -show search -with person:lena -year 2026"
    "search-typed|-library sample -show search -search l"
    "similar|-library sample-similar -open similar"
    "similar-by-number|-library sample-similar -open similar -similarOrder most"
    "similar-group|-library sample-similar -open similar:photo:mist"
    "collections-similar|-library sample-similar -show collections"
    "missing|-library sample-missing -open missing"
    "missing-group|-library sample-missing -open missing:photo:hamburg-0"
    "missing-clock|-library sample-missing -open missing:photo:dscf-0"
    "missing-place|-library sample-missing -open missing:photo:hamburg-0 -add place"
    "collections-missing|-library sample-missing -show collections"
    "working|-library sample-looking -show photos"
    "activity|-library sample -show photos -activity faces"
    "activity-running|-library sample-looking -show photos -activity faces"
    "activity-stopped|-library sample-paused -show photos -activity tags"
    "uploading|-library sample-uploading -show photos"
    "activity-sync|-library sample-uploading -show photos -activity sync"
    "activity-reset|-library sample -show photos -activity faces -reset found"
    "activity-reset-all|-library sample -show photos -activity tags -reset everything"
    "sync-notices|-library sample-notices -open sync"
    "settings|-library sample -open settings"
    "new-photos|-library sample -open settings -newPhotos YES"
    "new-photos-card|-library sample -show collections -newPhotos YES"
    "files|-library sample -open settings -inFiles YES"
    "settings-people|-library sample -open settings -people on -end YES"
    "settings-end|-library sample -open settings -end YES"
)

simulator() {
    local kind="$1" device
    device="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
kind = sys.argv[1]
devices = [d for r, ds in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds]
# Not the folding iPhone, which has two screens to take a picture of.
print(next((d["udid"] for d in reversed(devices) if d["name"].startswith(kind) and "Duo" not in d["name"]), ""))' "$kind")"
    if [[ -z "$device" ]]; then
        echo "no $kind simulator"
        return
    fi
    xcrun simctl bootstatus "$device" -b >/dev/null
    xcrun simctl install "$device" "$products/Debug-iphonesimulator/Pellicola.app"
    for screen in "${screens[@]}"; do
        local name="${screen%%|*}" arguments=()
        [[ "$screen" == *"|"* ]] && read -r -a arguments <<<"${screen#*|}"
        xcrun simctl launch --terminate-running-process "$device" "$id" ${arguments[@]+"${arguments[@]}"} >/dev/null
        sleep 5
        xcrun simctl io "$device" screenshot "$out/$kind-$name.png" >/dev/null 2>"$out/simctl.log" || {
            echo "no screenshot of $name:"
            cat "$out/simctl.log"
        }
    done
    xcrun simctl shutdown "$device"
}

mac() {
    local app="$products/Debug/Pellicola.app/Contents/MacOS/Pellicola"
    for screen in "${screens[@]}"; do
        local name="${screen%%|*}" arguments=() pid window title=""
        [[ "$screen" == *"|"* ]] && read -r -a arguments <<<"${screen#*|}"
        [[ "$screen" == *"-activity "* ]] && title="Activity"
        "$app" -ApplePersistenceIgnoreState YES ${arguments[@]+"${arguments[@]}"} >"$out/mac-$name.log" 2>&1 &
        pid=$!
        sleep 5
        # The window alone. When it isn't found, only GitHub's runners take all
        # of the screen, because on another Mac it can show someone's own things.
        window="$(swift tools/window.swift "$pid" ${title:+"$title"} || true)"
        if [[ -n "$window" || -n "${GITHUB_ACTIONS:-}" ]]; then
            screencapture -x ${window:+-o -l "$window"} "$out/mac-$name.png" || echo "no screenshot of $name"
        else
            echo "no window for $name"
        fi
        if ! kill "$pid" 2>/dev/null; then
            echo "the app had quit on $name:"
            head -c 1500 "$out/mac-$name.log"
        fi
        wait "$pid" 2>/dev/null || true
    done
}

[[ -d "$products/Debug" ]] && mac
if [[ -d "$products/Debug-iphonesimulator" ]]; then
    simulator "iPhone"
    simulator "iPad"
fi
ls "$out"
