<p align="center">
  <img src="Resources/PulseIcon.png" width="96" alt="PULSE app icon" />
</p>

# PULSE for macOS

**Your music, quick tools, and file actions. All from your Mac’s notch.**

PULSE is a free, native menu bar app for **Apple silicon Macs on macOS 14.4 or later**. Hover at the top of your screen for playback or everyday utilities, and drag a file there to edit or convert it. It works on displays with or without a physical notch.

[Explore PULSE ↗](https://feelpulse.vercel.app/)

![PULSE Studio overview with the Quick Tools, File Actions, and Music & Notch pages in the sidebar](docs/screenshots/studio-overview.png)

## Meet the Island

| When you… | PULSE lets you… |
| --- | --- |
| **Play music** | See artwork and progress and control Spotify or Apple Music. For other system audio, see a live spectrum. |
| **Need a quick tool** | Open Calendar, Timer, Stopwatch, or Teleprompter without opening a separate window. When no audio is playing, Quick Tools replaces the player. |
| **Drop a file** | Preview it or pick actions for its type, right inside the Island. |

Hover to expand the Island. Swipe left or right with two fingers to move between tools, or open one from Quick Tools. Move the pointer away to collapse it. A running timer or stopwatch keeps going.

- **Calendar:** Browse the month and see events for the selected day after granting Calendar access. PULSE doesn’t edit events.
- **Timer & Stopwatch:** Start or pause a countdown, or track elapsed time and record laps.
- **Teleprompter:** Paste or type a script, adjust scroll speed and text size, and mirror the text when you need to.

### File Actions

Drop multiple files at once, or choose them in Studio. Mixed selections are grouped into Images, PDFs, and Videos; switch groups without losing the other files. Open an individual file for crop, trim, or page-specific edits.

| Drop a… | Actions |
| --- | --- |
| **Image** | Preview, batch convert to PNG or JPEG, resize by percentage, combine ordered images into one PDF, or crop individual images with freeform handles and aspect-ratio presets. |
| **PDF** | Merge PDFs in your chosen order, batch split or export all pages as PNG or JPEG, or extract and rotate selected pages from individual PDFs. |
| **Video** | Trim individual videos with a thumbnail filmstrip and draggable handles, batch extract MP3 audio, or batch export MP4 using H.264 or HEVC, with a 720p option. |

**Fit My Upload:** Set an exact maximum in KB or MB for images or PDFs (including batches). Choose JPEG or PNG, and optionally exact pixel dimensions with center crop or padding. Every saved copy is checked against the byte limit; if it cannot fit, PULSE explains why. PDFs try text-preserving compression first, with optional image-only fallback. Original files remain intact.

Exports run on your Mac, leave the originals untouched, and create new files. Video and audio exports need FFmpeg (`brew install ffmpeg` if you use Homebrew).

## Inside PULSE Studio

Studio brings Music & Notch, Live Lyrics, Edge Glow, Quick Tools, and File Actions together. Open it from the PULSE menu bar icon.

- **Live Lyrics** highlights words as the track plays. Pick a typography style and customize the font, position, size, colors, and timing. The overlay doesn’t intercept clicks and hides when playback pauses.
- **Edge Glow** traces your screen with light that reacts to audio. Choose your own colors or follow the album artwork, and adjust the brightness, spread, intensity, and motion.

### The Island in action

| Quick Tools | File Actions |
| :---: | :---: |
| ![Expanded Island showing Calendar, Timer, Stopwatch, and Teleprompter](docs/screenshots/island-quick-tools.png) | ![Expanded Island showing Preview, Save PNG, Resize Image, and Crop Image for a sample file](docs/screenshots/island-file-actions.png) |

[See the Music & Notch settings](docs/screenshots/studio-music-and-notch.png)

## Install and set up

Get the installer from the [PULSE website](https://feelpulse.vercel.app/), or build it locally with Apple’s Xcode or Command Line Tools:

```sh
bash Scripts/package.sh
open build/pulse.dmg
```

1. Drag **PULSE** into **Applications** and open it. Find the PULSE icon in your menu bar.
2. For audio-reactive effects, choose **Enable System Audio** and grant access when asked. If the meter stays silent, check **System Settings → Privacy & Security → Screen & System Audio Recording**. You can skip this for Quick Tools and File Actions.
3. For track details, playback controls, and Live Lyrics, connect **Spotify** or **Apple Music** in PULSE and allow Automation when prompted.
4. To show events in the Island, open **Calendar → Enable Calendar Access** and grant permission.

If macOS blocks a copy you downloaded and trust, follow [Apple’s guide to opening apps safely](https://support.apple.com/en-us/102445).

### Lyrics and privacy

PULSE tries imported LRC files first, then timed lyrics embedded in Apple Music tracks, then synced matches from LRCLIB if you’ve enabled lookup. Enhanced LRC can supply word timestamps. For line-only files, PULSE estimates word timing between line cues. Use **Timing correction** if the highlight consistently leads or lags the track.

A Core Audio process tap analyzes system audio in memory without recording it to disk. Optional LRCLIB searches send track metadata, not audio. You can turn off **Find timed lyrics on LRCLIB** to keep lyric sources local.

## Develop

```sh
bash Scripts/build.sh       # Builds and signs build/PULSE.app
```

PULSE uses Swift, AppKit, and SwiftUI. Accelerate analyzes the audio spectrum, and Metal renders Edge Glow. The build uses ad-hoc signing by default; set `PULSE_SIGN_IDENTITY` to use a local signing identity.

[Website development](website/README.md) · [Release checklist](docs/release.md)
