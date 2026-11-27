type IconName =
  | "signal"
  | "apple"
  | "download"
  | "lyrics"
  | "edge"
  | "notch"
  | "volume"
  | "muted"
  | "pause"
  | "play"
  | "previous"
  | "next"
  | "chevron"
  | "wifi"
  | "battery"
  | "sliders"
  | "desktop"
  | "github"
  | "check"
  | "cursor";

const shapes: Record<IconName, React.ReactNode> = {
  signal: (
    <path
      d="M1 12h4.2l3.1-6.4 3.3 13.7 3.4-15.7 3.3 8.4H23"
      strokeWidth="1.9"
    />
  ),
  apple: (
    <path
      fill="currentColor"
      stroke="none"
      d="M17.54 12.65c-.03-2.63 2.15-3.91 2.25-3.97-1.24-1.81-3.17-2.06-3.85-2.08-1.62-.16-3.19.97-4.01.97-.83 0-2.09-.95-3.46-.92-1.77.03-3.43 1.06-4.34 2.66-1.89 3.26-.48 8.05 1.32 10.69.9 1.29 1.94 2.72 3.31 2.67 1.34-.06 1.84-.86 3.46-.86 1.6 0 2.07.86 3.47.83 1.43-.02 2.34-1.29 3.2-2.59 1.04-1.49 1.46-2.95 1.48-3.02-.04-.01-2.8-1.06-2.83-4.38ZM14.9 4.89c.72-.9 1.21-2.12 1.07-3.36-1.04.05-2.35.71-3.1 1.59-.66.77-1.26 2.04-1.1 3.23 1.17.09 2.37-.6 3.13-1.46Z"
    />
  ),
  download: (
    <>
      <path d="M12 3v12m-4-4 4 4 4-4M5 16v4h14v-4" />
    </>
  ),
  lyrics: (
    <>
      <path d="M4 5h16M4 10h11M4 15h7M15 19v-6l5-1v5" />
      <ellipse cx="13.5" cy="19" rx="1.7" ry="1.2" />
      <ellipse cx="18.5" cy="17" rx="1.7" ry="1.2" />
    </>
  ),
  edge: (
    <>
      <rect x="2.5" y="4" width="19" height="15" rx="3" />
      <path d="M6 11V7.5h4M18 12v3.5h-4" />
    </>
  ),
  notch: (
    <>
      <rect x="2.5" y="4" width="19" height="15" rx="3" />
      <path d="M8 4v2.5A1.5 1.5 0 0 0 9.5 8h5A1.5 1.5 0 0 0 16 6.5V4" />
    </>
  ),
  muted: (
    <>
      <path d="M3 9h4l5-4v14l-5-4H3zM16 9l5 6m0-6-5 6" />
    </>
  ),
  volume: (
    <>
      <path d="M3 9h4l5-4v14l-5-4H3zM16 8a6 6 0 0 1 0 8m3-11a10 10 0 0 1 0 14" />
    </>
  ),
  play: <path fill="currentColor" stroke="none" d="m7 4 13 8-13 8z" />,
  pause: (
    <path fill="currentColor" stroke="none" d="M6.5 4h4v16h-4zm7 0h4v16h-4z" />
  ),
  previous: (
    <>
      <path fill="currentColor" stroke="none" d="m18 4-11 8 11 8z" />
      <path d="M6 5v14" />
    </>
  ),
  next: (
    <>
      <path fill="currentColor" stroke="none" d="m6 4 11 8-11 8z" />
      <path d="M18 5v14" />
    </>
  ),
  chevron: <path d="m6 9 6 6 6-6" />,
  wifi: (
    <>
      <path d="M2 8a16 16 0 0 1 20 0M5.5 12a11 11 0 0 1 13 0M9 15.5a5 5 0 0 1 6 0" />
      <circle cx="12" cy="19" r="1" fill="currentColor" />
    </>
  ),
  battery: (
    <>
      <rect x="2" y="7" width="18" height="10" rx="2" />
      <path d="M22 10v4M5 10h12v4H5z" fill="currentColor" />
    </>
  ),
  sliders: (
    <>
      <path d="M3 6h4m5 0h9M3 12h10m5 0h3M3 18h4m6 0h8" />
      <circle cx="9" cy="6" r="2" />
      <circle cx="15" cy="12" r="2" />
      <circle cx="10" cy="18" r="2" />
    </>
  ),
  desktop: (
    <>
      <rect x="2" y="3.5" width="20" height="14" rx="2" />
      <path d="M8 21h8m-4-3.5V21" />
    </>
  ),
  github: (
    <path
      fill="currentColor"
      stroke="none"
      d="M12 2a10 10 0 0 0-3.16 19.49c.5.09.68-.22.68-.48v-1.87c-2.78.6-3.37-1.18-3.37-1.18-.46-1.16-1.11-1.47-1.11-1.47-.91-.62.07-.61.07-.61 1 .07 1.53 1.03 1.53 1.03.89 1.53 2.34 1.09 2.91.83.09-.65.35-1.09.64-1.34-2.22-.25-4.55-1.11-4.55-4.94 0-1.09.39-1.99 1.03-2.69-.1-.25-.45-1.27.1-2.65 0 0 .84-.27 2.75 1.02a9.6 9.6 0 0 1 5 0c1.91-1.29 2.75-1.02 2.75-1.02.55 1.38.2 2.4.1 2.65.64.7 1.03 1.6 1.03 2.69 0 3.84-2.34 4.69-4.57 4.94.36.31.68.92.68 1.85v2.76c0 .27.18.57.69.48A10 10 0 0 0 12 2z"
    />
  ),
  check: <path d="m4 12 5 5L20 6" />,
  cursor: <path d="M4 2.5 20.5 13l-8 .9-3.6 7z" />,
};
export function Icon({
  name,
  size = 20,
  className = "",
}: {
  name: IconName;
  size?: number;
  className?: string;
}) {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.65"
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
    >
      {shapes[name]}
    </svg>
  );
}
export function Mark() {
  return (
    <span className="mark">
      <img src="/media/pulse-logo.png" width={49} height={49} alt="Pulse" />
    </span>
  );
}
export function Bars() {
  return (
    <span className="bars" aria-hidden="true">
      {[4, 11, 17, 9, 14, 6].map((h, i) => (
        <i
          key={i}
          style={{ height: h + "px", animationDelay: -(i * 0.24) + "s" }}
        />
      ))}
    </span>
  );
}
