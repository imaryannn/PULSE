# Pulse website

The Next.js and TypeScript landing page includes an interactive desktop demo and images captured from the native settings window.

## Run locally

Use Node.js 22 or 24. From this directory:

```sh
npm ci
npm run dev
```

For a release check, run `npm run build` and then `npm run typecheck`. The static site is written to `out/`.

To test the download locally, run `bash ../Scripts/package.sh` on Apple silicon before starting or building the site. It copies `pulse.dmg` into `public/downloads/`.

## Deploy on Vercel

Import the repository and set the **Root Directory** to `website`. Choose the **Next.js** preset. Set these variables at build time, or copy `.env.example` to `.env.local` for local development.

| Variable | Purpose |
| --- | --- |
| `NEXT_PUBLIC_DOWNLOAD_URL` | Public URL of `pulse.dmg`, such as a GitHub Release asset. A local DMG takes over when no URL is provided. With neither, the site directs visitors to build from source. |
| `NEXT_PUBLIC_GITHUB_URL` | Shows links to the public repository. |
| `SITE_URL` | Canonical production origin including HTTPS. Falls back to Vercel’s production URL on Vercel. |

## Demo assets

**Espresso** is the featured demo when the supplied clip and artwork are present at `public/audio/espresso.mp3` and `public/media/espresso-art.png` at build time. These two assets are Git-ignored. Include both in the deployment source to enable the sample and its timed lyrics. **Afterglow** and **Blue Hour** are included in every build. Audio loads on request.

The web shader mirrors the app’s Metal shader, using 30 Hz band snapshots from the native spectrum analyzer. The settings images are native SwiftUI captures.

The interactive desktop uses Pulse’s wallpaper with the original macOS Dock icons cropped from Apple’s reference image. [Apple’s Mac User Guide](https://support.apple.com/en-bh/guide/mac-pro/apd4b7fb731f/mac)

The approved logo is at `../Resources/PulseLogo.png` and the app icon is at `../Resources/PulseIcon.icns`. Geist and Barlow Condensed are self-hosted under the SIL Open Font License, with license texts in `public/fonts/`.
