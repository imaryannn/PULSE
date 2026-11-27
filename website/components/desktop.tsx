"use client";
import { useEffect, useId, useRef, useState } from "react";
import { Icon } from "./icons";
import bands from "./bands.json";
import { formatTime, getLine, tracks, usePlayer } from "./player";

export function LyricLine({
  time,
  index,
  className = "",
}: {
  time: number;
  index: number;
  className?: string;
}) {
  const { words, line, active } = getLine(time, index);
  return (
    <span className={"lyric-line " + className} key={index + "-" + line}>
      {words.map((word, i) => (
        <span
          key={i}
          className={
            (i <= active ? "lit " : "dim ") +
            (i === words.length - 1 ? "last-word" : i === 0 ? "first-word" : "")
          }
        >
          {word}
          {i < words.length - 1 ? " " : ""}
        </span>
      ))}
    </span>
  );
}
// Matches the 326 × 132 pt expanded NotchFace on a 179 pt camera housing.
const notchFacePath =
  "M68 4C71 4 73 2 73 0H253C253 2 255 4 258 4H318C323 4 326 7 326 12V113C326 124.59 318.41 132 307 132H19C7.41 132 0 124.59 0 113V12C0 7 3 4 8 4Z";

export function Notch({
  expanded,
  onExpanded,
}: {
  expanded: boolean;
  onExpanded: (value: boolean) => void;
}) {
  const [hover, setHover] = useState(false);
  const open = expanded || hover;
  const panel = useId();
  const trigger = useRef<HTMLButtonElement>(null);
  const hide = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const { time, index, skip, toggle, playing } = usePlayer();
  const { duration, title, artist, file } = tracks[index];
  const samples = bands[file];
  const frame = samples[Math.min(samples.length - 1, Math.floor(time * 30))];

  useEffect(() => () => clearTimeout(hide.current), []);

  function close() {
    clearTimeout(hide.current);
    onExpanded(false);
    setHover(false);
  }

  return (
    <div
      className={"notch " + (open ? "expanded" : "")}
      onPointerEnter={(event) => {
        if (event.pointerType !== "mouse") return;
        clearTimeout(hide.current);
        setHover(true);
      }}
      onPointerLeave={(event) => {
        if (event.pointerType !== "mouse") return;
        hide.current = setTimeout(() => setHover(false), 120);
      }}
      onKeyDown={(event) => {
        if (event.key === "Escape") {
          close();
          trigger.current?.focus();
        }
      }}
    >
      <button
        ref={trigger}
        type="button"
        className="notch-trigger"
        aria-label={open ? "Close Dynamic Notch" : "Open Dynamic Notch"}
        aria-expanded={open}
        aria-controls={panel}
        onClick={() => (open ? close() : onExpanded(true))}
      >
        <span />
      </button>
      <div className="notch-panel" id={panel} inert={!open}>
        <svg
          className="np-face"
          viewBox="0 0 326 132"
          preserveAspectRatio="none"
          aria-hidden="true"
        >
          <path d={notchFacePath} />
        </svg>
        <div className="np-track">
          <span className="album" data-track={file} aria-hidden="true" />
          <div>
            <strong>{title}</strong>
            <small>{artist}</small>
          </div>
          <span className="np-wave" aria-hidden="true">
            {frame.slice(0, 6).map((band, i) => {
              const strength = playing ? band / 100 : 0;
              return (
                <i
                  key={i}
                  style={{
                    height:
                      "calc(" +
                      (2 + 19 * Math.sqrt(strength)) +
                      " * var(--np-unit))",
                    opacity: 0.55 + 0.45 * strength,
                  }}
                />
              );
            })}
          </span>
        </div>
        <div className="np-rail" aria-hidden="true">
          <i style={{ transform: "scaleX(" + time / duration + ")" }} />
        </div>
        <div className="transport">
          <small>{formatTime(time)}</small>
          <button
            type="button"
            onClick={() => skip(-1)}
            aria-label="Previous demo track"
          >
            <Icon name="previous" />
          </button>
          <button
            type="button"
            onClick={toggle}
            aria-label={playing ? "Pause demo track" : "Play demo track"}
          >
            <Icon name={playing ? "pause" : "play"} />
          </button>
          <button
            type="button"
            onClick={() => skip(1)}
            aria-label="Next demo track"
          >
            <Icon name="next" />
          </button>
          <small>−{formatTime(duration - time)}</small>
        </div>
      </div>
    </div>
  );
}
export function MenuBar({ name = "Finder" }: { name?: string }) {
  return (
    <div className="mac-menu" aria-hidden="true">
      <Icon name="apple" />
      <b>{name}</b>
      <span>File</span>
      <span>Edit</span>
      <span>View</span>
      <span>Go</span>
      <span>Window</span>
      <div />
      <Icon name="signal" />
      <Icon name="wifi" />
      <Icon name="battery" />
      <span>9:41 AM</span>
    </div>
  );
}
export function Dock() {
  return <div className="dock" aria-hidden="true" />;
}
export function Wallpaper({ priority = false }: { priority?: boolean }) {
  return (
    <picture className="wallpaper">
      <source media="(max-width: 640px)" srcSet="/media/feedback-small.webp" />
      <img
        src="/media/feedback.webp"
        alt=""
        width="1942"
        height="809"
        loading={priority ? "eager" : "lazy"}
        fetchPriority={priority ? "high" : "auto"}
      />
    </picture>
  );
}
