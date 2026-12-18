"use client";
import { useEffect, useRef, useState } from "react";
import Lenis from "lenis";
import { Bars, Icon } from "./icons";
import { Dock, LyricLine, MenuBar, Notch, Wallpaper, islandDemoPages, type IslandDemoPage } from "./desktop";
import { EdgeGlow } from "./edge-glow";
import { formatTime, tracks, usePlayer } from "./player";

const chapters = [
  { id: "workspace", name: "Workspace", headline: "The new PULSE workspace.", copy: "The actual Mac app, with dedicated spaces for everyday tools, local file edits, and audio effects." },
  { id: "tools", name: "Quick Tools", headline: "Everyday tools at a hover.", copy: "Open the Calendar, start a timer or stopwatch, or read a script. These are native PULSE views rendered with sample data." },
  { id: "files", name: "File Actions", headline: "Drop a file on your Island.", copy: "A real PULSE File Actions preview. The actions adapt to the file, and the Mac app leaves your original untouched." },
  {
    id: "lyrics",
    name: "Live Lyrics",
    headline: "Every word. Every feeling.",
    copy: "Timed LRC follows Spotify or Music. Choose a lyric style.",
  },
  {
    id: "edge",
    name: "Edge Glow",
    headline: "Let the sound escape.",
    copy: "Bass shapes the pulse. Change the way light travels around the frame.",
  },
  {
    id: "notch",
    name: "Dynamic Notch",
    headline: "Music, right where it belongs.",
    copy: "Hover or tap the Island, click Tools, then pick a card. No gestures needed.",
  },
  {
    id: "work",
    name: "At work",
    headline: "Built for everyday listening.",
    copy: "Open a note and type. The lyrics let your clicks pass through.",
  },
];
const modes = ["Aurora", "Orbit", "Ripple"],
  activities = ["Code", "Browse", "Write"];
export function FeaturedTrack() {
  const { index, playing, audible, playFeatured } = usePlayer();
  const active = index === 0 && audible && playing;
  const track = tracks[0];

  return (
    <div className="featured-track">
      <button
        className="listen-button"
        type="button"
        aria-label={
          active ? `Pause ${track.title}` : `Play ${track.title} by ${track.artist}`
        }
        onClick={playFeatured}
      >
        <Icon name={active ? "pause" : "play"} size={14} />
        <span>
          {track.title} <small>· {track.artist}</small>
        </span>
      </button>
    </div>
  );
}
function Options({
  label,
  options,
  value,
  onChange,
}: {
  label: string;
  options: string[];
  value: number;
  onChange: (i: number) => void;
}) {
  return (
    <div className="options" role="group" aria-label={label}>
      {options.map((v, i) => (
        <button key={v} aria-pressed={value === i} onClick={() => onChange(i)}>
          {v}
        </button>
      ))}
    </div>
  );
}
function WorkWindow({
  task,
  note,
  onNote,
}: {
  task: number;
  note: string;
  onNote: (v: string) => void;
}) {
  return (
    <div className="work-window">
      <div className="titlebar">
        <i />
        <i />
        <i />
        <span>{["Studio.swift", "Field Journal", "Quick Note"][task]}</span>
      </div>
      {task === 0 ? (
        <pre>
          <code>
            <b>import</b> SwiftUI{"\n\n"}
            <b>struct</b> Studio: View &#123;{"\n"} <b>var</b> body: some View
            &#123;{"\n"} Text(<em>&quot;After hours&quot;</em>){"\n"} &#125;
            {"\n"}&#125;
          </code>
        </pre>
      ) : task === 1 ? (
        <article className="journal">
          <div />
          <section>
            <small>Field Journal</small>
            <h3>After the show</h3>
            <p>The last chord hangs in the room.</p>
          </section>
        </article>
      ) : (
        <label className="note">
          <strong>On my mind</strong>
          <textarea
            aria-label="Try typing with Pulse lyrics visible"
            value={note}
            onChange={(e) => onNote(e.target.value)}
          />
        </label>
      )}
    </div>
  );
}
function PreviewTransport() {
  const { playing, audible, toggle, sound, index, time, error } = usePlayer();
  return (
    <div className="transport-strip">
      <div className="track-info">
        <Bars />
        <span>{tracks[index].title}</span>
        <span className="artist"> / {tracks[index].artist}</span>
      </div>
      <time>
        {formatTime(time)} / {formatTime(tracks[index].duration)}
      </time>
      <div className="deck-controls">
        <button
          aria-label={playing ? "Pause visual preview" : "Play visual preview"}
          onClick={toggle}
        >
          <Icon name={playing ? "pause" : "play"} size={14} />
        </button>
        <button
          aria-label="Preview sound"
          aria-pressed={audible}
          onClick={sound}
        >
          <Icon name={audible ? "volume" : "muted"} size={16} />
          <span>Sound {audible ? "on" : "off"}</span>
        </button>
      </div>
      {error && <small role="status">{error}</small>}
    </div>
  );
}
function OnscreenLyrics({ style }: { style: number }) {
  const { time, index, playing } = usePlayer();
  return (
    <div
      className={
        "onscreen-lyrics " +
        (style === 1 ? "clean " : style === 2 ? "editorial " : "") +
        (playing ? "" : "stopped")
      }
    >
      <LyricLine time={time} index={index} />
    </div>
  );
}
const nativeWorkspace = [
  { name: "Overview", asset: "workspace-overview", alt: "PULSE Overview, with Island and Audio & Effects sections" },
  { name: "Quick Tools", asset: "workspace-tools", alt: "PULSE Quick Tools workspace with direct Calendar, Timer, Stopwatch, and Teleprompter buttons" },
  { name: "File Actions", asset: "workspace-files", alt: "PULSE File Actions workspace with dedicated Image, PDF, and Video options" },
];
const nativeTools = [
  { name: "Launcher", asset: "island-tools-native", alt: "PULSE Quick Tools launcher in the black Island" },
  { name: "Calendar", asset: "island-calendar-native", alt: "PULSE Calendar month view in the black Island" },
  { name: "Timer", asset: "island-timer-native", alt: "PULSE countdown timer, with presets and start and reset controls" },
  { name: "Stopwatch", asset: "island-stopwatch-native", alt: "PULSE Stopwatch with elapsed time and lap controls" },
  { name: "Teleprompter", asset: "island-prompter-native", alt: "PULSE Teleprompter with sample script and reading controls" },
];
const filePreview = { asset: "island-files-native", alt: "PULSE File Actions for a sample image, including preview, convert, resize, and crop" };

export function ProductTour() {
  const trackRef = useRef<HTMLElement>(null);
  const [chapter, setChapter] = useState(0);
  const [workspace, setWorkspace] = useState(0);
  const [tool, setTool] = useState(0);
  const [mode, setMode] = useState(0);
  const [style, setStyle] = useState(0);
  const [task, setTask] = useState(0);
  const [note, setNote] = useState("A small thought for later…");
  const [expanded, setExpanded] = useState(false);
  const [notchPage, setNotchPage] = useState<IslandDemoPage | null>(null);
  const scene = chapters[chapter];
  const native = scene.id === "workspace" ? nativeWorkspace[workspace]
    : scene.id === "tools" ? nativeTools[tool] : scene.id === "files" ? filePreview : null;

  useEffect(() => {
    let lenis: Lenis | undefined;
    if (!matchMedia("(prefers-reduced-motion: reduce)").matches) {
      lenis = new Lenis({ anchors: true, autoRaf: true, duration: 0.76 });
    }
    const followHash = () => {
      const name = window.location.hash.slice(1);
      const index = chapters.findIndex((item) => item.id === name);
      if (index < 0) return;
      setChapter(index);
      setExpanded(false);
      setNotchPage(null);
      trackRef.current?.scrollIntoView({ block: "start" });
    };
    followHash();
    window.addEventListener("hashchange", followHash);
    return () => { lenis?.destroy(); window.removeEventListener("hashchange", followHash); };
  }, []);

  return (
    <section className="tour-track pulse-native-tour" id="features" ref={trackRef} aria-label="Interactive Pulse desktop">
      <div className="tour-sticky" data-visible="true">
        <div className="tour-inner wrap">
          <nav className="chapter-rail" aria-label="Product demonstrations">
            {chapters.map((item, index) => (
              <button key={item.id} onClick={() => { setChapter(index); setExpanded(false); setNotchPage(null); }}
                aria-pressed={index === chapter} aria-controls="pulse-desktop-preview"><span />{item.name}</button>
            ))}
          </nav>
          <div className="tour-viewport" id="pulse-desktop-preview">
            <div className="macbook">
              <div className="macbook-lid">
                <div className={"tour-display scene-" + scene.id + " mode-" + mode + (native ? " with-native" : "")}>
                  <Wallpaper priority />
                  <div className="photo-tone" />
                  {!native && <EdgeGlow mode={scene.id === "edge" ? mode : 0} />}
                  <MenuBar name={scene.id === "work" ? ["Editor", "Browser", "Notes"][task] : "Finder"} />
                  {native ? (
                    <img key={native.asset} className={"native-in-mac " + (scene.id === "workspace" ? "native-workspace" : "native-island")}
                      src={`/media/${native.asset}.png`} alt={native.alt} decoding="async" />
                  ) : (
                    <>
                      <Notch key={scene.id} expanded={expanded} onExpanded={setExpanded} interactive={scene.id === "notch"} selectedPage={notchPage} onPage={setNotchPage} />
                      {scene.id === "work" && <WorkWindow task={task} note={note} onNote={setNote} />}
                      <div className="lyric-layer" aria-hidden={scene.id !== "lyrics" && scene.id !== "work"}><OnscreenLyrics style={style} /></div>
                    </>
                  )}
                  <Dock />
                </div>
              </div>
              <div className="macbook-base" aria-hidden="true" />
            </div>
          </div>
          {!native && <PreviewTransport />}
          {scene.id === "notch" && (
            <div className="island-demo-controls">
              <Options label="Choose an Island preview" options={islandDemoPages.map(({ name }) => name)}
                value={expanded && notchPage ? islandDemoPages.findIndex(({ id }) => id === notchPage) : -1}
                onChange={(index) => { setNotchPage(islandDemoPages[index].id); setExpanded(true); }} />
            </div>
          )}
          <div className="scene-notes">
            <div className="scene-copy" key={scene.id}><h2>{scene.headline}</h2><p>{scene.copy}</p>
              {native && <a className="native-full-link" href={`/media/${native.asset}.png`} target="_blank" rel="noreferrer">View native capture ↗</a>}
            </div>
            {scene.id === "workspace" ? <Options label="Workspace pages" options={nativeWorkspace.map((item) => item.name)} value={workspace} onChange={setWorkspace} />
              : scene.id === "tools" ? <Options label="Native Island tools" options={nativeTools.map((item) => item.name)} value={tool} onChange={setTool} />
              : scene.id === "lyrics" ? <Options label="Lyric style" options={["Kinetic", "Clean", "Editorial"]} value={style} onChange={setStyle} />
              : scene.id === "edge" ? <Options label="Motion pattern" options={modes} value={mode} onChange={setMode} />
              : scene.id === "notch" ? (
                  <button className="try-notch" onClick={() => { if (expanded) setNotchPage(null); setExpanded(!expanded); }} aria-pressed={expanded}><Icon name="cursor" size={16} />{expanded ? "Tuck away the controls" : "Try the notch"}</button>
                )
              : scene.id === "work" ? <Options label="Desktop activity" options={activities} value={task} onChange={setTask} />
              : null}
          </div>
        </div>
      </div>
    </section>
  );
}
const studioScreens = [
  { name: "Overview", asset: "workspace-overview.png", copy: "The PULSE home screen brings music, files, and tools into one Mac app." },
  { name: "Quick Tools", asset: "workspace-tools.png", copy: "Open Calendar, Timer, Stopwatch, or Teleprompter right from Studio." },
  { name: "File Actions", asset: "workspace-files.png", copy: "Pick an image, PDF, or video and edit it right on your Mac." },
  { name: "Music & Notch", asset: "studio-notch-current.png", copy: "Set up playback and the Dynamic Notch from the native settings." },
];

export function StudioGallery() {
  const [active, setActive] = useState(0);
  const screen = studioScreens[active];
  const src = `/media/${screen.asset}`;
  return (
    <section className="pulse-studio-section" id="studio" aria-labelledby="studio-title">
      <div className="pulse-shell pulse-studio-layout">
        <div className="pulse-studio-content">
          <div className="pulse-studio-intro">
            <p className="pulse-kicker">The native Mac app</p>
            <h2 id="studio-title">Inside PULSE Studio.</h2>
            <p>The Island is there when you need it. Studio gives you the full window for choosing tools, editing files, and fine-tuning audio effects.</p>
          </div>
          <div className="pulse-studio-rail">
            <Options label="PULSE app screenshots" options={studioScreens.map(({ name }) => name)} value={active} onChange={setActive} />
            <a href={src} target="_blank" rel="noreferrer">View full screenshot ↗</a>
          </div>
        </div>
        <figure className="pulse-studio-capture">
          <img src={src} width="1780" height="1080" loading="lazy" decoding="async" alt={`Native PULSE Studio: ${screen.name}`} />
          <figcaption aria-live="polite"><span>{screen.name}</span><span>{screen.copy}</span></figcaption>
        </figure>
      </div>
    </section>
  );
}
