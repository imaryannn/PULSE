#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -f Resources/PulseIcon.icns && Resources/PulseIcon.icns -nt Resources/PulseIcon.png ]]; then exit 0; fi
dir="build/PulseIcon.iconset"
mkdir -p "$dir"
for size in 16 32 128 256 512; do
    sips -s format png -z "$size" "$size" Resources/PulseIcon.png --out "$dir/icon_${size}x${size}.png" >/dev/null
    retina=$((size*2))
    sips -s format png -z "$retina" "$retina" Resources/PulseIcon.png --out "$dir/icon_${size}x${size}@2x.png" >/dev/null
done
# ICNS supports PNG payloads directly for these standard representations.
 /usr/bin/python3 - "$dir" <<'PYICON'
import pathlib, struct, sys
folder = pathlib.Path(sys.argv[1])
chunks = []
for typ, name in [('icp4','16x16'),('icp5','32x32'),('icp6','32x32@2x'),('ic07','128x128'),('ic08','256x256'),('ic09','512x512'),('ic10','512x512@2x'),('ic11','16x16@2x'),('ic12','32x32@2x'),('ic13','128x128@2x'),('ic14','256x256@2x')]:
    data = (folder / ('icon_' + name + '.png')).read_bytes()
    chunks.append(typ.encode()+struct.pack('>I',len(data)+8)+data)
body=b''.join(chunks)
pathlib.Path('Resources/PulseIcon.icns').write_bytes(b'icns'+struct.pack('>I',len(body)+8)+body)
PYICON
