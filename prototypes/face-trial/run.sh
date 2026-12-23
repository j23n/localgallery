#!/usr/bin/env bash
# Finds the faces in a folder of photos and opens a page with the groups:
# `run.sh FOLDER [MOST]`. It only reads the photos, and nothing leaves the Mac.
set -euo pipefail
folder="${1:?usage: $0 FOLDER [MOST]}"
folder="$(cd "$folder" && pwd)"
cd "$(dirname "$0")"

mkdir -p models
# The app's own two. It takes copies, because Core ML's version goes next to them.
for name in yunet sface; do
    [[ -d "models/$name.mlpackage" ]] || cp -R "../../Kit/Sources/GalleryFaces/Models/$name.mlpackage" models/
done
swift build -c release
.build/release/facetrial "$folder" models report "${2:-3000}"
open report/index.html
