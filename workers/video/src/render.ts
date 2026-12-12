import { execFile } from "node:child_process";
import { readdir, readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { promisify } from "node:util";
import opentype from "opentype.js";
import { outroCaption, spoken, wrap, written, type Scene } from "../../../apps/web/src/modules/blog-video/script.ts";

// Makes the Short with free tools only (Q-85): Piper for the voice (public-domain LJ Speech),
// FFmpeg for the picture. Whiteboard style: a white board, the post's cover photo slowly zooming,
// and each scene's words written on line by line in a hand-lettering font; the words on the
// board are the captions. 1080 x 1920, 30 frames a second.

const run = promisify(execFile);
const WIDTH = 1080;
const HEIGHT = 1920;
const NAVY = "0x0c2352";
const RED = "0xd01d21";
const FONT = process.env.VIDEO_FONT ?? "/opt/video/fonts/PatrickHand-Regular.ttf";
const VOICE = process.env.PIPER_VOICE ?? "/opt/video/voices/en_US-ljspeech-medium.onnx";
const PIPER = process.env.PIPER_BIN ?? "/opt/video/piper/piper";
const MUSIC_DIR = process.env.VIDEO_MUSIC_DIR ?? "/opt/video/music";
const LOGO = process.env.VIDEO_LOGO ?? "/opt/video/logo.png";

async function duration(file: string) {
  const { stdout } = await run("ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", file]);
  return Number.parseFloat(stdout.trim());
}

async function speak(text: string, wav: string) {
  await new Promise<void>((resolve, reject) => {
    const child = execFile(PIPER, ["--model", VOICE, "--output_file", wav], (error) => (error ? reject(error) : resolve()));
    child.stdin?.end(text);
  });
}

async function downloadCover(url: string | null, dir: string) {
  const cloudinary = Boolean(url && /^https:\/\/res\.cloudinary\.com\//.test(url));
  // Live: Cloudinary photos only. Test mode on a local copy also takes the sample posts' photos.
  const testMode = Boolean(process.env.VIDEO_TEST_OUTPUT) && !process.env.RENDER;
  if (!url || (!cloudinary && !(testMode && url.startsWith("https://")))) return null;
  // A Cloudinary resize, so the worker never fetches a huge original.
  const sized = cloudinary ? url.replace("/upload/", "/upload/c_fill,w_1000,h_620,q_auto,f_jpg/") : url;
  const response = await fetch(sized);
  if (!response.ok) return null;
  const file = join(dir, "cover.jpg");
  await writeFile(file, new Uint8Array(await response.arrayBuffer()));
  return file;
}

/** The first music file in the music folder, and its credit line (from "name.credit.txt"), if any. */
export async function pickMusic(): Promise<{ file: string; credit: string | null } | null> {
  const names = await readdir(MUSIC_DIR).catch(() => [] as string[]);
  const tracks = names.filter((name) => /\.(mp3|m4a|wav)$/i.test(name)).sort();
  if (tracks.length === 0) return null;
  const track = tracks[Math.floor(Math.random() * tracks.length)];
  const creditFile = names.find((name) => name === `${track.replace(/\.[^.]+$/, "")}.credit.txt`);
  const credit = creditFile ? (await import("node:fs/promises")).readFile(join(MUSIC_DIR, creditFile), "utf8").then((text) => text.trim() || null) : null;
  return { file: join(MUSIC_DIR, track), credit: await credit };
}

const HAND_SVG = process.env.VIDEO_HAND ?? "/opt/video/hand.svg";
/** Where the marker's tip sits in the hand picture, at its drawn size. */
const TIP = { x: 24, y: 24 };
/** The font, read once, to measure text exactly (opentype.js, MIT licence). */
let font: opentype.Font | null = null;
/** How far below the top of a line its baseline sits, at this size. */
function baseline(size: number) {
  font ??= opentype.loadSync(FONT);
  return Math.round((font.ascender / font.unitsPerEm) * size);
}

/** How wide text is drawn at this size, from the font's own letter widths. */
function measure(text: string, size: number) {
  font ??= opentype.loadSync(FONT);
  return font.getAdvanceWidth(text, size);
}

/**
 * A line split into coloured runs: the q's in "Biqbaq" stand out in the other brand colour, so
 * they are not mistaken for g's (owner's request, 2026-12-02).
 */
export function colourRuns(line: string, colour: string): { text: string; colour: string }[] {
  const accent = colour === RED ? NAVY : RED;
  const runs: { text: string; colour: string }[] = [];
  const brand = /biqbaq/gi;
  let last = 0;
  for (const match of line.matchAll(brand)) {
    const at = match.index ?? 0;
    if (at > last) runs.push({ text: line.slice(last, at), colour });
    for (const letter of match[0]) {
      const runColour = letter.toLowerCase() === "q" ? accent : colour;
      const previous = runs[runs.length - 1];
      if (previous && previous.colour === runColour && previous.text && at >= last) previous.text += letter;
      else runs.push({ text: letter, colour: runColour });
    }
    last = at + match[0].length;
  }
  if (last < line.length) runs.push({ text: line.slice(last), colour });
  return runs;
}
const WRITE_SECONDS_PER_LETTER = 0.045;
const PHOTO = { x: 40, y: 200, w: 1000, h: 620 };

let handPng: Promise<string> | null = null;
/** The hand, drawn once from Biqbaq's own SVG. */
function hand(dir: string) {
  handPng ??= run("ffmpeg", ["-y", "-v", "error", "-i", HAND_SVG, join(dir, "..", "biqbaq-hand.png")]).then(() => join(dir, "..", "biqbaq-hand.png"));
  return handPng;
}

interface Stroke {
  /** Text to write, or null for a red bar (an underline). */
  text: string | null;
  x: number;
  y: number;
  width: number;
  size: number;
  colour: string;
  start: number;
  end: number;
}

/** Where the hand is during one part of the scene, as FFmpeg expressions of "p" (0 to 1). */
interface Segment {
  start: number;
  end: number;
  x: (p: string) => string;
  y: (p: string) => string;
}

const ICON_DIR = process.env.VIDEO_ICONS ?? "/opt/video/icons";
const ICON_SIZE = 520;

/** A Lucide icon as a navy marker drawing, rendered once at full size (not scaled up from 24px). */
async function iconPng(name: string, dir: string) {
  const svg = (await readFile(join(ICON_DIR, `${name}.svg`), "utf8"))
    .replace(/<!--[\s\S]*?-->/g, "")
    .replace(/width="24"/, `width="${ICON_SIZE}"`)
    .replace(/height="24"/, `height="${ICON_SIZE}"`)
    .replace(/stroke="currentColor"/g, 'stroke="#0c2352"')
    .replace(/stroke-width="2"/, 'stroke-width="1.4"');
  const svgFile = join(dir, `icon-${name}.svg`);
  const png = join(dir, `icon-${name}.png`);
  await writeFile(svgFile, svg);
  await run("ffmpeg", ["-y", "-v", "error", "-i", svgFile, png]);
  return png;
}

/** A sweep over an area: the hand zigzags down it while moving across. */
const sweep = (start: number, end: number, area: { x: number; y: number; w: number; h: number }, zigzags: number): Segment => ({
  start,
  end,
  x: (p) => `${area.x}+${area.w}*${p}-${TIP.x}`,
  y: (p) => `${area.y}+${area.h}*(0.5+0.45*sin(${p}*${(zigzags * Math.PI * 2).toFixed(2)}))-${TIP.y}`,
});

/** The hand's position: within each segment in turn, off the board otherwise. */
function handPath(segments: Segment[]) {
  const pick = (axis: "x" | "y", otherwise: string) =>
    segments.reduceRight((rest, segment) => {
      const p = `((t-${segment.start.toFixed(2)})/${(segment.end - segment.start).toFixed(2)})`;
      return `if(between(t,${segment.start.toFixed(2)},${segment.end.toFixed(2)}),${segment[axis](p)},${rest})`;
    }, otherwise);
  return { x: pick("x", `${WIDTH + 60}`), y: pick("y", "0") };
}

/** The red underline under a point's most important word, placed by estimating letter widths. */
function keywordBar(lines: string[], strokes: Stroke[], keyword: string | null | undefined, start: number): Stroke | null {
  if (!keyword) return null;
  const pattern = new RegExp(`\\b${keyword.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`, "i");
  const index = lines.findIndex((line) => pattern.test(line));
  if (index < 0) return null;
  const line = strokes[index];
  const at = lines[index].search(pattern);
  const word = lines[index].slice(at, at + keyword.length);
  return {
    text: null, x: Math.round(line.x + measure(lines[index].slice(0, at), line.size)), y: line.y + Math.round(line.size * 1.2),
    width: Math.max(40, Math.round(measure(word, line.size))), size: 9, colour: RED, start, end: start + 0.35,
  };
}

/**
 * One scene, as a whiteboard animation (owner's requests, 2026-12-02): the hand sketches the
 * post's photo (title scene) or draws the point's icon, writes each line left to right, underlines
 * the title, the point's key word and the link in red, then wipes the board for the next point.
 * The words on the board are the captions.
 */
async function sceneClip(scene: Scene, index: number, dir: string, cover: string | null, slug: string) {
  const wav = join(dir, `voice-${index}.wav`);
  await speak(spoken(scene.text), wav);
  const voice = await duration(wav);

  const shown = scene.kind === "outro" ? `${written(scene.text)}\n${outroCaption()}` : written(scene.text);
  const size = scene.kind === "title" ? 92 : 76;
  const lines = shown.split("\n").flatMap((part) => wrap(part, scene.kind === "title" ? 18 : 22));
  const lineHeight = Math.round(size * 1.25);
  const icon = scene.kind === "point" && scene.icon ? await iconPng(scene.icon, dir).catch(() => null) : null;
  const picture = icon ? "icon" : cover ? "photo" : null;
  const top = picture ? 900 : Math.round((HEIGHT - lines.length * lineHeight) / 2 - 80);
  const sketching = picture === "photo" && scene.kind === "title";
  const segments: Segment[] = [];

  // First the picture: the photo sketched (title), or the point's icon drawn.
  let clock = 0.2;
  const iconArea = { x: Math.round((WIDTH - ICON_SIZE) / 2), y: PHOTO.y + Math.round((PHOTO.h - ICON_SIZE) / 2), w: ICON_SIZE, h: ICON_SIZE };
  if (sketching) {
    segments.push(sweep(0, 2.6, PHOTO, 2.6 * 1.43));
    clock = 3.5;
  } else if (icon) {
    segments.push(sweep(0.2, 1.6, iconArea, 3));
    clock = 1.9;
  }

  // Then the writing, line by line, and the red underlines.
  const strokes: Stroke[] = [];
  for (const [i, line] of lines.entries()) {
    const width = Math.round(measure(line, size));
    const isLink = scene.kind === "outro" && i === lines.length - 1;
    strokes.push({
      text: line, x: Math.round((WIDTH - width) / 2), y: top + i * lineHeight, width, size,
      colour: isLink ? RED : NAVY, start: clock, end: clock + Math.max(0.35, line.length * WRITE_SECONDS_PER_LETTER),
    });
    clock = strokes[strokes.length - 1].end + 0.12;
  }
  const textLines = [...strokes];
  if (scene.kind === "title" || scene.kind === "outro") {
    const last = textLines[textLines.length - 1];
    const widest = scene.kind === "title" ? Math.max(...textLines.map((stroke) => stroke.width)) : last.width;
    strokes.push({ text: null, x: Math.round((WIDTH - widest) / 2), y: last.y + Math.round(size * 1.22), width: widest, size: 12, colour: RED, start: clock, end: clock + 0.45 });
    clock += 0.45;
  } else {
    const bar = keywordBar(lines, textLines, scene.keyword, clock);
    if (bar) {
      strokes.push(bar);
      clock = bar.end;
    }
  }
  for (const stroke of strokes) {
    segments.push({
      start: stroke.start, end: stroke.end,
      x: (p) => `${stroke.x}+${stroke.width}*${p}-${TIP.x}`,
      y: () => `${stroke.y}+${Math.round(stroke.size * (stroke.text === null ? 0.4 : 0.78))}-${TIP.y}+6*sin(t*31)`,
    });
  }

  // Last, after the voice, the board is wiped for the next point (not after the closing line).
  const wipe = scene.kind !== "outro";
  const doneWriting = Math.max(voice + 0.4, clock + 0.6);
  const wipeStart = doneWriting;
  const seconds = wipe ? doneWriting + 0.6 : doneWriting + 0.3;
  if (wipe) segments.push(sweep(wipeStart, seconds, { x: 0, y: 160, w: WIDTH, h: HEIGHT - 520 }, 2));

  const inputs = ["-f", "lavfi", "-i", `color=c=white:s=${WIDTH}x${HEIGHT}:r=30:d=${seconds.toFixed(2)}`];
  const parts: string[] = [];
  let board = "[0:v]";
  let n = 1;
  const add = (...args: string[]) => {
    inputs.push(...args);
    return n++;
  };

  // The writing: each stroke drawn in full, hidden behind a white card that slides off as the
  // hand writes. Drawn first, on the plain board, so the white cards match it exactly.
  for (const [i, stroke] of strokes.entries()) {
    const label = `w${i}`;
    if (stroke.text === null) {
      parts.push(`${board}drawbox=x=${stroke.x}:y=${stroke.y}:w=${stroke.width}:h=${stroke.size}:color=${stroke.colour}@1:t=fill[${label}a]`);
    } else {
      // Each coloured run drawn where the font puts it, so the red q's sit exactly in place.
      const draws: string[] = [];
      let offset = 0;
      for (const [r, run] of colourRuns(stroke.text, stroke.colour).entries()) {
        const file = join(dir, `line-${index}-${i}-${r}.txt`);
        await writeFile(file, run.text);
        // All runs share one baseline ("ascent" is the font's own), so they line up like one word.
        draws.push(`drawtext=fontfile='${FONT}':textfile='${file}':fontsize=${stroke.size}:fontcolor=${run.colour}:x=${Math.round(stroke.x + offset)}:y=${stroke.y + baseline(stroke.size)}-ascent`);
        offset += measure(run.text, stroke.size);
      }
      parts.push(`${board}${draws.join(",")}[${label}a]`);
    }
    const cardHeight = stroke.text === null ? stroke.size + 8 : Math.round(stroke.size * 1.3);
    parts.push(`color=c=white:s=${stroke.width + 120}x${cardHeight}:r=30:d=${seconds.toFixed(2)}[card${i}]`);
    parts.push(
      `[${label}a][card${i}]overlay=x='${stroke.x - 10}+(${stroke.width + 20})*min(max((t-${stroke.start.toFixed(2)})/${(stroke.end - stroke.start).toFixed(2)},0),1)':y=${stroke.y - (stroke.text === null ? 4 : 6)}[${label}]`,
    );
    board = `[${label}]`;
  }

  // The picture, swept on by the hand.
  if (icon) {
    const iconInput = add("-loop", "1", "-t", seconds.toFixed(2), "-i", icon);
    parts.push(`${board}[${iconInput}:v]overlay=x=${iconArea.x}:y=${iconArea.y}[i0]`);
    parts.push(`color=c=white:s=${ICON_SIZE + 20}x${ICON_SIZE + 20}:r=30:d=${seconds.toFixed(2)}[iconcard]`);
    parts.push(`[i0][iconcard]overlay=x='${iconArea.x - 10}+${ICON_SIZE + 20}*min(max((t-0.2)/1.4,0),1)':y=${iconArea.y - 10}[i1]`);
    board = "[i1]";
  } else if (cover) {
    // The photo is read twice, so the line drawing's grey never spreads to the colour copy.
    const photo = add("-loop", "1", "-t", seconds.toFixed(2), "-i", cover);
    parts.push(`[${photo}:v]scale=${PHOTO.w}:${PHOTO.h},setsar=1,format=yuv420p[colour]`);
    if (sketching) {
      const drawing = add("-loop", "1", "-t", seconds.toFixed(2), "-i", cover);
      parts.push(`[${drawing}:v]scale=${PHOTO.w}:${PHOTO.h},setsar=1,format=gray,edgedetect=low=0.06:high=0.18:mode=wires,negate,format=yuv420p[sketch]`);
      // The sketch turns into the photo by blending, all in the board's own colours (no alpha
      // round trip, which left the board slightly off-white).
      parts.push(`[sketch][colour]blend=all_expr='if(lt(T,2.6),A,if(lt(T,3.4),A+(B-A)*(T-2.6)/0.8,B))'[picture]`);
      parts.push(`${board}[picture]overlay=x=${PHOTO.x}:y=${PHOTO.y}[b0]`);
      parts.push(`color=c=white:s=${PHOTO.w + 20}x${PHOTO.h + 20}:r=30:d=${seconds.toFixed(2)}[cover]`);
      parts.push(`[b0][cover]overlay=x='${PHOTO.x - 10}+${PHOTO.w + 20}*min(t/2.6,1)':y=${PHOTO.y - 10}[b2]`);
    } else {
      parts.push(`[colour]zoompan=z='min(zoom+0.0006,1.06)':d=${Math.ceil(seconds * 30)}:s=${PHOTO.w}x${PHOTO.h}:fps=30[still]`);
      parts.push(`${board}[still]overlay=x=${PHOTO.x}:y=${PHOTO.y}[b2]`);
    }
    board = "[b2]";
  }

  // The wipe: a white board sliding across behind the hand, leaving the logo.
  if (wipe) {
    parts.push(`color=c=white:s=${WIDTH}x${HEIGHT - 300}:r=30:d=${seconds.toFixed(2)}[wipecard]`);
    parts.push(`${board}[wipecard]overlay=x='-${WIDTH}+${WIDTH}*min(max((t-${wipeStart.toFixed(2)})/0.6,0),1)':y=0[wiped]`);
    board = "[wiped]";
  }

  const handFile = await hand(dir);
  const handInput = add("-loop", "1", "-t", seconds.toFixed(2), "-i", handFile);
  const path = handPath(segments);
  parts.push(`${board}[${handInput}:v]overlay=x='${path.x}':y='${path.y}':eval=frame[handed]`);

  const logo = add("-i", LOGO);
  parts.push(`[${logo}:v]scale=120:120[logo];[handed][logo]overlay=x=(W-w)/2:y=H-230[out]`);
  const audio = add("-i", wav);

  const clip = join(dir, `scene-${index}.mp4`);
  await run("ffmpeg", [
    "-y", ...inputs,
    "-filter_complex", parts.join(";"),
    "-map", "[out]", "-map", `${audio}:a`,
    "-af", `apad=whole_dur=${seconds.toFixed(2)}`,
    "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p", "-r", "30",
    "-c:a", "aac", "-ar", "44100", "-ac", "2",
    "-t", seconds.toFixed(2), clip,
  ], { maxBuffer: 1024 * 1024 * 20 });
  return clip;
}

/** The whole Short: scenes joined, with quiet music under the voice when there is any. */
export async function renderShort(scenes: Scene[], coverUrl: string | null, slug: string, dir: string) {
  const cover = await downloadCover(coverUrl, dir);
  const clips: string[] = [];
  for (const [index, scene] of scenes.entries()) clips.push(await sceneClip(scene, index, dir, cover, slug));
  const list = join(dir, "clips.txt");
  await writeFile(list, clips.map((clip) => `file '${clip}'`).join("\n"));
  const joined = join(dir, "joined.mp4");
  await run("ffmpeg", ["-y", "-f", "concat", "-safe", "0", "-i", list, "-c", "copy", joined]);

  const music = await pickMusic();
  const out = join(dir, "short.mp4");
  if (!music) {
    await run("ffmpeg", ["-y", "-i", joined, "-c", "copy", "-movflags", "+faststart", out]);
    return { file: out, musicCredit: null };
  }
  const total = await duration(joined);
  await run("ffmpeg", [
    "-y", "-i", joined, "-stream_loop", "-1", "-i", music.file,
    "-filter_complex", `[1:a]volume=0.08,afade=t=out:st=${Math.max(total - 1.5, 0).toFixed(2)}:d=1.5[m];[0:a][m]amix=inputs=2:duration=first:dropout_transition=0[a]`,
    "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-t", total.toFixed(2), "-movflags", "+faststart", out,
  ]);
  return { file: out, musicCredit: music.credit };
}
