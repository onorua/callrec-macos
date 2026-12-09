#!/bin/sh
set -eu
if [ "$(uname -s)" != Darwin ]; then
    echo 'CallRec requires macOS 15 or later.' >&2
    exit 1
fi
cd "$(dirname "$0")"
cmake -S . -B build -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
cmake --build build --target CallRec --parallel
# Signing the whole bundle also seals the model and Info.plist. Install before
# requesting permissions so TCC sees the app at its normal location.
codesign --force --sign "${CALLREC_SIGN_IDENTITY:--}" build/CallRec.app
mkdir -p "$HOME/Applications"
ditto build/CallRec.app "$HOME/Applications/CallRec.app"
# ditto merges existing bundles; drop the old model no longer in the resource seal.
rm -f "$HOME/Applications/CallRec.app/Contents/Resources/ggml-base.bin"
codesign --verify --strict "$HOME/Applications/CallRec.app"
open "$HOME/Applications/CallRec.app"
