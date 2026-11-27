#!/usr/bin/env python3
"""Play a known signal through the selected macOS output for a visual acceptance check.

Open the installed PULSE.app and finish Connect Audio first. Enable the effects,
select the display under test, then run this script with --play. Start at a
comfortable output volume. Repeat with headphones or a second output selected.
The fixture is ordinary audio from afplay, so all samples reach PULSE via the HAL.
"""
import argparse
import array
import math
import subprocess
import sys
import tempfile
import time
import wave
from pathlib import Path


RATE = 48000
# name, duration in seconds, oscillator frequency
SECTIONS = (
    ("Silence. The notch should recede and the glow should settle.", 2, 0),
    ("Bass pulses. Look for pulses in the edge glow.", 4, 82),
    ("Midrange swells. Watch the middle spectrum bars.", 3, 940),
    ("Treble bursts. Watch the highlights and upper spectrum bars.", 3, 6300),
    ("Silence. Watch the overlays settle again.", 3, 0),
)


def write_fixture(path):
    with wave.open(str(path), "wb") as output:
        output.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        for _, duration, frequency in SECTIONS:
            pcm = array.array("h")
            for index in range(duration * RATE):
                elapsed = index / RATE
                cycle = elapsed % 0.5
                envelope = min(1, cycle / 0.007) * math.exp(-cycle / 0.12)
                fade = min(1, (duration - elapsed) / 0.02)
                signal = math.sin(2 * math.pi * frequency * elapsed)
                pcm.append(round(3276 * envelope * fade * signal))
            if sys.byteorder != "little":
                pcm.byteswap()
            output.writeframes(pcm.tobytes())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--play", action="store_true", help="play the 15-second fixture on the current macOS output")
    args = parser.parse_args()
    if not args.play:
        parser.print_help()
        return
    with tempfile.TemporaryDirectory(prefix="pulse-live-") as folder:
        path = Path(folder) / "bands.wav"
        write_fixture(path)
        print("PULSE should be connected in its menu bar before playback begins.", flush=True)
        with subprocess.Popen(["/usr/bin/afplay", str(path)]) as player:
            try:
                deadline = time.monotonic()
                for cue, duration, _ in SECTIONS:
                    print(cue, flush=True)
                    deadline += duration
                    time.sleep(max(0, deadline - time.monotonic()))
                    if player.poll() not in (None, 0):
                        raise SystemExit("afplay could not play the fixture on the selected output.")
                if player.wait() != 0:
                    raise SystemExit("afplay exited with an error.")
            finally:
                if player.poll() is None:
                    player.terminate()
        print("Playback finished. Verify that ordinary clicks reach the windows beneath the edge glow.")


if __name__ == "__main__":
    main()
