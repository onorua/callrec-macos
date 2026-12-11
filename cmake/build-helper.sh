#!/bin/sh
set -eu
pkg=$1 scratch=$2 output=$3
shift 3
set -- --package-path "$pkg" --scratch-path "$scratch" --configuration release --disable-automatic-resolution "$@"
swift build "$@" --product CallRecModels
bin=$(swift build "$@" --show-bin-path)
cp "$bin/CallRecModels" "$output"
