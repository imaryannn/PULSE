<p align="center">
  <img src="Resources/PulseLogo.png" width="144" alt="Pulse logo" />
</p>

# Pulse for macOS

**Don’t just listen. Feel it.**

Pulse is a free, native menu bar app for **Apple silicon Macs running macOS 14.4 or later**. It brings timed lyrics, sound-reactive lighting, and playback controls to your desktop.

![Pulse desktop with an audio-reactive glow around a MacBook display](docs/screenshots/desktop-demo.jpg)

*Desktop demo from the Pulse launch film.*

## What Pulse does

- **Live Lyrics** shows a dimmed line and lights up the words as playback reaches them. Choose Kinetic, Clean, or Editorial typography and adjust the font, size, colors, position, and timing. The overlay lets clicks pass through and hides when playback pauses.
- **Edge Glow** draws an audio-reactive light around your display. Adjust its motion, spread, brightness, intensity, and colors, or follow the artwork from your connected player.
- **Dynamic Notch** expands below the camera cutout on hover. Connect Spotify or Apple Music for track details and playback controls. On displays without a cutout, Pulse uses a floating pill.

## Screenshots

| Live Lyrics settings | Edge Glow settings | Dynamic Notch settings |
| :---: | :---: | :---: |
| ![Live Lyrics settings with a kinetic text preview and typography controls](website/public/media/studio-lyrics.webp) | ![Edge Glow settings with motion presets and light controls](website/public/media/studio-glow.webp) | ![Dynamic Notch settings with a system playback preview](website/public/media/studio-notch.webp) |

*Captured from Pulse’s native settings window.*

## Install

Build the installer from this repository using Apple’s Command Line Tools. On a Mac with the tools installed, run:

```sh
bash Scripts/package.sh
open build/pulse.dmg
```

1. Drag **PULSE** into **Applications**, then open it from there. The settings window appears and Pulse adds its icon to the menu bar.
2. Choose **Enable System Audio** and grant access for the desktop effects. If the meter stays silent, check **System Settings → Privacy & Security → Screen & System Audio Recording**.
3. For Live Lyrics and playback controls, connect **Spotify** or **Music** from Pulse and allow Automation when macOS asks.

For a macOS launch prompt, see [Apple’s guide to opening apps safely](https://support.apple.com/en-us/102445).

### How lyric timing works

Pulse uses imported LRC files first, then timed lyrics embedded in Apple Music tracks, then synced matches from LRCLIB if lookup is enabled. Enhanced LRC can supply word timestamps. For line-only LRC, Pulse estimates when to highlight each word between line cues. Use **Timing correction** if the words are consistently early or late.

System audio is analyzed in memory through a Core Audio process tap. Pulse does not record it to disk. Optional LRCLIB searches send track metadata, not audio. Turn off **Find timed lyrics on LRCLIB** to use local lyrics only.

## Develop

```sh
bash Scripts/build.sh       # Compile and sign build/PULSE.app
bash Scripts/check.sh       # Audio, timed lyrics, and player checks
bash Scripts/check.sh --metal  # Also check shaders on a Metal-capable Mac
```

The app is written in Swift with AppKit and SwiftUI. One Accelerate FFT feeds the visual effects, and Metal renders the Edge Glow. The build defaults to ad-hoc signing. Set `PULSE_SIGN_IDENTITY` to use a local signing identity.

- [Website](website/README.md) · Next.js product tour, local development, and deployment configuration.
- [Launch film](launch-video/README.md) · Editable renderer, beat-only score, and export commands.
- [Release checklist](docs/release.md) · First push, installer, and website setup.

To profile the FFT and overlays on a real display, run `bash Tests/Desktop/run.sh`. For a live capture check after granting audio access, run `python3 Tests/Audio/check-live.py --play` at a comfortable volume.
