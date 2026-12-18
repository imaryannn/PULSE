import { existsSync } from "node:fs";
import { join } from "node:path";

const localDownload = "/downloads/pulse.dmg";

export const release = {
  version: "1.0",
  supportUpiId: process.env.PULSE_SUPPORT_UPI_ID?.trim() || null,
  requirements: "Apple silicon · macOS 14.4 or later",
  download:
    process.env.NEXT_PUBLIC_DOWNLOAD_URL?.trim() ||
    (existsSync(join(process.cwd(), "public", localDownload)) ? localDownload : null),
  github: process.env.NEXT_PUBLIC_GITHUB_URL?.trim() || null,
};
