"use client";
import { useEffect, useRef, useState } from "react";
import { gsap } from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import Lenis from "lenis";
import { Bars, Icon } from "./icons";
import { Dock, LyricLine, MenuBar, Notch, Wallpaper } from "./desktop";
import { EdgeGlow } from "./edge-glow";
import { formatTime, tracks, usePlayer } from "./player";

gsap.registerPlugin(ScrollTrigger);
const chapters = [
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
    copy: "Hover or tap the notch. Pause, skip, or go back a track.",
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
export function ProductTour() {
  const trackRef = useRef<HTMLElement>(null),
    sticky = useRef<HTMLDivElement>(null),
    controller = useRef<ScrollTrigger | null>(null),
    scroller = useRef<Lenis | null>(null);
  const [chapter, setChapter] = useState(0),
    [mode, setMode] = useState(0),
    [style, setStyle] = useState(0),
    [task, setTask] = useState(0),
    [note, setNote] = useState("A small thought for later…"),
    [expanded, setExpanded] = useState(false);
  const active = useRef(0),
    manualMode = useRef(false),
    manualNotch = useRef(false);
  function switchScene(next: number) {
    if (active.current === next) return;
    active.current = next;
    manualMode.current = false;
    manualNotch.current = false;
    setChapter(next);
    setExpanded(next === 2);
  }
  useEffect(() => {
    const track = trackRef.current,
      stage = sticky.current;
    if (!track || !stage) return;
    const mm = gsap.matchMedia();
    mm.add("(prefers-reduced-motion: no-preference)", () => {
      const lenis = new Lenis({
        anchors: true,
        duration: 0.76,
        smoothWheel: true,
      });
      scroller.current = lenis;
      const raf = (seconds: number) => lenis.raf(seconds * 1000);
      lenis.on("scroll", ScrollTrigger.update);
      gsap.ticker.add(raf);
      gsap.from(".studio-heading", {
        y: 28,
        duration: 0.75,
        ease: "power2.out",
        scrollTrigger: {
          trigger: ".studio-heading",
          start: "top 90%",
          once: true,
        },
        clearProps: "transform",
      });
      return () => {
        gsap.ticker.remove(raf);
        lenis.destroy();
        scroller.current = null;
      };
    });
    mm.add(
      "(prefers-reduced-motion: no-preference) and (min-height: 560px)",
      () => {
        track.dataset.scrollTour = "true";
        const timeline = gsap.timeline({
          scrollTrigger: {
            trigger: track,
            start: "top top",
            end: () =>
              "+=" + Math.max(1, track.offsetHeight - stage.offsetHeight),
            invalidateOnRefresh: true,
            scrub: 0.32,
            onUpdate: (self) => {
              const progress = Math.min(3.999, self.progress * 4),
                next = Math.floor(progress);
              switchScene(next);
              if (next === 1 && !manualMode.current)
                setMode(Math.min(2, Math.floor((progress - 1) * 3)));
            },
          },
        });
        controller.current = timeline.scrollTrigger ?? null;
        timeline
          .to(".tour-display .wallpaper", {
            scale: 1.065,
            xPercent: -1.1,
            duration: 1,
            ease: "none",
          })
          .to(".tour-display .wallpaper", {
            scale: 1.13,
            xPercent: 1,
            duration: 1,
            ease: "sine.inOut",
          })
          .to(".tour-display .wallpaper", {
            scale: 1.02,
            xPercent: 0,
            duration: 2,
            ease: "sine.inOut",
          });
        return () => {
          controller.current = null;
          delete track.dataset.scrollTour;
        };
      },
    );
    const obs = new IntersectionObserver(([entry]) => {
      stage.dataset.visible = String(entry.isIntersecting);
    });
    obs.observe(stage);
    const followHash = () => {
      const name = window.location.hash.slice(1);
      const index = chapters.findIndex((c) => c.id === name);
      if (name === "features") {
        switchScene(0);
        return;
      }
      if (index < 0) return;
      select(index);
      if (!controller.current) track.scrollIntoView({ block: "start" });
    };
    followHash();
    window.addEventListener("hashchange", followHash);
    document.fonts?.ready.then(() => {
      if (track.isConnected) ScrollTrigger.refresh();
    });
    return () => {
      window.removeEventListener("hashchange", followHash);
      obs.disconnect();
      mm.revert();
    };
  }, []);
  useEffect(() => {
    if (chapter !== 2 || matchMedia("(prefers-reduced-motion: reduce)").matches)
      return;
    const timeout = setTimeout(() => {
      if (!manualNotch.current) setExpanded(false);
    }, 4800);
    return () => clearTimeout(timeout);
  }, [chapter]);
  function select(i: number) {
    const trigger = controller.current;
    if (trigger) {
      const target =
        trigger.start + ((trigger.end - trigger.start) * (i + 0.08)) / 4;
      if (scroller.current)
        scroller.current.scrollTo(target, { immediate: true });
      else window.scrollTo({ top: target, behavior: "instant" });
    }
    switchScene(i);
  }
  function showNotch(value: boolean) {
    manualNotch.current = true;
    setExpanded(value);
  }
  const scene = chapters[chapter];
  return (
    <section
      className="tour-track"
      id="features"
      ref={trackRef}
      aria-label="Interactive Pulse desktop"
    >
      <div className="tour-sticky" ref={sticky}>
        <div className="tour-inner wrap">
          <nav className="chapter-rail" aria-label="Product demonstrations">
            {chapters.map((c, i) => (
              <button
                key={c.id}
                onClick={() => select(i)}
                aria-pressed={i === chapter}
                aria-controls="pulse-desktop-preview"
              >
                <span />
                {c.name}
              </button>
            ))}
          </nav>
          <div className="tour-viewport" id="pulse-desktop-preview">
            <div className="macbook">
              <div className="macbook-lid">
                <div
                  className={"tour-display scene-" + scene.id + " mode-" + mode}
                >
                  <Wallpaper priority />
                  <div className="photo-tone" />
                  <EdgeGlow mode={chapter === 1 ? mode : 0} />
                  <MenuBar
                    name={
                      chapter === 3
                        ? ["Editor", "Browser", "Notes"][task]
                        : "Finder"
                    }
                  />
                  <Notch expanded={expanded} onExpanded={showNotch} />
                  {chapter === 3 && (
                    <WorkWindow task={task} note={note} onNote={setNote} />
                  )}
                  <div
                    className="lyric-layer"
                    aria-hidden={chapter !== 0 && chapter !== 3}
                  >
                    <OnscreenLyrics style={style} />
                  </div>
                  <Dock />
                </div>
              </div>
              <div className="macbook-base" aria-hidden="true" />
            </div>
          </div>
          <PreviewTransport />
          <div className="scene-notes">
            <div className="scene-copy" key={scene.id}>
              <h2>{scene.headline}</h2>
              <p>{scene.copy}</p>
            </div>
            {chapter === 0 ? (
              <Options
                label="Lyric style"
                options={["Kinetic", "Clean", "Editorial"]}
                value={style}
                onChange={setStyle}
              />
            ) : chapter === 1 ? (
              <Options
                label="Motion pattern"
                options={modes}
                value={mode}
                onChange={(i) => {
                  manualMode.current = true;
                  setMode(i);
                }}
              />
            ) : chapter === 2 ? (
              <button
                className="try-notch"
                onClick={() => showNotch(!expanded)}
                aria-pressed={expanded}
              >
                <Icon name="cursor" size={16} />
                {expanded ? "Tuck away the controls" : "Try the notch"}
              </button>
            ) : (
              <Options
                label="Desktop activity"
                options={activities}
                value={task}
                onChange={setTask}
              />
            )}
          </div>
        </div>
      </div>
    </section>
  );
}
const panels = [
  {
    name: "Edge Glow",
    id: "glow",
    copy: "Adjust the thickness, softness and intensity. Pull a palette from your album artwork or pick your own.",
  },
  {
    name: "Live Lyrics",
    id: "lyrics",
    copy: "Choose your typefaces, word sizes and colours. Import a timed LRC file or let Pulse find a match.",
  },
  {
    name: "Dynamic Notch",
    id: "notch",
    copy: "Connect Spotify or Music for album artwork, playback controls and track information.",
  },
];
export function StudioGallery() {
  const [active, setActive] = useState(0);
  const panel = panels[active];
  return (
    <section className="studio">
      <div className="wrap studio-layout">
        <h2 className="studio-heading">
          Your music. <br />
          Your rules.
        </h2>
        <div
          className="studio-tabs"
          role="group"
          aria-label="Pulse settings panels"
        >
          {panels.map((p, i) => (
            <button
              key={p.id}
              onClick={() => setActive(i)}
              aria-pressed={active === i}
            >
              <Icon
                name={i === 0 ? "edge" : i === 1 ? "lyrics" : "notch"}
                size={18}
              />
              {p.name}
            </button>
          ))}
        </div>
        <figure className="studio-figure">
          <div className="native-window">
            <div className="titlebar" aria-hidden="true">
              <i />
              <i />
              <i />
              <span>PULSE</span>
            </div>
            <img
              width="1516"
              height="1090"
              loading="lazy"
              src={"/media/studio-" + panel.id + ".webp"}
              alt={"Native " + panel.name + " settings in Pulse for macOS"}
            />
          </div>
          <figcaption>{panel.copy}</figcaption>
        </figure>
      </div>
    </section>
  );
}
