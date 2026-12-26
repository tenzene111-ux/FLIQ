"use client";

import { useEffect, useRef } from "react";
import { GIFT_VIDEO, OLD_GIFT_VIDEO } from "@/lib/gift-video";

// Plays a transparent gift video once, with its sound, over the LIVE. The
// file holds the gift and its transparency side by side (see gift-video.ts);
// a small WebGL program puts them together. The app's copy of the program is
// mobile/shaders/gift_alpha.frag.

const LOAD_LIMIT_MS = 6000; // a gift that hasn't started by then is too late to show

const VERTEX = `
attribute vec2 corner;
varying vec2 p;
void main() {
  p = vec2(corner.x, 1.0 - corner.y);
  gl_Position = vec4(corner * 2.0 - 1.0, 0.0, 1.0);
}`;

const FRAGMENT = `
precision mediump float;
uniform sampler2D video;
varying vec2 p;
const vec2 edge = vec2(0.5 / ${OLD_GIFT_VIDEO.width}.0, 0.5 / ${OLD_GIFT_VIDEO.height}.0);
void main() {
  vec2 atColor = vec2(clamp(p.x * 2.0 / 3.0, edge.x, 2.0 / 3.0 - edge.x), p.y);
  vec2 atAlpha = vec2(clamp(2.0 / 3.0 + p.x / 3.0, 2.0 / 3.0 + edge.x, 1.0 - edge.x), clamp(p.y * 0.5, edge.y, 0.5 - edge.y));
  float alpha = clamp((texture2D(video, atAlpha).g - 0.02) / 0.96, 0.0, 1.0);
  gl_FragColor = vec4(min(texture2D(video, atColor).rgb, vec3(alpha)), alpha);
}`;

function setUp(canvas: HTMLCanvasElement) {
  const gl = canvas.getContext("webgl", { alpha: true, premultipliedAlpha: true });
  if (!gl) throw new Error("No WebGL");
  const program = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, FRAGMENT]] as const) {
    const shader = gl.createShader(type)!;
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error("Gift video program failed");
  gl.useProgram(program);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([0, 0, 1, 0, 0, 1, 1, 1]), gl.STATIC_DRAW);
  const corner = gl.getAttribLocation(program, "corner");
  gl.enableVertexAttribArray(corner);
  gl.vertexAttribPointer(corner, 2, gl.FLOAT, false, 0, 0);
  gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
  for (const [key, value] of [
    [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE],
    [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE],
    [gl.TEXTURE_MIN_FILTER, gl.LINEAR],
    [gl.TEXTURE_MAG_FILTER, gl.LINEAR],
  ]) gl.texParameteri(gl.TEXTURE_2D, key, value);
  return gl;
}

export function GiftVideo({ url, onStart, onDone, onFail }: { url: string; onStart: () => void; onDone: () => void; onFail: () => void }) {
  const canvasRef = useRef<HTMLCanvasElement>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    let frame = 0;
    let started = false;
    let over = false;
    let gl: WebGLRenderingContext | null = null;
    const video = document.createElement("video");
    const finish = (tell: () => void) => {
      if (over) return;
      over = true;
      clearTimeout(limit);
      cancelAnimationFrame(frame);
      tell();
    };
    const fail = () => finish(onFail);
    const limit = setTimeout(fail, LOAD_LIMIT_MS);

    const draw = () => {
      if (over || !gl) return;
      if (video.readyState >= video.HAVE_CURRENT_DATA) {
        try {
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, video);
        } catch {
          return fail(); // the file's host doesn't let this site read it
        }
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        if (!started) {
          started = true;
          clearTimeout(limit);
          onStart();
        }
      }
      frame = requestAnimationFrame(draw);
    };

    video.crossOrigin = "anonymous";
    video.playsInline = true;
    video.volume = 0.8;
    video.onerror = fail;
    video.onended = () => finish(onDone);
    video.src = url;
    // Browsers block sound until the viewer taps the page; play silently then.
    const play = () =>
      video.play().catch((e: unknown) => {
        if (over || video.muted || (e as DOMException)?.name !== "NotAllowedError") return fail();
        video.muted = true;
        return video.play().catch(fail);
      });
    try {
      gl = setUp(canvas);
      play();
      draw();
    } catch {
      // Not straight away: the parent is still setting itself up.
      queueMicrotask(fail);
    }

    return () => {
      over = true;
      clearTimeout(limit);
      cancelAnimationFrame(frame);
      video.pause();
      video.removeAttribute("src");
      video.load();
    };
  }, [url, onStart, onDone, onFail]);

  // Fills the height and stays centred, like in the app.
  return (
    <canvas
      ref={canvasRef}
      data-testid="gift-video"
      width={(GIFT_VIDEO.width * 2) / 3}
      height={GIFT_VIDEO.height}
      className="absolute top-0 left-1/2 h-full max-w-none -translate-x-1/2"
    />
  );
}
