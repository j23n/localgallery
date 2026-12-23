#!/usr/bin/env bash
# Gets AuraFace, 261 MB, from Hugging Face and turns it into Core ML, once.
# Needs Python 3.11 or newer. Everything it gets has a checksum.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -d models/auraface.mlpackage ]] && exit
mkdir -p models

converter="../../Kit/tools/face-models"
if [[ ! -x models/python/bin/python ]]; then
    python3 -m venv models/python
    models/python/bin/pip install -q --no-cache-dir --disable-pip-version-check --only-binary :all: --require-hashes \
        -r "$converter/requirements.txt"
fi
curl --fail --location --silent --show-error --retry 3 --output models/auraface.onnx \
    "https://huggingface.co/fal/AuraFace-v1/resolve/94ee6ceb788a98a88807db884ae1f00d7e070d23/glintr100.onnx"
echo "a7933ea5330113b01c9b60351d8f4c33003f145d8470ac5f0e52ee2effe25c60  models/auraface.onnx" | shasum -a 256 -c - >/dev/null
models/python/bin/python "$converter/convert.py" models/auraface.onnx 112 models/auraface.mlpackage
rm models/auraface.onnx
