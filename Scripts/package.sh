#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

bash Scripts/build.sh
stage="$(mktemp -d "$PWD/build/pulse-dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

mkdir "$stage/volume"
ditto build/PULSE.app "$stage/volume/PULSE.app"
ln -s /Applications "$stage/volume/Applications"
hdiutil create -volname "Pulse" -srcfolder "$stage/volume" -fs HFS+ -format UDZO "$stage/pulse.dmg"
hdiutil verify "$stage/pulse.dmg"
mkdir -p website/public/downloads
cp "$stage/pulse.dmg" "$stage/web-pulse.dmg"
mv -f "$stage/web-pulse.dmg" website/public/downloads/pulse.dmg
mv -f "$stage/pulse.dmg" build/pulse.dmg
echo "Built $PWD/build/pulse.dmg and updated the website download"
