#!/usr/bin/env bash
# Tests the package on Linux: with SyncKit at the commit that Package.swift
# pins, and Automerge's core built from source (SyncKit's
# tools/automerge-linux). Needs Swift, Rust, zlib1g-dev and libsqlcipher-dev.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -z "${SYNCKIT_PATH:-}" ]; then
  revision=$(sed -n 's/.*synckit.git", revision: "\(.*\)").*/\1/p' Package.swift)
  export SYNCKIT_PATH="$PWD/.build/synckit"
  [ -d "$SYNCKIT_PATH" ] || git clone -q https://github.com/j23n/synckit.git "$SYNCKIT_PATH"
  git -C "$SYNCKIT_PATH" checkout -q "$revision"
fi
"$SYNCKIT_PATH/tools/automerge-linux/setup.sh"
[ -e Packages/automerge-swift ] || swift package edit automerge-swift --path "$SYNCKIT_PATH/Packages/automerge-swift"
swift test "$@"
