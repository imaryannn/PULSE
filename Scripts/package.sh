#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

bash Scripts/build.sh
stage="$(mktemp -d "$PWD/build/pulse-dmg.XXXXXX")"
mount="$stage/mounted"
mounted=0
cleanup() {
    if [[ "$mounted" == 1 ]]; then
        hdiutil detach "$mount" >/dev/null 2>&1 || return
    fi
    rm -rf "$stage"
}
trap cleanup EXIT

mkdir "$stage/volume"
ditto build/PULSE.app "$stage/volume/PULSE.app"
ln -s /Applications "$stage/volume/Applications"
cp Resources/PulseIcon.icns "$stage/volume/.VolumeIcon.icns"
# Set the custom-icon flag on the disk image root; -srcfolder does not preserve it.
hdiutil create -volname "Pulse" -srcfolder "$stage/volume" -fs HFS+ -format UDRW "$stage/editable.dmg"
mkdir "$mount"
hdiutil attach -nobrowse -noautoopen -mountpoint "$mount" "$stage/editable.dmg"
mounted=1
xcrun SetFile -a C "$mount"
hdiutil detach "$mount"
mounted=0
hdiutil convert "$stage/editable.dmg" -format UDZO -o "$stage/pulse.dmg"
hdiutil verify "$stage/pulse.dmg"
mkdir -p website/public/downloads
cp "$stage/pulse.dmg" "$stage/web-pulse.dmg"
mv -f "$stage/web-pulse.dmg" website/public/downloads/pulse.dmg
mv -f "$stage/pulse.dmg" build/pulse.dmg
echo "Built $PWD/build/pulse.dmg and updated the website download"
