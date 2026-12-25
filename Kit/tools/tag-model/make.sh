#!/usr/bin/env bash
# Makes what the app needs to find tags: the model, if it isn't there, and what
# each tag in tags.txt means to it. With a folder, it also learns again when a
# tag is right, from photos that it gets into that folder (1.3 GB, some 30
# minutes): make.sh [folder]
#
# Needs Python 3.11 or newer and 3 GB of room. What it gets from Google has a
# checksum here.
set -euo pipefail
photos="${1:+$(mkdir -p "$1" && cd "$1" && pwd)}"
cd "$(dirname "$0")"

google="https://storage.googleapis.com/big_vision"
model="$PWD/../../../App/Resources/SigLIP2.mlpackage"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

python3 -m venv "$work/python"
"$work/python/bin/pip" install -q --disable-pip-version-check --only-binary :all: --require-hashes -r requirements.txt

# get FILE SHA-256
get() {
    curl --fail --location --silent --show-error --retry 3 --output "$work/$(basename "$1")" "$google/$1"
    echo "$2  $work/$(basename "$1")" | shasum -a 256 -c - >/dev/null
}

get siglip2/siglip2_b16_256.npz 24c2c48f69f40ab4635fcb6fb5adf17eefbd1f26198aabf298640230d711b873
get gemma_tokenizer.model 6969e64047744a44bb3abfb5c50f8de0f7ed8b571d5444426ef931f651d1a0ef

if [[ ! -e "$model" ]]; then
    "$work/python/bin/python" convert.py "$work/siglip2_b16_256.npz" "$model"
    # Core ML leaves one file that only its owner can read.
    chmod -R u=rwX,go=rX "$model"
fi
"$work/python/bin/python" tags.py "$work/siglip2_b16_256.npz" "$work/gemma_tokenizer.model"
if [[ -n "$photos" ]]; then
    "$work/python/bin/python" learn.py "$work/siglip2_b16_256.npz" "$photos"
fi
