#!/bin/sh
# Install a fresh signed bundle. Never merge obsolete resources into its seal.
set -eu
app=$2
parent=$(dirname "$app")
mkdir -p "$parent"
stage=$(mktemp -d "$parent/.callrec-install.XXXXXX")
cleanup() {
    if [ -e "$stage/old.app" ] && [ ! -e "$app" ]; then mv "$stage/old.app" "$app" || return; fi
    rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
ditto "$1" "$stage/new.app"
codesign --verify --deep --strict "$stage/new.app"
if [ -e "$app" ]; then mv "$app" "$stage/old.app"; fi
mv "$stage/new.app" "$app"
