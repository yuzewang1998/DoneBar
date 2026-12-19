#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
set -eu
cd "${0:A:h}"
dest="${1:-$PWD/build/DoneBar.app}"
mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources"
plutil -lint Info.plist
cp Info.plist "$dest/Contents/"
cp LICENSE "$dest/Contents/Resources/LICENSE"
for lang in en zh-Hans; do
    plutil -lint "$lang.lproj/Localizable.strings"
    mkdir -p "$dest/Contents/Resources/$lang.lproj"
    cp "$lang.lproj/Localizable.strings" "$dest/Contents/Resources/$lang.lproj/"
done
swift Icon.swift "$dest/Contents/Resources/DoneBar.icns"
swiftc -O -target arm64-apple-macos14 Monitor.swift SoundPack.swift DoneBar.swift -o "$dest/Contents/MacOS/DoneBar"
codesign --force --sign - "$dest"
codesign --verify --strict --verbose "$dest"
