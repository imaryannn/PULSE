#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out="build/profile"
mkdir -p "$out"
cp Sources/Visuals/PulseEffects.metal "$out/"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macosx14.4 -module-cache-path build/module-cache -parse-as-library Sources/Audio/*.swift Sources/Visuals/*.swift Sources/NowPlaying/*.swift Sources/Lyrics/LyricSheet.swift Sources/Lyrics/LyricsController.swift Sources/Lyrics/SyncedLyricsLookup.swift Sources/Lyrics/LyricAppearance.swift Sources/App/Preferences.swift Tests/Desktop/Profile.swift -o "$out/desktop-profile"
"$out/desktop-profile"
