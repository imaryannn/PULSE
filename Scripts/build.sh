#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
project="$PWD"
out="$project/build"
bundle="$out/PULSE.app"
contents="$bundle/Contents"
cache="$out/module-cache"
mkdir -p "$contents/MacOS" "$contents/Resources" "$cache"

# Prefer Xcode when only the older standalone Command Line Tools are selected.
# No Swift packages or network access are required.
if [[ "${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}" == "/Library/Developer/CommandLineTools" ]] \
  && [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi
sdk="$(xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
minimum_os="14.4"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Sources -name '*.swift' | LC_ALL=C sort)
xcrun --sdk macosx swiftc -parse-as-library -swift-version 5 -target "arm64-apple-macosx${minimum_os}" \
    -sdk "$sdk" -module-cache-path "$cache" -O -whole-module-optimization \
    -Xlinker -platform_version -Xlinker macos -Xlinker "$minimum_os" -Xlinker "$sdk_version" \
    -module-name PULSE "${sources[@]}" -o "$out/PULSE-executable"
install -m 755 "$out/PULSE-executable" "$contents/MacOS/PULSE"
cp Resources/Info.plist "$contents/Info.plist"
cp Resources/PulseLogo.png Sources/Visuals/PulseEffects.metal "$contents/Resources/"
cp Resources/PulseIcon.icns "$contents/Resources/"
/usr/bin/ditto Resources/LyricFonts "$contents/Resources/LyricFonts"
# Clear legacy signed helper resources when rebuilding a previously installed bundle.
for obsolete in Resources/PulseIcon.png Resources/SignalRibbon.png MacOS/PULSETranscriber Resources/ggml-base-q5_1.bin Resources/ggml-small-q5_1.bin Resources/Whisper-LICENSE.txt; do
    if [[ -f "$contents/$obsolete" ]]; then unlink "$contents/$obsolete"; fi
done
/usr/bin/codesign --force --sign "${PULSE_SIGN_IDENTITY:--}" --options runtime \
    --entitlements Resources/PULSE.entitlements "$bundle"
/usr/bin/codesign --verify --strict --verbose=2 "$bundle"
echo "Built $bundle"
