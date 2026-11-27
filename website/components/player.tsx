"use client";
import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  useState,
} from "react";

const espressoCues = [
  {
    text: "Now he’s thinkin’ ’bout me",
    wordsAt: [0.09, 0.42, 1.0, 1.53, 1.85],
  },
  { text: "Every night, oh", wordsAt: [2.15, 2.57, 3.08] },
  {
    text: "Is it that sweet? I guess so",
    wordsAt: [3.71, 3.91, 4.08, 4.39, 4.96, 5.22, 5.55],
  },
  {
    text: "Say you can’t sleep, baby, I know",
    wordsAt: [5.83, 6.0, 6.29, 6.62, 7.1, 7.57, 7.75],
  },
  { text: "That’s that me espresso", wordsAt: [8.11, 8.49, 8.79, 9.37] },
];

const demoWordOffsets = [
  [0, 0.48, 1.16, 1.6, 2.42],
  [0, 0.7, 1.26, 2.1, 2.65],
  [0, 0.62, 1.28, 2.22, 2.85],
  [0, 0.52, 1.35, 2.23, 3],
];

function demoCues(lines: string[]) {
  return lines.map((text, index) => ({
    text,
    wordsAt: demoWordOffsets[index].map((offset) => index * 6 + offset),
  }));
}

const espresso = {
  title: "Espresso",
  artist: "Sabrina Carpenter",
  file: "espresso",
  duration: 10.30966,
  cues: espressoCues,
} as const;

export const tracks = [
  ...(process.env.NEXT_PUBLIC_HAS_ESPRESSO === "1" ? [espresso] : []),
  {
    title: "Afterglow",
    artist: "Pulse Sessions",
    file: "afterglow",
    duration: 24,
    cues: demoCues([
      "Meet me in the afterglow.",
      "Let the mountains hum.",
      "We drift into colour.",
      "Until the morning comes.",
    ]),
  },
  {
    title: "Blue Hour",
    artist: "Pulse Sessions",
    file: "blue-hour",
    duration: 24,
    cues: demoCues([
      "Leave a light on.",
      "Blue settles on the windows.",
      "The quiet has a rhythm.",
      "Carry it back home.",
    ]),
  },
] as const;

export function formatTime(seconds: number) {
  const total = Math.max(0, Math.floor(seconds));
  return Math.floor(total / 60) + ":" + String(total % 60).padStart(2, "0");
}

type Playback = {
  time: number;
  index: number;
  playing: boolean;
  audible: boolean;
  error: string;
  toggle: () => void;
  sound: () => void;
  playFeatured: () => void;
  skip: (direction: number) => void;
};
const Player = createContext<Playback | null>(null);
export function usePlayer() {
  const state = useContext(Player);
  if (!state) throw new Error("Missing preview player");
  return state;
}
export function getLine(time: number, index: number) {
  const cues = tracks[index].cues;
  const line = Math.max(
    0,
    cues.findLastIndex((cue) => cue.wordsAt[0] <= time),
  );
  const cue = cues[line];
  const words = cue.text.split(" ");
  return { words, line, active: cue.wordsAt.findLastIndex((at) => at <= time) };
}
export function PlayerProvider({ children }: { children: React.ReactNode }) {
  const [time, setTime] = useState(1.7),
    [index, setIndex] = useState(0);
  const [playing, setPlaying] = useState(true),
    [audible, setAudible] = useState(false),
    [error, setError] = useState("");
  const audio = useRef<HTMLAudioElement | null>(null),
    position = useRef(1.7),
    attempt = useRef(0);
  useEffect(() => {
    const query = window.matchMedia("(prefers-reduced-motion: reduce)");
    const respect = () => {
      if (query.matches) {
        attempt.current++;
        audio.current?.pause();
        setPlaying(false);
      }
    };
    respect();
    query.addEventListener("change", respect);
    return () => query.removeEventListener("change", respect);
  }, []);
  useEffect(() => {
    if (!playing) return;
    let last = performance.now(),
      timer: ReturnType<typeof setInterval> | undefined;
    const duration = tracks[index].duration;
    const tick = () => {
      const now = performance.now();
      const media = audio.current;
      position.current =
        audible && media
          ? Math.min(media.currentTime, duration)
          : (position.current + (now - last) / 1000) % duration;
      last = now;
      setTime(position.current);
    };
    const visibility = () => {
      clearInterval(timer);
      if (!document.hidden) {
        last = performance.now();
        tick();
        timer = setInterval(tick, 120);
      }
    };
    visibility();
    document.addEventListener("visibilitychange", visibility);
    return () => {
      clearInterval(timer);
      document.removeEventListener("visibilitychange", visibility);
    };
  }, [playing, audible, index]);
  useEffect(() => {
    document.documentElement.dataset.playing = String(playing);
  }, [playing]);
  const playAudio = useCallback((which: number) => {
    const token = ++attempt.current;
    const media = audio.current ?? new Audio();
    audio.current = media;
    const file = "/audio/" + tracks[which].file + ".mp3";
    if (media.getAttribute("src") !== file) media.src = file;
    media.loop = true;
    media.volume = 0.52;
    media.currentTime =
      position.current >= tracks[which].duration ? 0 : position.current;
    setError("");
    setAudible(true);
    void media.play().catch(() => {
      if (token === attempt.current) {
        setAudible(false);
        setError(
          "Audio couldn’t start. Select the sound control to try again.",
        );
      }
    });
  }, []);
  const stopAudio = () => {
    attempt.current++;
    audio.current?.pause();
  };
  useEffect(
    () => () => {
      attempt.current++;
      audio.current?.pause();
    },
    [],
  );
  function toggle() {
    if (playing) {
      stopAudio();
      setPlaying(false);
    } else {
      setPlaying(true);
      if (audible) playAudio(index);
    }
  }
  function sound() {
    if (audible) {
      stopAudio();
      setAudible(false);
      setError("");
    } else {
      setPlaying(true);
      playAudio(index);
    }
  }
  function playFeatured() {
    if (index === 0 && audible) {
      toggle();
      return;
    }
    position.current = 0;
    setTime(0);
    setIndex(0);
    setPlaying(true);
    playAudio(0);
  }
  function skip(direction: number) {
    const next = (index + direction + tracks.length) % tracks.length;
    position.current = 0;
    setTime(0);
    setIndex(next);
    if (audible && playing) playAudio(next);
  }
  return (
    <Player.Provider
      value={{
        time,
        index,
        playing,
        audible,
        error,
        toggle,
        sound,
        playFeatured,
        skip,
      }}
    >
      {children}
    </Player.Provider>
  );
}
