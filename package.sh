#!/bin/sh
# Package an existing app without installing it or changing its signature.
set -eu
cd "$(dirname "$0")"
app=${1:-build/CallRec.app}
codesign --verify --deep --strict "$app"
test -x "$app/Contents/Helpers/CallRecModels"
if [ -n "$(find "$app" \( -name '*.bin' -o -name '*.mlmodel*' -o -name '*.safetensors' \) -print)" ]; then
    echo 'Refusing to package model weights in CallRec.app' >&2; exit 1
fi
test -s "$app/Contents/Resources/AppIcon.icns"
for manifest in whisper-v1.txt community-1-v1.txt; do
    cmp "resources/$manifest" "$app/Contents/Resources/$manifest"
done
slices=$(lipo -archs "$app/Contents/MacOS/CallRec")
for arch in $slices; do lipo "$app/Contents/Helpers/CallRecModels" -verify_arch "$arch"; done
archs=$(printf '%s' "$slices" | tr ' ' '-')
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
