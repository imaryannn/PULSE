"use client";

import { useEffect, useRef } from "react";
import bands from "./bands.json";
import { glowFragment, glowVertex } from "./glow-shader";
import { tracks, usePlayer } from "./player";

const displayWidth = 1470;
const displayHeight = 956;
const framesPerSecond = 30;

function createProgram(gl: WebGL2RenderingContext) {
  const program = gl.createProgram();
  if (!program) return null;
  for (const [type, source] of [
    [gl.VERTEX_SHADER, glowVertex],
    [gl.FRAGMENT_SHADER, glowFragment],
  ] as const) {
    const shader = gl.createShader(type);
    if (!shader) {
      gl.deleteProgram(program);
      return null;
    }
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    const compiled = gl.getShaderParameter(shader, gl.COMPILE_STATUS);
    if (compiled) gl.attachShader(program, shader);
    gl.deleteShader(shader);
    if (!compiled) {
      gl.deleteProgram(program);
      return null;
    }
  }
  gl.linkProgram(program);
  if (gl.getProgramParameter(program, gl.LINK_STATUS)) return program;
  gl.deleteProgram(program);
  return null;
}

export function EdgeGlow({ mode }: { mode: number }) {
  const surface = useRef<HTMLCanvasElement>(null);
  const { time, index, playing } = usePlayer();
  const playback = useRef({ time, index, playing, mode, sampledAt: 0 });
  const wake = useRef<() => void>(() => {});
  useEffect(() => {
    playback.current = {
      time,
      index,
      playing,
      mode,
      sampledAt: performance.now(),
    };
    wake.current();
  }, [time, index, playing, mode]);

  useEffect(() => {
    const canvas = surface.current;
    if (!canvas) return;
    const gl = canvas.getContext("webgl2", { alpha: true, antialias: false });
    if (!gl) return;
    const program = createProgram(gl);
    if (!program) return;
    gl.useProgram(program);
    const uniform = (name: string) =>
      gl.getUniformLocation(program, "u." + name);
    const geometry = uniform("geometry");
    const rhythm = uniform("rhythm");
    const detail = uniform("detail");
    const light = uniform("light");
    const paint = uniform("paint");
    const motionPreference = matchMedia("(prefers-reduced-motion: reduce)");
    const theme = getComputedStyle(canvas);
    for (const [slot, token, fallback] of [
      ["primary", "--orange", "#ff5c28"],
      ["secondary", "--paper", "#f5ede4"],
    ]) {
      const color = theme.getPropertyValue(token).trim();
      const rgb = Number.parseInt(
        (/^#[0-9a-f]{6}$/i.test(color) ? color : fallback).slice(1),
        16,
      );
      gl.uniform4f(
        uniform(slot),
        (rgb >> 16) / 255,
        ((rgb >> 8) & 255) / 255,
        (rgb & 255) / 255,
        1,
      );
    }
    gl.clearColor(0, 0, 0, 0);

    let visible = false;
    let frameID = 0;
    let lastDraw = 0;
    let phase = 1.28;
    let motionRate = 0.4;
    const filtered = new Float32Array(8);

    function schedule() {
      if (visible && !document.hidden && !frameID)
        frameID = requestAnimationFrame(draw);
    }

    function draw(now: number) {
      frameID = 0;
      if (!visible || document.hidden || !canvas || !gl) return;
      const dt = Math.min(0.075, Math.max(0.001, (now - lastDraw) / 1000));
      lastDraw = now;
      const { index, time, playing, mode, sampledAt } = playback.current;
      const reduced = motionPreference.matches;
      const cursor =
        time +
        (playing && !reduced ? Math.min(0.12, (now - sampledAt) / 1000) : 0);
      const samples = bands[tracks[index].file];
      const samplePosition = Math.min(
        samples.length - 1,
        Math.max(0, cursor * framesPerSecond - 1),
      );
      const first = Math.floor(samplePosition);
      const next = samples[Math.min(first + 1, samples.length - 1)];
      const mix = samplePosition - first;
      const blend = reduced ? 1 : 1 - Math.exp(-24 * dt);
      for (let i = 0; i < filtered.length; i++) {
        const value =
          playing || reduced
            ? (samples[first][i] + (next[i] - samples[first][i]) * mix) / 100
            : 0;
        filtered[i] += (value - filtered[i]) * blend;
      }
      if (playing && !reduced) {
        const drive = 0.31 + 0.48 * filtered[7] + 0.62 * filtered[3];
        motionRate += (drive - motionRate) * (1 - Math.exp(-3 * dt));
        phase += dt * motionRate;
      }
      gl.clear(gl.COLOR_BUFFER_BIT);
      gl.uniform4f(geometry, displayWidth, displayHeight, phase, 1);
      gl.uniform4f(rhythm, filtered[0], filtered[1], filtered[2], filtered[3]);
      gl.uniform4f(detail, filtered[4], filtered[5], filtered[6], 0);
      gl.uniform4f(light, filtered[7], 0.88, 0.75, 0.55);
      gl.uniform4f(paint, 47, 1, mode, 1);
      gl.drawArrays(gl.TRIANGLES, 0, 24);
      if (!reduced && (playing || filtered[7] > 0.001)) schedule();
    }

    function resize() {
      if (!canvas || !gl) return;
      canvas.width = Math.max(1, Math.round(canvas.clientWidth * 0.8));
      canvas.height = Math.max(1, Math.round(canvas.clientHeight * 0.8));
      gl.viewport(0, 0, canvas.width, canvas.height);
      schedule();
    }

    const viewport = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      schedule();
    });
    viewport.observe(canvas);
    const dimensions = new ResizeObserver(resize);
    dimensions.observe(canvas);
    document.addEventListener("visibilitychange", schedule);
    motionPreference.addEventListener("change", schedule);
    wake.current = schedule;
    canvas.dataset.ready = "true";
    return () => {
      viewport.disconnect();
      dimensions.disconnect();
      document.removeEventListener("visibilitychange", schedule);
      motionPreference.removeEventListener("change", schedule);
      cancelAnimationFrame(frameID);
      gl.deleteProgram(program);
      delete canvas.dataset.ready;
      wake.current = () => {};
    };
  }, []);

  return (
    <>
      <canvas className="edge-canvas" ref={surface} aria-hidden="true" />
      <div className="edge-fallback" aria-hidden="true" />
    </>
  );
}
