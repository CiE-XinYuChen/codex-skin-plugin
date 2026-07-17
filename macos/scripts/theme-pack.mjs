#!/usr/bin/env node

import crypto from "node:crypto";
import fs from "node:fs/promises";
import { constants as fsConstants } from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFile } from "node:child_process";
import { setTimeout as delay } from "node:timers/promises";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);
const FORMAT = "codex-skin-theme";
const FORMAT_VERSION = 1;
const PROJECT_VERSION = "1.3.0";
const MAX_PACKAGE_BYTES = 22 * 1024 * 1024;
const MAX_ARTWORK_BYTES = 16 * 1024 * 1024;
const MAX_THEME_BYTES = 256 * 1024;
const MAX_PIXELS = 40_000_000;
const FORBIDDEN_TEXT = /[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/u;
const PALETTE_KEYS = ["background", "panel", "panelAlt", "accent", "accentAlt", "secondary", "highlight", "text", "muted"];
const THEME_KEYS = ["name", "brandSubtitle", "tagline", "workTagline", "projectPrefix", "projectLabel", "statusText", "quote", "modes", "design"];
const THEME_TEXT_KEYS = ["name", "brandSubtitle", "tagline", "workTagline", "projectPrefix", "projectLabel", "statusText", "quote"];
const ENVELOPE_KEYS = ["format", "formatVersion", "packageId", "name", "createdAt", "source", "author", "license", "theme", "artwork", "contentSha256"];
const ENVELOPE_REQUIRED_KEYS = ENVELOPE_KEYS.filter((key) => key !== "author" && key !== "license");
const PRIVACY_NOTICE = [
  "分享包包含 createdAt、source 项目与版本、主题/包 ID、内容与包 SHA-256、主题中的可见文字、配色与布局、重编码后的图片，以及可选的 author/license。",
  "不会包含聊天记录、AI rationale、本机路径、访问令牌、日志或备份。",
  "像素重编码只移除文件元数据，不会遮盖图片中可见的文字、人脸或秘密；分享前请自行检查画面内容。",
].join("");
const MUTATION_LOCK_NAME = ".theme-mutation.lock";
const LOCK_WAIT_MS = 30_000;

const [command, ...args] = process.argv.slice(2);

function valueFor(name, fallback = "") {
  const index = args.indexOf(`--${name}`);
  if (index < 0) return fallback;
  const value = args[index + 1];
  if (!value || value.startsWith("--")) throw new Error(`Missing value for --${name}`);
  return value;
}

function hasFlag(name) {
  return args.includes(`--${name}`);
}

function assertObject(value, label) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error(`${label} must be an object.`);
  return value;
}

function assertOnlyKeys(value, allowed, label) {
  const extras = Object.keys(value).filter((key) => !allowed.includes(key));
  if (extras.length) throw new Error(`${label} contains unsupported fields: ${extras.join(", ")}`);
}

function assertRequiredKeys(value, required, label) {
  const missing = required.filter((key) => !Object.hasOwn(value, key));
  if (missing.length) throw new Error(`${label} is missing required fields: ${missing.join(", ")}`);
}

function text(value, fallback, maximum, label, strict = false) {
  if (value === undefined || value === null || value === "") {
    if (strict) throw new Error(`${label} is required.`);
    return fallback;
  }
  if (typeof value !== "string" || FORBIDDEN_TEXT.test(value)) throw new Error(`${label} contains forbidden control characters.`);
  const normalized = value.normalize("NFC").replace(/\s+/gu, " ").trim();
  if (!normalized || normalized.length > maximum) throw new Error(`${label} must be 1-${maximum} characters.`);
  return normalized;
}

function optionalText(value, maximum, label) {
  if (value === undefined || value === null || value === "") return undefined;
  return text(value, "", maximum, label, true);
}

function slug(value) {
  return String(value || "")
    .normalize("NFKD")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 42) || "shared-theme";
}

function hex(value, fallback, label, strict = false) {
  const candidate = typeof value === "string" ? value.trim().toLowerCase() : (strict ? "" : fallback);
  if (!/^#[0-9a-f]{6}$/.test(candidate)) throw new Error(`${label} must be #RRGGBB.`);
  return candidate;
}

function palette(value, fallback, label, strict) {
  const raw = assertObject(strict ? value : (value || fallback), label);
  if (strict) {
    assertOnlyKeys(raw, PALETTE_KEYS, label);
    assertRequiredKeys(raw, PALETTE_KEYS, label);
  }
  return Object.fromEntries(PALETTE_KEYS.map((key) => [key, hex(raw[key], fallback[key], `${label}.${key}`, strict)]));
}

function luminance(color) {
  const number = Number.parseInt(color.slice(1), 16);
  const channels = [number >> 16, (number >> 8) & 255, number & 255].map((channel) => {
    const normalized = channel / 255;
    return normalized <= 0.03928 ? normalized / 12.92 : ((normalized + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
}

function contrast(first, second) {
  const a = luminance(first);
  const b = luminance(second);
  return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
}

function verifyContrast(mode, label) {
  for (const background of [mode.panel, mode.background]) {
    if (contrast(mode.text, background) < 4.5) throw new Error(`${label} text contrast must be at least 4.5:1.`);
  }
  if (contrast(mode.muted, mode.panel) < 3) throw new Error(`${label} muted contrast must be at least 3:1.`);
}

function boundedInteger(value, fallback, minimum, maximum, label, strict = false) {
  if (strict && typeof value !== "number") throw new Error(`${label} must be an integer from ${minimum} to ${maximum}.`);
  const result = Number(value ?? fallback);
  if (!Number.isInteger(result) || result < minimum || result > maximum) throw new Error(`${label} must be an integer from ${minimum} to ${maximum}.`);
  return result;
}

function shareableTheme(value, strict = false) {
  const raw = assertObject(value, "theme");
  if (strict) {
    assertOnlyKeys(raw, THEME_KEYS, "theme");
    assertRequiredKeys(raw, THEME_KEYS, "theme");
  }
  const rawColors = assertObject(raw.colors || {}, "active theme colors");
  const darkFallback = {
    background: "#071116", panel: "#0b1a20", panelAlt: "#10272c", accent: "#7cff46",
    accentAlt: "#b8ff3d", secondary: "#36d7e8", highlight: "#642a8c", text: "#f2fff7", muted: "#a7c2ba",
  };
  const base = palette(rawColors, darkFallback, "active theme colors", false);
  const lightFallback = {
    background: "#f6f3f4", panel: "#ffffff", panelAlt: "#fff7f8", accent: base.accent,
    accentAlt: base.accentAlt, secondary: base.secondary, highlight: base.highlight, text: "#241f21", muted: "#71666a",
  };
  const modes = assertObject(raw.modes || {}, "theme.modes");
  if (strict) {
    assertOnlyKeys(modes, ["light", "dark"], "theme.modes");
    assertRequiredKeys(modes, ["light", "dark"], "theme.modes");
  }
  const light = palette(modes.light, lightFallback, "theme.modes.light", strict);
  const dark = palette(modes.dark, base, "theme.modes.dark", strict);
  verifyContrast(light, "Light mode");
  verifyContrast(dark, "Dark mode");
  const design = assertObject(raw.design || {}, "theme.design");
  if (strict) {
    assertOnlyKeys(design, ["radius", "blur", "density"], "theme.design");
    assertRequiredKeys(design, ["radius", "blur", "density"], "theme.design");
  }
  if (design.density !== undefined && !["compact", "balanced", "airy"].includes(design.density)) {
    throw new Error("theme.design.density must be compact, balanced, or airy.");
  }
  const density = design.density || "balanced";
  return {
    name: text(raw.name, "Shared Codex Skin", 80, "theme.name", strict),
    brandSubtitle: text(raw.brandSubtitle, "CODEX SKIN PLUGIN", 80, "theme.brandSubtitle", strict),
    tagline: text(raw.tagline, "Make something wonderful.", 160, "theme.tagline", strict),
    workTagline: text(raw.workTagline, "把灵感、资料与执行集中在一个工作台。", 160, "theme.workTagline", strict),
    projectPrefix: text(raw.projectPrefix, "选择项目 · ", 80, "theme.projectPrefix", strict),
    projectLabel: text(raw.projectLabel, "◉  选择项目", 80, "theme.projectLabel", strict),
    statusText: text(raw.statusText, "CODEX SKIN ONLINE", 80, "theme.statusText", strict),
    quote: text(raw.quote, "MAKE SOMETHING WONDERFUL", 80, "theme.quote", strict),
    modes: { light, dark },
    design: {
      radius: boundedInteger(design.radius, 24, 14, 32, "theme.design.radius", strict),
      blur: boundedInteger(design.blur, 18, 0, 30, "theme.design.blur", strict),
      density,
    },
  };
}

function sharedTextFields(theme, author, license) {
  return {
    ...Object.fromEntries(THEME_TEXT_KEYS.map((key) => [key, theme[key]])),
    author: author || null,
    license: license || null,
  };
}

function canonical(value) {
  if (Array.isArray(value)) return `[${value.map(canonical).join(",")}]`;
  if (value && typeof value === "object") {
    return `{${Object.entries(value).sort(([a], [b]) => a.localeCompare(b)).map(([key, item]) => `${JSON.stringify(key)}:${canonical(item)}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

function contentHash(theme, artwork, author, license) {
  return crypto.createHash("sha256")
    .update(canonical({ theme, author: author || null, license: license || null }))
    .update("\0")
    .update(artwork)
    .digest("hex");
}

function lineFor(color, alpha) {
  const number = Number.parseInt(color.slice(1), 16);
  return `rgba(${number >> 16}, ${(number >> 8) & 255}, ${number & 255}, ${alpha})`;
}

function installedTheme(theme, fingerprint) {
  const withLine = (mode, alpha) => ({ ...mode, line: lineFor(mode.accent, alpha) });
  const dark = withLine(theme.modes.dark, 0.28);
  const light = withLine(theme.modes.light, 0.22);
  return {
    schemaVersion: 1,
    id: `shared-${fingerprint.slice(0, 16)}`,
    name: theme.name,
    brandSubtitle: theme.brandSubtitle,
    tagline: theme.tagline,
    workTagline: theme.workTagline,
    projectPrefix: theme.projectPrefix,
    projectLabel: theme.projectLabel,
    statusText: theme.statusText,
    quote: theme.quote,
    image: "artwork.jpg",
    colors: dark,
    modes: { light, dark },
    design: theme.design,
  };
}

async function run(file, commandArgs) {
  try {
    return await execFileAsync(file, commandArgs, { maxBuffer: 4 * 1024 * 1024 });
  } catch (error) {
    const detail = error?.stderr?.trim() || error?.stdout?.trim() || error?.message || String(error);
    throw new Error(`${path.basename(file)} failed: ${detail}`);
  }
}

async function existingPathStat(file) {
  try {
    return await fs.lstat(file);
  } catch (error) {
    if (error.code === "ENOENT") return null;
    throw error;
  }
}

async function mutationRootFor(managedDirectory, label) {
  const root = path.dirname(managedDirectory);
  const rootStat = await fs.lstat(root);
  if (rootStat.isSymbolicLink() || !rootStat.isDirectory()) {
    throw new Error(`${label} root must be a regular directory, not a symbolic link.`);
  }
  const rootReal = await fs.realpath(root);
  if (rootReal !== root) throw new Error(`${label} root must use its canonical path.`);
  return rootReal;
}

async function assertSafeLockPath(lockFile) {
  const lockStat = await existingPathStat(lockFile);
  if (lockStat && (lockStat.isSymbolicLink() || !lockStat.isFile() || lockStat.size < 1 || lockStat.size > 64)) {
    throw new Error(`Theme mutation lock is unsafe: ${lockFile}`);
  }
}

async function releaseMutationLock(lockFile) {
  const initial = await existingPathStat(lockFile);
  if (!initial || initial.isSymbolicLink() || !initial.isFile() || initial.size < 1 || initial.size > 64) return;
  const handle = await fs.open(lockFile, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
  try {
    const opened = await handle.stat();
    if (!opened.isFile() || opened.dev !== initial.dev || opened.ino !== initial.ino || opened.size !== initial.size) return;
    const owner = (await handle.readFile("utf8")).trim();
    if (owner !== String(process.pid)) return;
    const current = await fs.lstat(lockFile);
    if (current.isSymbolicLink() || !current.isFile() || current.dev !== opened.dev || current.ino !== opened.ino) return;
    await fs.unlink(lockFile);
  } finally {
    await handle.close();
  }
}

async function acquireMutationLock(root) {
  const lockFile = path.join(root, MUTATION_LOCK_NAME);
  const deadline = Date.now() + LOCK_WAIT_MS;
  while (true) {
    await assertSafeLockPath(lockFile);
    let acquired = false;
    try {
      await execFileAsync("/usr/bin/shlock", ["-f", lockFile, "-p", String(process.pid)], { maxBuffer: 64 * 1024 });
      acquired = true;
      const lockStat = await fs.lstat(lockFile);
      if (lockStat.isSymbolicLink() || !lockStat.isFile()) throw new Error(`Theme mutation lock is unsafe: ${lockFile}`);
      const handle = await fs.open(lockFile, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
      try {
        const opened = await handle.stat();
        if (!opened.isFile() || opened.dev !== lockStat.dev || opened.ino !== lockStat.ino || opened.size !== lockStat.size) {
          throw new Error("Theme mutation lock changed while it was being opened.");
        }
        const owner = (await handle.readFile("utf8")).trim();
        if (owner !== String(process.pid)) throw new Error("Theme mutation lock ownership could not be verified.");
        await handle.chmod(0o600);
      } finally {
        await handle.close();
      }
      return async () => releaseMutationLock(lockFile);
    } catch (error) {
      if (acquired) await releaseMutationLock(lockFile).catch(() => {});
      if (Number(error?.code) !== 1) throw error;
      if (Date.now() >= deadline) throw new Error("Timed out waiting for another theme mutation to finish.");
      await delay(100);
    }
  }
}

async function withMutationLock(root, task) {
  const release = await acquireMutationLock(root);
  try {
    return await task();
  } finally {
    await release().catch(() => {});
  }
}

async function safeReadRegular(file, minimum, maximum, label) {
  const initial = await fs.lstat(file);
  if (!initial.isFile() || initial.isSymbolicLink() || initial.size < minimum || initial.size > maximum) {
    throw new Error(`${label} must be a regular file between ${minimum} and ${maximum} bytes.`);
  }
  const handle = await fs.open(file, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
  try {
    const opened = await handle.stat();
    if (!opened.isFile() || opened.dev !== initial.dev || opened.ino !== initial.ino || opened.size !== initial.size) {
      throw new Error(`${label} changed while it was being opened.`);
    }
    return await handle.readFile();
  } finally {
    await handle.close();
  }
}

async function safeReadPackage(file) {
  const data = await safeReadRegular(file, 32, MAX_PACKAGE_BYTES, "Theme package");
  if (data[0] === 0x50 && data[1] === 0x4b) {
    throw new Error("ZIP-based themes are not supported; use a data-only .codexskin file.");
  }
  return data;
}

async function installedThemeMatches(destination, decoded, packageSha256) {
  try {
    const destinationStat = await fs.lstat(destination);
    if (destinationStat.isSymbolicLink() || !destinationStat.isDirectory()) return false;
    const destinationReal = await fs.realpath(destination);
    if (destinationReal !== destination) return false;

    const actualThemeRaw = JSON.parse((await safeReadRegular(
      path.join(destination, "theme.json"), 2, MAX_THEME_BYTES, "Installed theme configuration",
    )).toString("utf8"));
    const expectedTheme = installedTheme(decoded.theme, decoded.fingerprint);
    if (canonical(actualThemeRaw) !== canonical(expectedTheme)) return false;
    const actualSharedTheme = shareableTheme(actualThemeRaw);

    const actualArtwork = await safeReadRegular(
      path.join(destination, "artwork.jpg"), 1, MAX_ARTWORK_BYTES, "Installed artwork",
    );
    if (!actualArtwork.equals(decoded.artwork)) return false;

    const manifest = assertObject(JSON.parse((await safeReadRegular(
      path.join(destination, "share-manifest.json"), 2, 64 * 1024, "Installed share manifest",
    )).toString("utf8")), "installed share manifest");
    const manifestKeys = ["format", "formatVersion", "packageId", "name", "contentSha256", "packageSha256", "author", "license", "importedAt"];
    assertOnlyKeys(manifest, manifestKeys, "installed share manifest");
    assertRequiredKeys(manifest, manifestKeys, "installed share manifest");
    if (manifest.format !== FORMAT || manifest.formatVersion !== FORMAT_VERSION ||
        manifest.packageId !== decoded.envelope.packageId || manifest.name !== decoded.theme.name ||
        manifest.contentSha256 !== decoded.fingerprint || manifest.packageSha256 !== packageSha256 ||
        manifest.author !== (decoded.author || null) || manifest.license !== (decoded.license || null) ||
        typeof manifest.importedAt !== "string" || !Number.isFinite(Date.parse(manifest.importedAt)) ||
        new Date(manifest.importedAt).toISOString() !== manifest.importedAt) return false;

    const artworkSha256 = crypto.createHash("sha256").update(actualArtwork).digest("hex");
    if (artworkSha256 !== decoded.envelope.artwork.sha256) return false;
    const actualFingerprint = contentHash(
      actualSharedTheme,
      actualArtwork,
      typeof manifest.author === "string" ? manifest.author : undefined,
      typeof manifest.license === "string" ? manifest.license : undefined,
    );
    return actualFingerprint === decoded.fingerprint;
  } catch {
    return false;
  }
}

function decodeEnvelope(data) {
  let envelope;
  try {
    envelope = JSON.parse(data.toString("utf8"));
  } catch {
    throw new Error("Theme package is not valid JSON.");
  }
  const raw = assertObject(envelope, "theme package");
  assertOnlyKeys(raw, ENVELOPE_KEYS, "theme package");
  assertRequiredKeys(raw, ENVELOPE_REQUIRED_KEYS, "theme package");
  if (raw.format !== FORMAT || raw.formatVersion !== FORMAT_VERSION) throw new Error("Unsupported theme package format.");
  if (typeof raw.contentSha256 !== "string" || !/^[0-9a-f]{64}$/.test(raw.contentSha256)) throw new Error("Theme package fingerprint is invalid.");
  if (raw.packageId !== `shared-${raw.contentSha256.slice(0, 16)}`) throw new Error("Theme package ID does not match its fingerprint.");
  if (typeof raw.createdAt !== "string" || !Number.isFinite(Date.parse(raw.createdAt)) ||
      new Date(raw.createdAt).toISOString() !== raw.createdAt) throw new Error("Theme package createdAt is invalid.");
  const source = assertObject(raw.source, "theme package source");
  assertOnlyKeys(source, ["project", "version"], "theme package source");
  assertRequiredKeys(source, ["project", "version"], "theme package source");
  if (source.project !== "codex-skin-plugin") throw new Error("Theme package source is unsupported.");
  text(source.version, "", 32, "theme package source.version", true);
  const author = Object.hasOwn(raw, "author") ? text(raw.author, "", 80, "theme package author", true) : undefined;
  const license = Object.hasOwn(raw, "license") ? text(raw.license, "", 80, "theme package license", true) : undefined;
  const theme = shareableTheme(raw.theme, true);
  if (raw.name !== theme.name) throw new Error("Theme package name does not match its theme.");
  const artworkRaw = assertObject(raw.artwork, "theme package artwork");
  assertOnlyKeys(artworkRaw, ["mediaType", "byteLength", "sha256", "data"], "theme package artwork");
  assertRequiredKeys(artworkRaw, ["mediaType", "byteLength", "sha256", "data"], "theme package artwork");
  if (artworkRaw.mediaType !== "image/jpeg") throw new Error("Shared artwork must be image/jpeg.");
  if (!Number.isInteger(artworkRaw.byteLength) || artworkRaw.byteLength < 1 || artworkRaw.byteLength > MAX_ARTWORK_BYTES) throw new Error("Shared artwork size is invalid.");
  if (typeof artworkRaw.sha256 !== "string" || !/^[0-9a-f]{64}$/.test(artworkRaw.sha256)) throw new Error("Shared artwork checksum is invalid.");
  if (typeof artworkRaw.data !== "string" || artworkRaw.data.length > Math.ceil(MAX_ARTWORK_BYTES / 3) * 4 + 4) throw new Error("Shared artwork data is invalid.");
  const artwork = Buffer.from(artworkRaw.data, "base64");
  if (artwork.toString("base64") !== artworkRaw.data) throw new Error("Shared artwork must use canonical base64.");
  if (artwork.length !== artworkRaw.byteLength) throw new Error("Shared artwork length does not match its manifest.");
  if (crypto.createHash("sha256").update(artwork).digest("hex") !== artworkRaw.sha256) throw new Error("Shared artwork failed checksum verification.");
  if (artwork[0] !== 0xff || artwork[1] !== 0xd8 || artwork.at(-2) !== 0xff || artwork.at(-1) !== 0xd9) throw new Error("Shared artwork is not a complete JPEG image.");
  const fingerprint = contentHash(theme, artwork, author, license);
  if (fingerprint !== raw.contentSha256) throw new Error("Theme package content fingerprint does not match.");
  return { envelope: raw, theme, artwork, author, license, fingerprint };
}

async function verifyDecodedJpeg(file) {
  const { stdout } = await run("/usr/bin/sips", ["-g", "pixelWidth", "-g", "pixelHeight", "-g", "format", file]);
  const width = Number(stdout.match(/pixelWidth:\s*(\d+)/)?.[1]);
  const height = Number(stdout.match(/pixelHeight:\s*(\d+)/)?.[1]);
  const format = stdout.match(/format:\s*([^\s]+)/)?.[1]?.toLowerCase();
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1 || width * height > MAX_PIXELS) throw new Error("Shared artwork dimensions are invalid or exceed 40 megapixels.");
  if (format !== "jpeg") throw new Error("Shared artwork could not be decoded as JPEG.");
  return { width, height };
}

async function atomicWrite(target, data) {
  await fs.mkdir(path.dirname(target), { recursive: true, mode: 0o700 });
  const temporary = path.join(path.dirname(target), `.${path.basename(target)}.${process.pid}.${crypto.randomUUID()}.tmp`);
  try {
    await fs.writeFile(temporary, data, { mode: 0o600, flag: "wx" });
    await fs.chmod(temporary, 0o600);
    await fs.rename(temporary, target);
  } finally {
    await fs.rm(temporary, { force: true }).catch(() => {});
  }
}

async function exportTheme() {
  const themeDirValue = valueFor("theme-dir");
  const outputValue = valueFor("output");
  if (!themeDirValue || !outputValue) throw new Error("export requires --theme-dir and --output.");
  const themeDir = path.resolve(themeDirValue);
  const themeDirStat = await fs.lstat(themeDir);
  if (themeDirStat.isSymbolicLink() || !themeDirStat.isDirectory()) {
    throw new Error("Active theme directory must be a regular directory, not a symbolic link.");
  }
  const themeDirReal = await fs.realpath(themeDir);
  const mutationRoot = await mutationRootFor(themeDirReal, "Active theme");
  const outputRequested = path.resolve(outputValue);
  const output = outputRequested.toLowerCase().endsWith(".codexskin") ? outputRequested : `${outputRequested}.codexskin`;
  return withMutationLock(mutationRoot, async () => {
    if (!hasFlag("force")) {
      try {
        await fs.access(output);
        throw new Error(`Output already exists: ${output}`);
      } catch (error) {
        if (error.code !== "ENOENT") throw error;
      }
    }
    const themePath = path.join(themeDirReal, "theme.json");
    const rawTheme = JSON.parse((await safeReadRegular(themePath, 2, MAX_THEME_BYTES, "Active theme configuration")).toString("utf8"));
    const theme = shareableTheme(rawTheme);
    if (typeof rawTheme.image !== "string" || path.basename(rawTheme.image) !== rawTheme.image) throw new Error("Active artwork path is unsafe.");
    if (!/\.(?:png|jpe?g|webp)$/i.test(rawTheme.image)) throw new Error("Active artwork extension is unsupported.");
    const sourceArtwork = path.join(themeDirReal, rawTheme.image);
    if (path.dirname(await fs.realpath(sourceArtwork)) !== themeDirReal) throw new Error("Active artwork escaped its theme directory.");
    const sourceArtworkBytes = await safeReadRegular(sourceArtwork, 1, MAX_ARTWORK_BYTES, "Active artwork");
    const temporary = await fs.mkdtemp(path.join(os.tmpdir(), "codex-skin-share-"));
    try {
      const sourceCopy = path.join(temporary, `source${path.extname(rawTheme.image).toLowerCase()}`);
      await fs.writeFile(sourceCopy, sourceArtworkBytes, { mode: 0o600, flag: "wx" });
      const pixelOnlyArtwork = path.join(temporary, "pixels.bmp");
      const artworkFile = path.join(temporary, "artwork.jpg");
      // BMP is a pixel-only intermediate. Decoding into it and then encoding a
      // fresh JPEG prevents EXIF/IPTC/GPS/copyright fields from crossing the share boundary.
      await run("/usr/bin/sips", ["-s", "format", "bmp", "-Z", "3200", sourceCopy, "--out", pixelOnlyArtwork]);
      await run("/usr/bin/sips", ["-s", "format", "jpeg", "-s", "formatOptions", "88", pixelOnlyArtwork, "--out", artworkFile]);
      await run("/usr/bin/xattr", ["-c", artworkFile]).catch(() => {});
      const dimensions = await verifyDecodedJpeg(artworkFile);
      const artwork = await safeReadRegular(artworkFile, 1, MAX_ARTWORK_BYTES, "Prepared artwork");
      const author = optionalText(valueFor("author"), 80, "author");
      const license = optionalText(valueFor("license"), 80, "license");
      const fingerprint = contentHash(theme, artwork, author, license);
      const envelope = {
        format: FORMAT,
        formatVersion: FORMAT_VERSION,
        packageId: `shared-${fingerprint.slice(0, 16)}`,
        name: theme.name,
        createdAt: new Date().toISOString(),
        source: { project: "codex-skin-plugin", version: PROJECT_VERSION },
        ...(author ? { author } : {}),
        ...(license ? { license } : {}),
        theme,
        artwork: {
          mediaType: "image/jpeg",
          byteLength: artwork.length,
          sha256: crypto.createHash("sha256").update(artwork).digest("hex"),
          data: artwork.toString("base64"),
        },
        contentSha256: fingerprint,
      };
      const encoded = Buffer.from(`${JSON.stringify(envelope)}\n`, "utf8");
      if (encoded.length > MAX_PACKAGE_BYTES) throw new Error("Theme package exceeds 22 MB.");
      if (hasFlag("force")) await fs.rm(output, { force: true });
      await atomicWrite(output, encoded);
      return {
        ok: true,
        action: "export",
        output,
        packageId: envelope.packageId,
        name: theme.name,
        fingerprint,
        packageSha256: crypto.createHash("sha256").update(encoded).digest("hex"),
        bytes: encoded.length,
        sharedText: sharedTextFields(theme, author, license),
        privacyNotice: PRIVACY_NOTICE,
        artwork: dimensions,
      };
    } finally {
      await fs.rm(temporary, { recursive: true, force: true }).catch(() => {});
    }
  });
}

async function inspectTheme() {
  const inputValue = valueFor("input");
  if (!inputValue) throw new Error("inspect requires --input.");
  const input = path.resolve(inputValue);
  const data = await safeReadPackage(input);
  const packageSha256 = crypto.createHash("sha256").update(data).digest("hex");
  const decoded = decodeEnvelope(data);
  const temporary = await fs.mkdtemp(path.join(os.tmpdir(), "codex-skin-inspect-"));
  try {
    const artworkFile = path.join(temporary, "artwork.jpg");
    await fs.writeFile(artworkFile, decoded.artwork, { mode: 0o600 });
    const dimensions = await verifyDecodedJpeg(artworkFile);
    return {
      ok: true,
      action: "inspect",
      input,
      packageId: decoded.envelope.packageId,
      name: decoded.theme.name,
      fingerprint: decoded.fingerprint,
      packageSha256,
      author: decoded.author || null,
      license: decoded.license || null,
      createdAt: decoded.envelope.createdAt,
      source: decoded.envelope.source,
      sharedText: sharedTextFields(decoded.theme, decoded.author, decoded.license),
      privacyNotice: PRIVACY_NOTICE,
      modes: decoded.theme.modes,
      design: decoded.theme.design,
      artwork: dimensions,
    };
  } finally {
    await fs.rm(temporary, { recursive: true, force: true }).catch(() => {});
  }
}

async function importTheme() {
  const inputValue = valueFor("input");
  const themesRootValue = valueFor("themes-root");
  const expectedHash = valueFor("expected-sha256");
  if (!inputValue || !themesRootValue || !expectedHash) throw new Error("import requires --input, --themes-root, and --expected-sha256.");
  if (!/^[0-9a-f]{64}$/.test(expectedHash)) throw new Error("Expected SHA-256 is invalid.");
  const input = path.resolve(inputValue);
  const data = await safeReadPackage(input);
  const packageSha256 = crypto.createHash("sha256").update(data).digest("hex");
  if (packageSha256 !== expectedHash) throw new Error("Theme package changed after inspection; SHA-256 confirmation does not match.");
  const decoded = decodeEnvelope(data);
  const themesRootRequested = path.resolve(themesRootValue);
  try {
    const rootStat = await fs.lstat(themesRootRequested);
    if (rootStat.isSymbolicLink() || !rootStat.isDirectory()) {
      throw new Error("Theme library must be a regular directory, not a symbolic link.");
    }
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
    await fs.mkdir(themesRootRequested, { recursive: true, mode: 0o700 });
  }
  const themesRoot = await fs.realpath(themesRootRequested);
  const mutationRoot = await mutationRootFor(themesRoot, "Theme library");
  return withMutationLock(mutationRoot, async () => {
    const themeId = decoded.envelope.packageId;
    const destination = path.join(themesRoot, themeId);
    const prepared = path.join(themesRoot, `.import-${themeId}-${crypto.randomUUID()}`);
    const displaced = path.join(themesRoot, `.replace-${themeId}-${crypto.randomUUID()}`);
    let existing = false;
    let preserveDisplaced = false;
    try {
      if (path.dirname(destination) !== themesRoot) throw new Error("Theme destination escaped the theme library.");
      try {
        const destinationStat = await fs.lstat(destination);
        if (destinationStat.isSymbolicLink() || !destinationStat.isDirectory()) throw new Error("Existing theme destination is not a regular directory.");
        existing = true;
      } catch (error) {
        if (error.code !== "ENOENT") throw error;
      }
      if (existing && !hasFlag("replace")) {
        if (await installedThemeMatches(destination, decoded, packageSha256)) {
          return { ok: true, action: "import", input, themeId, name: decoded.theme.name, fingerprint: decoded.fingerprint, destination, alreadyInstalled: true };
        }
        throw new Error(`Theme destination already exists with different content: ${themeId}`);
      }
      await fs.mkdir(prepared, { recursive: true, mode: 0o700 });
      const artworkFile = path.join(prepared, "artwork.jpg");
      await fs.writeFile(artworkFile, decoded.artwork, { mode: 0o600, flag: "wx" });
      const dimensions = await verifyDecodedJpeg(artworkFile);
      await atomicWrite(path.join(prepared, "theme.json"), Buffer.from(`${JSON.stringify(installedTheme(decoded.theme, decoded.fingerprint), null, 2)}\n`));
      await atomicWrite(path.join(prepared, "share-manifest.json"), Buffer.from(`${JSON.stringify({
        format: FORMAT,
        formatVersion: FORMAT_VERSION,
        packageId: themeId,
        name: decoded.theme.name,
        contentSha256: decoded.fingerprint,
        packageSha256,
        author: decoded.author || null,
        license: decoded.license || null,
        importedAt: new Date().toISOString(),
      }, null, 2)}\n`));
      if (existing) await fs.rename(destination, displaced);
      try {
        await fs.rename(prepared, destination);
      } catch (installError) {
        if (existing) {
          try {
            await fs.rename(displaced, destination);
          } catch (rollbackError) {
            preserveDisplaced = true;
            throw new Error(
              `Theme replacement failed and automatic rollback also failed. ` +
              `The original theme is preserved at ${displaced}. ` +
              `Install error: ${installError.message}; rollback error: ${rollbackError.message}`,
            );
          }
        }
        throw installError;
      }
      if (existing) await fs.rm(displaced, { recursive: true, force: true });
      return { ok: true, action: "import", input, themeId, name: decoded.theme.name, fingerprint: decoded.fingerprint, destination, packageSha256, artwork: dimensions, replaced: existing };
    } finally {
      await fs.rm(prepared, { recursive: true, force: true }).catch(() => {});
      if (!preserveDisplaced) await fs.rm(displaced, { recursive: true, force: true }).catch(() => {});
    }
  });
}

async function main() {
  let result;
  if (command === "export") result = await exportTheme();
  else if (command === "inspect") result = await inspectTheme();
  else if (command === "import") result = await importTheme();
  else throw new Error("Usage: theme-pack.mjs export|inspect|import [options]");
  process.stdout.write(`${JSON.stringify(result, null, 2)}\n`);
}

main().catch((error) => {
  process.stderr.write(`Codex Skin theme package: ${error instanceof Error ? error.message : String(error)}\n`);
  process.exitCode = 1;
});
