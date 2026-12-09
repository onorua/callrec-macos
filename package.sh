#!/bin/sh
# Package an existing app without installing it or changing its signature.
set -eu
cd "$(dirname "$0")"
app=${1:-build/CallRec.app}
codesign --verify --strict "$app"
test -s "$app/Contents/Resources/ggml-large-v3-turbo-q8_0.bin"
test -s "$app/Contents/Resources/ggml-silero-v5.1.2.bin"
test -s "$app/Contents/Resources/AppIcon.icns"
archs=$(lipo -archs "$app/Contents/MacOS/CallRec" | tr ' ' '-')
name="CallRec-macOS-$archs.dmg"
mkdir -p dist
work=$(mktemp -d dist/.package.XXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir "$work/volume"
ditto "$app" "$work/volume/CallRec.app"
ln -s /Applications "$work/volume/Applications"
hdiutil create -volname CallRec -srcfolder "$work/volume" -fs HFS+ -format UDZO "$work/$name"
hdiutil verify "$work/$name"
mv "$work/$name" "dist/$name"
(cd dist && shasum -a 256 "$name" > "$name.sha256")
printf 'Created dist/%s\n' "$name"
