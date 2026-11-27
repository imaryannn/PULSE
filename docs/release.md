# First public release

- Review the files Git will include. The installer, local archives, site builds, and rendered videos are ignored.
- Decide whether to grant an open-source license before adding a root license or describing Pulse as open source. The bundled fonts have their own licenses.
- Run `bash Scripts/check.sh` and `bash Scripts/package.sh` on Apple silicon. Open the disk image and test the app on a fresh macOS account.
- For a public installer, use a Developer ID signing identity and notarize the release. Upload `pulse.dmg` as a GitHub Release asset.
- In the website build, set `NEXT_PUBLIC_DOWNLOAD_URL` to that asset URL, `NEXT_PUBLIC_GITHUB_URL` to the public repository, and `SITE_URL` to the production origin. See the [website setup](../website/README.md).
- Verify the deployed download, settings screenshots, and demo playback from a clean browser session.

When you’re ready to initialize the repository locally:

```sh
git init -b main
git add .
git diff --cached --stat
git commit -m "Initial Pulse release"
```
