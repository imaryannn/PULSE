import type { Metadata, Viewport } from "next";
import "lenis/dist/lenis.css";
import "./globals.css";

const domain =
  process.env.SITE_URL ||
  (process.env.VERCEL_PROJECT_PRODUCTION_URL
    ? "https://" + process.env.VERCEL_PROJECT_PRODUCTION_URL
    : undefined);
const title = "Pulse for Mac — Don’t just listen. Feel it.";
const description =
  "Bring music to life across your Mac with synced lyrics, audio-reactive edge lighting, and playback controls tucked beneath the notch. Free for Apple silicon.";
export const metadata: Metadata = {
  metadataBase: new URL(domain || "http://localhost:3000"),
  title,
  description,
  applicationName: "Pulse",
  alternates: domain ? { canonical: "/" } : undefined,
  openGraph: {
    type: "website",
    siteName: "Pulse",
    title,
    description,
    url: domain,
    images: [
      {
        url: "/media/social.jpg",
        width: 1200,
        height: 630,
        alt: "Pulse — Don’t just listen. Feel it. A music-reactive Mac desktop.",
      },
    ],
  },
  twitter: {
    card: "summary_large_image",
    title,
    description,
    images: ["/media/social.jpg"],
  },
  icons: {
    icon: { url: "/icon.png", type: "image/png", sizes: "64x64" },
    apple: "/media/pulse-icon.png",
  },
};
export const viewport: Viewport = {
  themeColor: "#0D0C0B",
  colorScheme: "dark",
};
export default function Layout({
  children,
}: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <head>
        <link
          rel="preload"
          href="/fonts/barlow-condensed-latin-800-normal.woff2"
          as="font"
          type="font/woff2"
          crossOrigin="anonymous"
        />
      </head>
      <body>{children}</body>
    </html>
  );
}
