import type { Metadata, Viewport } from "next";
import "lenis/dist/lenis.css";
import "./globals.css";

const domain =
  process.env.SITE_URL ||
  (process.env.VERCEL_PROJECT_PRODUCTION_URL
    ? "https://" + process.env.VERCEL_PROJECT_PRODUCTION_URL
    : undefined);
const title = "PULSE for Mac — Make more of the notch.";
const description =
  "Bring playback, a calendar, timers, a teleprompter, and local file edits to the notch on your Mac. Free for Apple silicon.";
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
        alt: "PULSE desktop preview with sound-reactive effects and live lyrics.",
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
    icon: { url: "/media/pulse-mark.svg", type: "image/svg+xml", sizes: "any" },
    apple: "/icon.png",
  },
};
export const viewport: Viewport = {
  themeColor: "#141210",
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
