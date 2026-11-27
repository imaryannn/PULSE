#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/module-cache
swift_flags=(-swift-version 5 -target arm64-apple-macosx14.4 -O -module-cache-path build/module-cache)
Tests/Audio/run.sh
xcrun swiftc "${swift_flags[@]}" Sources/Lyrics/LyricSheet.swift Tests/Lyrics/main.swift -o build/lyrics-test
build/lyrics-test
xcrun swiftc "${swift_flags[@]}" Sources/NowPlaying/PlayerEvents.swift Sources/NowPlaying/Artwork.swift Tests/NowPlaying/main.swift -o build/player-tests
build/player-tests
if [[ ${1:-} == --metal ]]; then
    xcrun swiftc "${swift_flags[@]}" Tests/Visuals/main.swift -o build/metal-tests
    build/metal-tests
fi
