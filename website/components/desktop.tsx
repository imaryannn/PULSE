"use client";
import { useEffect, useId, useRef, useState, type CSSProperties } from "react";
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
export const islandDemoPages = [
  { id: "music", name: "Music", height: 154, asset: "" },
  { id: "tools", name: "Quick Tools", height: 152, asset: "island-tools-native" },
  { id: "calendar", name: "Calendar", height: 395, asset: "island-calendar-native" },
  { id: "timer", name: "Timer", height: 238, asset: "island-timer-native" },
  { id: "stopwatch", name: "Stopwatch", height: 265, asset: "island-stopwatch-native" },
  { id: "prompter", name: "Teleprompter", height: 348, asset: "island-prompter-native" },
  { id: "files", name: "File Actions", height: 210, asset: "island-files-native" },
] as const;
export type IslandDemoPage = (typeof islandDemoPages)[number]["id"];
const directToolPages = islandDemoPages.filter(({ id }) =>
  id === "calendar" || id === "timer" || id === "stopwatch" || id === "prompter"
);

// Match the app’s shared 500 pt Island, anchored to the 179 × 32 pt camera.
export function Notch({
  expanded,
  onExpanded,
  interactive = false,
  selectedPage,
  onPage,
}: {
  expanded: boolean;
  onExpanded: (value: boolean) => void;
  interactive?: boolean;
  selectedPage?: IslandDemoPage | null;
  onPage?: (value: IslandDemoPage | null) => void;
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
  const page = interactive ? selectedPage ?? (playing ? "music" : "tools") : "music";
  const pageIndex = Math.max(0, islandDemoPages.findIndex((item) => item.id === page));
  const item = islandDemoPages[pageIndex];
  const nextPage = islandDemoPages[(pageIndex + 1) % islandDemoPages.length];
  const previousPage = islandDemoPages[(pageIndex + islandDemoPages.length - 1) % islandDemoPages.length];
  const ratio = Math.max(0, Math.min(1, time / duration));

  useEffect(() => () => clearTimeout(hide.current), []);

  function close() {
    clearTimeout(hide.current);
    onExpanded(false);
    setHover(false);
    onPage?.(null);
  }

  return (
    <div
      className="notch"
      data-open={open}
      data-page={page}
      data-silent={interactive && !playing}
      style={{ "--np-height": item.height } as CSSProperties}
      onPointerEnter={(event) => {
        if (event.pointerType !== "mouse") return;
        clearTimeout(hide.current);
        setHover(true);
      }}
      onPointerLeave={(event) => {
        if (event.pointerType !== "mouse") return;
        hide.current = setTimeout(() => {
          setHover(false);
          if (!expanded) onPage?.(null);
        }, 140);
      }}
      onKeyDown={(event) => {
        if (event.key === "Escape") { close(); trigger.current?.focus(); }
        if (open && interactive && (event.key === "ArrowRight" || event.key === "ArrowLeft")) {
          event.preventDefault();
          onPage?.(event.key === "ArrowRight" ? nextPage.id : previousPage.id);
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
      <div className="np-compact" aria-hidden="true">
        <span className="album" data-track={file} />
        <span className="np-wave">
          {frame.slice(0, 4).map((band, i) => (
            <i key={i} style={{ transform: `scaleY(${playing ? 0.2 + 0.8 * band / 100 : 0.2})` }} />
          ))}
        </span>
      </div>
      <div className="notch-panel" id={panel} inert={!open}>
        {page === "music" ? (
          <div className="np-music np-page">
            <span className="album" data-track={file} aria-hidden="true" />
            <div className="np-track">
              <strong>{title}</strong>
              <small>{artist}</small>
            </div>
            <div className="np-rail" aria-hidden="true"><i style={{ transform: `scaleX(${ratio})` }} /></div>
            <div className="np-times" aria-hidden="true">
              <small>{formatTime(time)}</small>
              <small>−{formatTime(duration - time)}</small>
            </div>
            <div className="transport">
              <button type="button" onClick={() => skip(-1)} aria-label="Previous demo track"><Icon name="previous" /></button>
              <button type="button" onClick={toggle} aria-label={playing ? "Pause demo track" : "Play demo track"}><Icon name={playing ? "pause" : "play"} /></button>
              <button type="button" onClick={() => skip(1)} aria-label="Next demo track"><Icon name="next" /></button>
            </div>
          </div>
        ) : (
          <img key={page} className="np-native-page np-page" width="1000" height={item.height * 2}
            src={`/media/${item.asset}.png`} alt={`Native PULSE ${item.name} preview`} />
        )}
        {interactive && page === "tools" && (
          <div className="np-tool-hitboxes" role="group" aria-label="Open a tool in the Island">
            {directToolPages.map((tool) => (
              <button key={tool.id} type="button" aria-label={`Open ${tool.name} preview`}
                onClick={() => onPage?.(tool.id)} />
            ))}
          </div>
        )}
        {interactive && (page === "music" ? (
          <button type="button" className="np-tools-entry" onClick={() => onPage?.("tools")}>
            Tools <Icon name="chevron" />
          </button>
        ) : (
          <>
            <button type="button" className="np-page-arrow" data-back="true"
              onClick={() => onPage?.(page === "tools" ? "music" : "tools")}
              aria-label={page === "tools" ? "Back to Music" : "Back to Quick Tools"}>
              <Icon name="chevron" />
            </button>
            <button type="button" className="np-page-arrow"
              onClick={() => onPage?.(nextPage.id)} aria-label={`Next Island preview: ${nextPage.name}`}>
              <Icon name="chevron" />
            </button>
          </>
        ))}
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
