#!/usr/bin/env bash
# Makes the models in Sources/GalleryFaces/Models that aren't there: gets them
# from the OpenCV Zoo and turns them into Core ML. Needs Python 3.11
# or newer. Everything it gets has a checksum here.
set -euo pipefail
cd "$(dirname "$0")"

zoo="https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models"
models="$PWD/../../Sources/GalleryFaces/Models"
work="$(mktemp -d)"

python3 -m venv "$work/python"
"$work/python/bin/pip" install -q --disable-pip-version-check --only-binary :all: --require-hashes -r requirements.txt

# get NAME SIDE URL SHA-256
get() {
    if [[ -e "$models/$1.mlpackage" ]]; then
        echo "$1 is there already"
        return
    fi
    curl --fail --location --silent --show-error --retry 3 --output "$work/$1.onnx" "$3"
    echo "$4  $work/$1.onnx" | shasum -a 256 -c - >/dev/null
    "$work/python/bin/python" convert.py "$work/$1.onnx" "$2" "$models/$1.mlpackage"
    # Core ML leaves one file that only its owner can read.
    chmod -R u=rwX,go=rX "$models/$1.mlpackage"
}

get yunet 1024 "$zoo/face_detection_yunet/face_detection_yunet_2026may.onnx" \
    ebafce4e3c118d6554634be5c27ab333b4c047a9a8c3faf1d7cf93101c22f0f0
get sface 112 "$zoo/face_recognition_sface/face_recognition_sface_2021dec.onnx" \
    0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79
