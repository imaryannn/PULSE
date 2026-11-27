#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/pulse-audio-tests.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.4 -O \
    -module-cache-path "${TMPDIR:-/tmp}/pulse-audio-module-cache" \
    Sources/Audio/*.swift Tests/Audio/main.swift -o "$scratch/audio-tests"
"$scratch/audio-tests"
