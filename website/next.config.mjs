import { existsSync } from "node:fs";

/** @type {import('next').NextConfig} */
const config = {
  output: "export",
  images: { unoptimized: true },
  devIndicators: false,
  env: {
    NEXT_PUBLIC_HAS_ESPRESSO: [
      "./public/audio/espresso.mp3",
      "./public/media/espresso-art.png",
    ].every((asset) => existsSync(new URL(asset, import.meta.url))) ? "1" : "0",
  },
};
export default config;
