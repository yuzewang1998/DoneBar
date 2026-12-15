#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "${0:A:h}"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
name="DoneBar-${version}-arm64.dmg"
mkdir -p build
stage=$(mktemp -d "$PWD/build/dmg.XXXXXXXX")
trap '/bin/rm -rf -- "$stage"' EXIT

# Only include a newly built app and the drag-to-install shortcut.
mkdir "$stage/volume"
./build.sh "$stage/volume/DoneBar.app"
ln -s /Applications "$stage/volume/Applications"
hdiutil create -volname DoneBar -fs HFS+ -format UDZO \
    -srcfolder "$stage/volume" "$stage/$name"
hdiutil verify "$stage/$name"
mv "$stage/$name" "build/$name"
(cd build && shasum -a 256 "$name" > "$name.sha256")
echo "Created build/$name and build/$name.sha256 (ad hoc signature, no notarization)."
