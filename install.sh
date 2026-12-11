#!/bin/sh
set -eu
if [ "$(uname -s)" != Darwin ]; then
    echo 'CallRec requires macOS 15 or later.' >&2
    exit 1
fi
cd "$(dirname "$0")"
cmake -S . -B build -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
cmake --build build --target CallRec --parallel
codesign --force --sign "${CALLREC_SIGN_IDENTITY:--}" build/CallRec.app/Contents/Helpers/CallRecModels
codesign --force --sign "${CALLREC_SIGN_IDENTITY:--}" build/CallRec.app
app="$HOME/Applications/CallRec.app"
/bin/sh cmake/install-bundle.sh build/CallRec.app "$app"
open "$app"
