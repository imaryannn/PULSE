# Pulse launch film

The editable frame generator is `render.py`. It uses the original Pulse logo, wallpaper and Dock artwork from the website, and renders the MacBook, Live Lyrics, Dynamic Notch, and a single Edge Glow treatment frame by frame. The landscape and vertical edits share a timeline with different framing and typography. The Edge Glow runs behind the menu bar text and icons, and the notch is drawn from the native panel’s geometry.

## Render

Requires macOS, Python with Pillow, NumPy and OpenCV, and FFmpeg on PATH. Run these commands from the Pulse project root.

```sh
python3 launch-video/render.py --format landscape
python3 launch-video/render.py --format vertical
```

Both exports are 30 seconds at 60 fps with stereo AAC. The MacBook and desktop are drawn at 2× before camera projection to retain detail during close-ups. Add `--preview` for a contact sheet or `--output /path/to/video.mp4` to name a different output. The default outputs are in `launch-video/output`.

## Soundtrack

“Signal After Dark (Beat Edit)” by Pulse Sessions is the film’s original 30-second percussion track. It contains synthesized kick, claps, hi-hats and drum fills. The beat edit plays once at **112 BPM** and resolves on the final hit at **28.93 seconds**. The sample words on the screen demonstrate timed highlighting against the beat.

Run `python3 launch-video/score.py --beats-only` to regenerate the beat track, cue data and cover artwork. The resulting WAV is the renderer’s default audio source. The original soundtrack and artwork are provided for use with the Pulse launch video, including promotional distribution.

For a different soundtrack, pass `--soundtrack /path/to/audio` with at least 30 consecutive seconds, `--title`, `--artist` and `--cover /path/to/image`. Use `--cue-file` for an optional JSON array of pairs containing a lyric line and its absolute word times. Tempo and rhythmic energy are remeasured on render. Short sources are rejected.

The site has no public address configured in the project. Pass `--url https://your-domain.example` to include a launch URL on the final card.

Barlow Condensed is provided under the SIL Open Font License in `assets/Barlow-OFL.txt`.
