import crypto from "node:crypto";
import fs from "node:fs/promises";
import { constants as fsConstants } from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { fileURLToPath } from "node:url";
import { z } from "zod";

const execFileAsync = promisify(execFile);
const here = path.dirname(fileURLToPath(import.meta.url));
const AI_ROOT = path.resolve(here, "..");
const ENGINE_ROOT = path.resolve(process.env.CODEX_SKIN_ENGINE_ROOT || path.join(AI_ROOT, ".."));
const STATE_ROOT = path.resolve(
  process.env.CODEX_SKIN_STATE_ROOT || path.join(os.homedir(), "Library", "Application Support", "CodexSkinPlugin"),
);
const ACTIVE_THEME_DIR = path.join(STATE_ROOT, "theme");
const DESIGNER_STATE_ROOT = path.join(STATE_ROOT, "ai-designer");
const PREVIEWS_DIR = path.join(DESIGNER_STATE_ROOT, "previews");
const BACKUPS_DIR = path.join(DESIGNER_STATE_ROOT, "backups");
const SHARE_ROOT = path.join(STATE_ROOT, "share");
const SHARE_EXPORTS_DIR = path.join(SHARE_ROOT, "exports");
const SHARE_IMPORTS_DIR = path.join(SHARE_ROOT, "imports");
const THEMES_ROOT = path.join(STATE_ROOT, "themes");
const GENERATED_ARTWORK_ROOT = path.join(STATE_ROOT, "generated-artwork");
const GENERATED_ARTWORK_INBOX = path.join(GENERATED_ARTWORK_ROOT, "inbox");
const GENERATED_ARTWORK_LIBRARY = path.join(GENERATED_ARTWORK_ROOT, "library");
const DESIGNER_STATE_PATH = path.join(DESIGNER_STATE_ROOT, "state.json");
const RUNTIME_STATE_PATH = path.join(STATE_ROOT, "state.json");
const THEME_MUTATION_LOCK = path.join(STATE_ROOT, ".theme-mutation.lock");
const BUNDLED_ASSETS_DIR = path.join(ENGINE_ROOT, "assets");
const INJECTOR_PATH = path.join(ENGINE_ROOT, "scripts", "injector.mjs");
const HOT_APPLY_PATH = path.join(ENGINE_ROOT, "scripts", "hot-apply-codex-skin-plugin-macos.sh");
const THEME_PACK_PATH = path.join(ENGINE_ROOT, "scripts", "theme-pack.mjs");
const MAX_THEME_FILE_BYTES = 256 * 1024;
const MAX_MANIFEST_FILE_BYTES = 128 * 1024;
const MAX_ARTWORK_FILE_BYTES = 16 * 1024 * 1024;
const MAX_ARTWORK_PIXELS = 40_000_000;
const MAX_ARTWORK_PREVIEW_BYTES = 2 * 1024 * 1024;
const SHARED_TEXT_FIELDS = [
  "name",
  "brandSubtitle",
  "tagline",
  "workTagline",
  "projectPrefix",
  "projectLabel",
  "statusText",
  "quote",
  "author",
  "license",
] as const;

const hexColor = z.string().regex(/^#[0-9a-fA-F]{6}$/, "Use a six-digit hex color.");

export const paletteSchema = z.object({
  background: hexColor.describe("Window background color."),
  panel: hexColor.describe("Primary panel color."),
  panelAlt: hexColor.describe("Secondary elevated panel color."),
  accent: hexColor.describe("Primary mode accent."),
  accentAlt: hexColor.describe("Second stop for accent gradients."),
  secondary: hexColor.describe("Work or informational accent."),
  highlight: hexColor.describe("Chat or expressive highlight."),
  text: hexColor.describe("Primary readable text color."),
  muted: hexColor.describe("Secondary readable text color."),
});

export const themeDraftSchema = z.object({
  name: z.string().trim().min(1).max(80),
  mood: z.enum(["calm", "focused", "playful", "cinematic", "minimal", "warm"]),
  tagline: z.string().trim().min(1).max(160),
  workTagline: z.string().trim().min(1).max(160),
  quote: z.string().trim().min(1).max(80),
  density: z.enum(["compact", "balanced", "airy"]),
  radius: z.number().int().min(14).max(32),
  blur: z.number().int().min(0).max(30),
  artwork: z.enum(["keep", "bundled", "generated"]).default("keep"),
  generatedArtworkId: z.string().regex(/^generated-[0-9a-f]{64}$/).optional(),
  light: paletteSchema,
  dark: paletteSchema,
}).strict();

const importedShareableThemeSchema = z.object({
  name: z.string().trim().min(1).max(80),
  brandSubtitle: z.string().trim().min(1).max(80),
  tagline: z.string().trim().min(1).max(160),
  workTagline: z.string().trim().min(1).max(160),
  projectPrefix: z.string().trim().min(1).max(80),
  projectLabel: z.string().trim().min(1).max(80),
  statusText: z.string().trim().min(1).max(80),
  quote: z.string().trim().min(1).max(80),
  modes: z.object({ light: paletteSchema, dark: paletteSchema }),
  design: z.object({
    radius: z.number().int().min(14).max(32),
    blur: z.number().int().min(0).max(30),
    density: z.enum(["compact", "balanced", "airy"]),
  }),
});

const publicModesSchema = z.object({
  light: paletteSchema,
  dark: paletteSchema,
});

const publicDesignSchema = z.object({
  radius: z.number().int().min(14).max(32),
  blur: z.number().int().min(0).max(30),
  density: z.enum(["compact", "balanced", "airy"]),
});

export type ThemeDraft = z.infer<typeof themeDraftSchema>;

export type StoredPreview = {
  previewId: string;
  stateVersion: number;
  createdAt: string;
  warnings: string[];
  spec: ThemeDraft;
  theme: Record<string, unknown>;
};

type DesignerState = {
  stateVersion: number;
  latestPreviewId: string | null;
  lastAppliedPreviewId: string | null;
  backups: Array<{ id: string; path: string; createdAt: string; previewId: string }>;
};

const DEFAULT_STATE: DesignerState = {
  stateVersion: 0,
  latestPreviewId: null,
  lastAppliedPreviewId: null,
  backups: [],
};

function canonical(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonical).join(",")}]`;
  if (value && typeof value === "object") {
    const entries = Object.entries(value as Record<string, unknown>).sort(([a], [b]) => a.localeCompare(b));
    return `{${entries.map(([key, item]) => `${JSON.stringify(key)}:${canonical(item)}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

function rgb(hex: string): [number, number, number] {
  const value = Number.parseInt(hex.slice(1), 16);
  return [value >> 16, (value >> 8) & 255, value & 255];
}

function luminance(hex: string): number {
  const channels = rgb(hex).map((channel) => {
    const normalized = channel / 255;
    return normalized <= 0.03928 ? normalized / 12.92 : ((normalized + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
}

function contrast(a: string, b: string): number {
  const high = Math.max(luminance(a), luminance(b));
  const low = Math.min(luminance(a), luminance(b));
  return (high + 0.05) / (low + 0.05);
}

function rgba(hex: string, alpha: number): string {
  const [r, g, b] = rgb(hex);
  return `rgba(${r}, ${g}, ${b}, ${alpha})`;
}

function validateContrast(spec: ThemeDraft): string[] {
  const errors: string[] = [];
  const warnings: string[] = [];
  for (const [mode, palette] of [["light", spec.light], ["dark", spec.dark]] as const) {
    const primaryContrast = contrast(palette.text, palette.panel);
    const mutedContrast = contrast(palette.muted, palette.panel);
    if (primaryContrast < 4.5) errors.push(`${mode}.text must reach 4.5:1 contrast against ${mode}.panel; got ${primaryContrast.toFixed(2)}:1.`);
    if (mutedContrast < 3) errors.push(`${mode}.muted must reach 3:1 contrast against ${mode}.panel; got ${mutedContrast.toFixed(2)}:1.`);
    if (contrast(palette.accent, palette.panel) < 1.8) warnings.push(`${mode} accent is subtle against its panel; interactive highlights may feel quiet.`);
  }
  if (luminance(spec.light.background) < 0.52) errors.push("light.background is too dark for the light-mode contract.");
  if (luminance(spec.dark.background) > 0.24) errors.push("dark.background is too bright for the dark-mode contract.");
  if (errors.length) throw new Error(`Theme contrast validation failed: ${errors.join(" ")}`);
  return warnings;
}

function validateArtworkChoice(spec: ThemeDraft): void {
  if (spec.artwork === "generated" && !spec.generatedArtworkId) {
    throw new Error("A registered generatedArtworkId is required when artwork is generated.");
  }
  if (spec.artwork !== "generated" && spec.generatedArtworkId) {
    throw new Error("generatedArtworkId is allowed only when artwork is generated.");
  }
}

async function ensureDirectories(): Promise<void> {
  for (const directory of [
    STATE_ROOT,
    DESIGNER_STATE_ROOT,
    PREVIEWS_DIR,
    BACKUPS_DIR,
    SHARE_ROOT,
    SHARE_EXPORTS_DIR,
    SHARE_IMPORTS_DIR,
    THEMES_ROOT,
    GENERATED_ARTWORK_ROOT,
    GENERATED_ARTWORK_INBOX,
    GENERATED_ARTWORK_LIBRARY,
  ]) {
    await fs.mkdir(directory, { recursive: true, mode: 0o700 });
    const status = await fs.lstat(directory);
    if (status.isSymbolicLink() || !status.isDirectory()) throw new Error(`Controlled state path is not a regular directory: ${directory}`);
    await fs.chmod(directory, 0o700).catch(() => {});
  }
}

async function exists(target: string): Promise<boolean> {
  try {
    await fs.access(target);
    return true;
  } catch {
    return false;
  }
}

async function readJson<T>(target: string, fallback: T): Promise<T> {
  try {
    return JSON.parse(await fs.readFile(target, "utf8")) as T;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return fallback;
    throw error;
  }
}

async function atomicWrite(target: string, value: unknown): Promise<void> {
  await fs.mkdir(path.dirname(target), { recursive: true, mode: 0o700 });
  const temporary = `${target}.${process.pid}.${crypto.randomUUID()}.tmp`;
  try {
    await fs.writeFile(temporary, `${JSON.stringify(value, null, 2)}\n`, { flag: "wx", mode: 0o600 });
    // Set the final mode before the atomic commit. Once rename succeeds there is
    // deliberately no fallible post-commit chmod that could report a false
    // failure even though readers already observe the new state.
    await fs.chmod(temporary, 0o600);
    await fs.rename(temporary, target);
  } finally {
    await fs.rm(temporary, { force: true }).catch(() => {});
  }
}

async function writeImmutableFile(target: string, value: Buffer, label: string): Promise<boolean> {
  const temporary = `${target}.${process.pid}.${crypto.randomUUID()}.tmp`;
  try {
    await fs.writeFile(temporary, value, { flag: "wx", mode: 0o600 });
    await fs.chmod(temporary, 0o600);
    try {
      await fs.link(temporary, target);
      return false;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
      const existing = await readRegularFile(target, MAX_ARTWORK_FILE_BYTES, label);
      if (!existing.equals(value)) throw new Error(`${label} does not match its content identifier.`);
      return true;
    }
  } finally {
    await fs.rm(temporary, { force: true }).catch(() => {});
  }
}

async function validateMutationLockPath(): Promise<void> {
  try {
    const status = await fs.lstat(THEME_MUTATION_LOCK);
    if (status.isSymbolicLink() || !status.isFile() || status.size < 1 || status.size > 64) {
      throw new Error(`Theme mutation lock path is unsafe: ${THEME_MUTATION_LOCK}`);
    }
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
}

async function acquireThemeMutationLock(timeoutMs = 30_000): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    await validateMutationLockPath();
    let acquired = false;
    try {
      await execFileAsync("/usr/bin/shlock", ["-f", THEME_MUTATION_LOCK, "-p", String(process.pid)], {
        timeout: Math.min(5_000, Math.max(1_000, deadline - Date.now())),
        maxBuffer: 64 * 1024,
      });
      acquired = true;
      const owner = (await readRegularFile(THEME_MUTATION_LOCK, 64, "Theme mutation lock"))
        .toString("utf8")
        .trim();
      if (owner !== String(process.pid)) {
        throw new Error("Theme mutation lock ownership could not be verified.");
      }
      return;
    } catch (error) {
      if (acquired) {
        await releaseThemeMutationLock().catch(() => {});
        throw error;
      }
      const code = (error as NodeJS.ErrnoException & { code?: string | number }).code;
      if (typeof code === "string" && code !== "ETIMEDOUT") throw error;
      if (Date.now() >= deadline) break;
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
  }
  throw new Error("Another theme operation is still in progress. Try again after it finishes.");
}

async function releaseThemeMutationLock(): Promise<void> {
  try {
    const initial = await fs.lstat(THEME_MUTATION_LOCK);
    if (initial.isSymbolicLink() || !initial.isFile() || initial.size < 1 || initial.size > 64) return;
    const owner = (await readRegularFile(THEME_MUTATION_LOCK, 64, "Theme mutation lock"))
      .toString("utf8")
      .trim();
    if (owner !== String(process.pid)) return;
    const current = await fs.lstat(THEME_MUTATION_LOCK);
    if (current.dev !== initial.dev || current.ino !== initial.ino) return;
    await fs.unlink(THEME_MUTATION_LOCK);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
}

let localMutationTail: Promise<void> = Promise.resolve();

async function withThemeMutation<T>(task: () => Promise<T>): Promise<T> {
  let releaseLocal!: () => void;
  const previous = localMutationTail;
  localMutationTail = new Promise<void>((resolve) => {
    releaseLocal = resolve;
  });
  await previous;
  try {
    await ensureDirectories();
    await acquireThemeMutationLock();
    let taskFailed = false;
    try {
      return await task();
    } catch (error) {
      taskFailed = true;
      throw error;
    } finally {
      try {
        await releaseThemeMutationLock();
      } catch (releaseError) {
        // Never hide a transaction or recovery error behind secondary lock
        // cleanup trouble; shlock can clear the PID once this process exits.
        if (!taskFailed) throw releaseError;
      }
    }
  } finally {
    releaseLocal();
  }
}

function parseObject(data: Buffer, label: string): Record<string, unknown> {
  let value: unknown;
  try {
    value = JSON.parse(data.toString("utf8"));
  } catch {
    throw new Error(`${label} is not valid JSON.`);
  }
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error(`${label} must be a JSON object.`);
  return value as Record<string, unknown>;
}

function assertExactKeys(value: Record<string, unknown>, allowed: string[], label: string): void {
  const expected = new Set(allowed);
  const extras = Object.keys(value).filter((key) => !expected.has(key));
  const missing = allowed.filter((key) => !(key in value));
  if (extras.length || missing.length) {
    throw new Error(`${label} fields do not match the verified schema.`);
  }
}

async function readRegularFile(target: string, maximum: number, label: string): Promise<Buffer> {
  const initial = await fs.lstat(target);
  if (initial.isSymbolicLink() || !initial.isFile() || initial.size < 1 || initial.size > maximum) {
    throw new Error(`${label} must be a regular file between 1 and ${maximum} bytes.`);
  }
  const handle = await fs.open(target, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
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

function controlledPackagePath(directory: string, fileName: string): string {
  if (
    typeof fileName !== "string"
    || fileName !== fileName.trim()
    || !fileName
    || Buffer.byteLength(fileName, "utf8") > 240
    || fileName.startsWith(".")
    || fileName.includes("/")
    || fileName.includes("\\")
    || path.basename(fileName) !== fileName
    || !fileName.endsWith(".codexskin")
    || /[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/u.test(fileName)
  ) {
    throw new Error("Theme package fileName must be a safe basename ending in .codexskin.");
  }
  return path.join(directory, fileName);
}

async function runThemePack(commandArgs: string[]): Promise<Record<string, unknown>> {
  try {
    const { stdout } = await execFileAsync(process.execPath, [THEME_PACK_PATH, ...commandArgs], {
      cwd: ENGINE_ROOT,
      timeout: 90_000,
      maxBuffer: 8 * 1024 * 1024,
    });
    const result = JSON.parse(stdout) as unknown;
    if (!result || typeof result !== "object" || Array.isArray(result)) throw new Error("Theme package command returned an invalid response.");
    return result as Record<string, unknown>;
  } catch (error) {
    const processError = error as Error & { stderr?: string; stdout?: string };
    const detail = processError.stderr?.trim() || processError.stdout?.trim() || processError.message;
    console.error("Codex Skin theme package subprocess failed:", detail);
    throw new Error("Theme package operation failed local validation. Inspect the package and confirmation values, then retry.");
  }
}

function publicFields(
  value: Record<string, unknown>,
  keys: readonly string[],
): Record<string, unknown> {
  return Object.fromEntries(
    keys.filter((key) => Object.hasOwn(value, key)).map((key) => [key, value[key]]),
  );
}

function untrustedTextSummary(value: unknown): Record<string, unknown> {
  const shared = value && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : {};
  const fields = SHARED_TEXT_FIELDS.map((field) => {
    const textValue = typeof shared[field] === "string" ? shared[field] as string : null;
    return {
      field,
      present: textValue !== null && textValue.length > 0,
      utf8Bytes: textValue === null ? 0 : Buffer.byteLength(textValue, "utf8"),
    };
  });
  return {
    withheldFromModel: true,
    reason: "untrusted-theme-text",
    fields,
  };
}

async function readState(): Promise<DesignerState> {
  let state: DesignerState = DEFAULT_STATE;
  try {
    state = parseObject(
      await readRegularFile(DESIGNER_STATE_PATH, MAX_THEME_FILE_BYTES, "Designer state"),
      "Designer state",
    ) as unknown as DesignerState;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
  const backups = Array.isArray(state.backups) ? state.backups.filter((item) => {
    if (!item || typeof item !== "object") return false;
    const candidate = item as { id?: unknown; path?: unknown; createdAt?: unknown; previewId?: unknown };
    if (typeof candidate.id !== "string" || !/^[0-9]+-(?:[0-9a-f]{16}|import-shared-[0-9a-f]{16})$/.test(candidate.id)) return false;
    if (typeof candidate.path !== "string" || path.dirname(path.resolve(candidate.path)) !== BACKUPS_DIR) return false;
    if (path.basename(candidate.path) !== candidate.id) return false;
    return typeof candidate.createdAt === "string" && typeof candidate.previewId === "string";
  }) : [];
  return {
    stateVersion: Number.isInteger(state.stateVersion) ? state.stateVersion : 0,
    latestPreviewId: state.latestPreviewId || null,
    lastAppliedPreviewId: state.lastAppliedPreviewId || null,
    backups,
  };
}

function buildTheme(previewId: string, spec: ThemeDraft): Record<string, unknown> {
  const dark = { ...spec.dark, line: rgba(spec.dark.accent, 0.28) };
  const light = { ...spec.light, line: rgba(spec.light.accent, 0.22) };
  return {
    schemaVersion: 1,
    id: `ai-${previewId}`,
    name: spec.name,
    brandSubtitle: "AI CODEX SKIN",
    tagline: spec.tagline,
    workTagline: spec.workTagline,
    projectPrefix: "选择项目 · ",
    projectLabel: "◉  选择项目",
    statusText: "AI THEME ONLINE",
    quote: spec.quote,
    image: "__ARTWORK__",
    colors: dark,
    modes: { light, dark },
    design: { radius: spec.radius, blur: spec.blur, density: spec.density },
    ai: { mood: spec.mood, previewId },
  };
}

export async function createPreview(input: unknown): Promise<StoredPreview> {
  const spec = themeDraftSchema.parse(input);
  validateArtworkChoice(spec);
  const warnings = validateContrast(spec);
  const previewId = crypto.createHash("sha256").update(canonical(spec)).digest("hex").slice(0, 16);
  return await withThemeMutation(async () => {
    const previewPath = path.join(PREVIEWS_DIR, `${previewId}.json`);
    const existing = await getPreview(previewId);
    if (existing) return existing;

    const state = await readState();
    const preview: StoredPreview = {
      previewId,
      stateVersion: state.stateVersion + 1,
      createdAt: new Date().toISOString(),
      warnings,
      spec,
      theme: buildTheme(previewId, spec),
    };
    await atomicWrite(previewPath, preview);
    try {
      await atomicWrite(DESIGNER_STATE_PATH, {
        ...state,
        stateVersion: preview.stateVersion,
        latestPreviewId: previewId,
      });
    } catch (error) {
      await fs.rm(previewPath, { force: true }).catch(() => {});
      throw error;
    }
    return preview;
  });
}

export async function getPreview(previewId?: string | null): Promise<StoredPreview | null> {
  const state = await readState();
  const resolved = previewId || state.latestPreviewId;
  if (!resolved || !/^[0-9a-f]{16}$/.test(resolved)) return null;
  try {
    const stored = parseObject(
      await readRegularFile(path.join(PREVIEWS_DIR, `${resolved}.json`), MAX_THEME_FILE_BYTES, "Theme preview"),
      "Theme preview",
    );
    const spec = themeDraftSchema.parse(stored.spec);
    validateArtworkChoice(spec);
    const derivedId = crypto.createHash("sha256").update(canonical(spec)).digest("hex").slice(0, 16);
    if (stored.previewId !== resolved || derivedId !== resolved) throw new Error("Theme preview does not match its content hash.");
    if (!Number.isInteger(stored.stateVersion) || typeof stored.createdAt !== "string" || !Number.isFinite(Date.parse(stored.createdAt))) {
      throw new Error("Theme preview metadata is invalid.");
    }
    return {
      previewId: resolved,
      stateVersion: stored.stateVersion as number,
      createdAt: stored.createdAt,
      warnings: validateContrast(spec),
      spec,
      theme: buildTheme(resolved, spec),
    };
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return null;
    throw error;
  }
}

type ResolvedTheme = {
  directory: string;
  theme: Record<string, unknown>;
  artworkName: string;
  artwork: Buffer;
  shareManifest?: Buffer;
};

function verifyArtworkMagic(artwork: Buffer, extension: string): void {
  const jpeg = artwork.length >= 4 && artwork[0] === 0xff && artwork[1] === 0xd8
    && artwork.at(-2) === 0xff && artwork.at(-1) === 0xd9;
  const png = artwork.length >= 8 && artwork.subarray(0, 8).equals(Buffer.from("89504e470d0a1a0a", "hex"));
  const webp = artwork.length >= 12 && artwork.subarray(0, 4).toString("ascii") === "RIFF"
    && artwork.subarray(8, 12).toString("ascii") === "WEBP";
  if (([".jpg", ".jpeg"].includes(extension) && !jpeg)
      || (extension === ".png" && !png)
      || (extension === ".webp" && !webp)) {
    throw new Error("Theme artwork contents do not match its filename extension.");
  }
}

function controlledGeneratedArtworkPath(fileName: string): string {
  if (
    typeof fileName !== "string"
    || fileName !== fileName.trim()
    || Buffer.byteLength(fileName, "utf8") > 220
    || !/^[A-Za-z0-9][A-Za-z0-9._-]*\.(?:png|jpe?g|webp)$/i.test(fileName)
    || fileName !== path.basename(fileName)
    || fileName.includes("\\")
  ) {
    throw new Error("Generated artwork fileName must be a safe image basename in the controlled inbox.");
  }
  return path.join(GENERATED_ARTWORK_INBOX, fileName);
}

async function inspectDecodedJpeg(target: string): Promise<{ width: number; height: number }> {
  const { stdout } = await execFileAsync("/usr/bin/sips", [
    "-g", "pixelWidth", "-g", "pixelHeight", "-g", "format", target,
  ], { timeout: 30_000, maxBuffer: 512 * 1024 });
  const width = Number(stdout.match(/pixelWidth:\s*(\d+)/)?.[1]);
  const height = Number(stdout.match(/pixelHeight:\s*(\d+)/)?.[1]);
  const format = stdout.match(/format:\s*([^\s]+)/)?.[1]?.toLowerCase();
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1
      || width * height > MAX_ARTWORK_PIXELS) {
    throw new Error("Generated artwork dimensions are invalid or exceed 40 megapixels.");
  }
  if (format !== "jpeg") throw new Error("Generated artwork could not be decoded as JPEG.");
  return { width, height };
}

async function inspectSourceArtworkDimensions(target: string): Promise<void> {
  const { stdout } = await execFileAsync("/usr/bin/sips", [
    "-g", "pixelWidth", "-g", "pixelHeight", target,
  ], { timeout: 30_000, maxBuffer: 512 * 1024 });
  const width = Number(stdout.match(/pixelWidth:\s*(\d+)/)?.[1]);
  const height = Number(stdout.match(/pixelHeight:\s*(\d+)/)?.[1]);
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1
      || width * height > MAX_ARTWORK_PIXELS) {
    throw new Error("Generated artwork source dimensions are invalid or exceed 40 megapixels.");
  }
}

async function normalizeGeneratedArtwork(
  source: Buffer,
  extension: string,
): Promise<{ artwork: Buffer; preview: Buffer; width: number; height: number }> {
  const temporary = await fs.mkdtemp(path.join(DESIGNER_STATE_ROOT, ".generated-artwork-"));
  await fs.chmod(temporary, 0o700).catch(() => {});
  try {
    const sourceCopy = path.join(temporary, `source${extension}`);
    const pixels = path.join(temporary, "pixels.bmp");
    const artworkPath = path.join(temporary, "artwork.jpg");
    const previewPath = path.join(temporary, "preview.jpg");
    await fs.writeFile(sourceCopy, source, { mode: 0o600, flag: "wx" });
    await inspectSourceArtworkDimensions(sourceCopy);
    await execFileAsync("/usr/bin/sips", [
      "-s", "format", "bmp", "-Z", "3200", sourceCopy, "--out", pixels,
    ], { timeout: 90_000, maxBuffer: 2 * 1024 * 1024 });
    await execFileAsync("/usr/bin/sips", [
      "-s", "format", "jpeg", "-s", "formatOptions", "88", pixels, "--out", artworkPath,
    ], { timeout: 90_000, maxBuffer: 2 * 1024 * 1024 });
    await execFileAsync("/usr/bin/sips", [
      "-s", "format", "jpeg", "-s", "formatOptions", "76", "-Z", "1200", artworkPath, "--out", previewPath,
    ], { timeout: 90_000, maxBuffer: 2 * 1024 * 1024 });
    await execFileAsync("/usr/bin/xattr", ["-c", artworkPath], { timeout: 5_000, maxBuffer: 64 * 1024 }).catch(() => {});
    await execFileAsync("/usr/bin/xattr", ["-c", previewPath], { timeout: 5_000, maxBuffer: 64 * 1024 }).catch(() => {});
    const { width, height } = await inspectDecodedJpeg(artworkPath);
    await inspectDecodedJpeg(previewPath);
    const artwork = await readRegularFile(artworkPath, MAX_ARTWORK_FILE_BYTES, "Normalized generated artwork");
    const preview = await readRegularFile(previewPath, MAX_ARTWORK_PREVIEW_BYTES, "Generated artwork preview");
    verifyArtworkMagic(artwork, ".jpg");
    verifyArtworkMagic(preview, ".jpg");
    return { artwork, preview, width, height };
  } finally {
    await fs.rm(temporary, { recursive: true, force: true }).catch(() => {});
  }
}

type RegisteredGeneratedArtwork = {
  artworkId: string;
  sha256: string;
  width: number;
  height: number;
  artwork: Buffer;
  preview: Buffer;
};

async function resolveRegisteredGeneratedArtwork(artworkId: string): Promise<RegisteredGeneratedArtwork> {
  if (!/^generated-[0-9a-f]{64}$/.test(artworkId)) throw new Error("Generated artwork identifier is invalid.");
  const sha256 = artworkId.slice("generated-".length);
  const manifest = parseObject(
    await readRegularFile(path.join(GENERATED_ARTWORK_LIBRARY, `${artworkId}.json`), MAX_MANIFEST_FILE_BYTES, "Generated artwork manifest"),
    "Generated artwork manifest",
  );
  assertExactKeys(manifest, ["format", "version", "artworkId", "sha256", "previewSha256", "width", "height"], "Generated artwork manifest");
  if (manifest.format !== "codex-skin-generated-artwork" || manifest.version !== 1
      || manifest.artworkId !== artworkId || manifest.sha256 !== sha256
      || typeof manifest.previewSha256 !== "string" || !/^[0-9a-f]{64}$/.test(manifest.previewSha256)
      || !Number.isInteger(manifest.width) || !Number.isInteger(manifest.height)
      || Number(manifest.width) < 1 || Number(manifest.height) < 1
      || Number(manifest.width) * Number(manifest.height) > MAX_ARTWORK_PIXELS) {
    throw new Error("Generated artwork manifest failed validation.");
  }
  const artwork = await readRegularFile(
    path.join(GENERATED_ARTWORK_LIBRARY, `${artworkId}.jpg`),
    MAX_ARTWORK_FILE_BYTES,
    "Registered generated artwork",
  );
  const preview = await readRegularFile(
    path.join(GENERATED_ARTWORK_LIBRARY, `${artworkId}.preview.jpg`),
    MAX_ARTWORK_PREVIEW_BYTES,
    "Registered generated artwork preview",
  );
  verifyArtworkMagic(artwork, ".jpg");
  verifyArtworkMagic(preview, ".jpg");
  if (crypto.createHash("sha256").update(artwork).digest("hex") !== sha256
      || crypto.createHash("sha256").update(preview).digest("hex") !== manifest.previewSha256) {
    throw new Error("Registered generated artwork failed checksum verification.");
  }
  return {
    artworkId,
    sha256,
    width: Number(manifest.width),
    height: Number(manifest.height),
    artwork,
    preview,
  };
}

export async function registerGeneratedArtwork(
  fileName: string,
  expectedSha256: string,
): Promise<Record<string, unknown>> {
  return await withThemeMutation(async () => {
    if (!/^[0-9a-f]{64}$/.test(expectedSha256)) throw new Error("Expected generated artwork SHA-256 is invalid.");
    const sourcePath = controlledGeneratedArtworkPath(fileName);
    if (path.dirname(await fs.realpath(sourcePath)) !== await fs.realpath(GENERATED_ARTWORK_INBOX)) {
      throw new Error("Generated artwork escaped the controlled inbox.");
    }
    const source = await readRegularFile(sourcePath, MAX_ARTWORK_FILE_BYTES, "Generated artwork inbox file");
    const extension = path.extname(fileName).toLowerCase();
    verifyArtworkMagic(source, extension);
    const sourceSha256 = crypto.createHash("sha256").update(source).digest("hex");
    if (sourceSha256 !== expectedSha256) throw new Error("Generated artwork changed after its SHA-256 was calculated.");

    const normalized = await normalizeGeneratedArtwork(source, extension);
    const sha256 = crypto.createHash("sha256").update(normalized.artwork).digest("hex");
    const artworkId = `generated-${sha256}`;
    const previewSha256 = crypto.createHash("sha256").update(normalized.preview).digest("hex");
    const manifest = Buffer.from(`${JSON.stringify({
      format: "codex-skin-generated-artwork",
      version: 1,
      artworkId,
      sha256,
      previewSha256,
      width: normalized.width,
      height: normalized.height,
    }, null, 2)}\n`, "utf8");
    const artworkExisted = await writeImmutableFile(
      path.join(GENERATED_ARTWORK_LIBRARY, `${artworkId}.jpg`),
      normalized.artwork,
      "Registered generated artwork",
    );
    const previewExisted = await writeImmutableFile(
      path.join(GENERATED_ARTWORK_LIBRARY, `${artworkId}.preview.jpg`),
      normalized.preview,
      "Registered generated artwork preview",
    );
    const manifestExisted = await writeImmutableFile(
      path.join(GENERATED_ARTWORK_LIBRARY, `${artworkId}.json`),
      manifest,
      "Generated artwork manifest",
    );
    await resolveRegisteredGeneratedArtwork(artworkId);
    return {
      ok: true,
      action: "register-generated-artwork",
      artworkId,
      sha256,
      width: normalized.width,
      height: normalized.height,
      mediaType: "image/jpeg",
      alreadyRegistered: artworkExisted && previewExisted && manifestExisted,
    };
  });
}

export async function getPreviewArtworkMetadata(previewId?: string | null): Promise<Record<string, unknown> | null> {
  const preview = await getPreview(previewId);
  if (!preview || preview.spec.artwork !== "generated" || !preview.spec.generatedArtworkId) return null;
  const registered = await resolveRegisteredGeneratedArtwork(preview.spec.generatedArtworkId);
  return {
    previewId: preview.previewId,
    artworkId: registered.artworkId,
    mediaType: "image/jpeg",
    sha256: registered.sha256,
    data: registered.preview.toString("base64"),
  };
}

async function resolveThemeDirectory(directory: string, label: string): Promise<ResolvedTheme> {
  const status = await fs.lstat(directory);
  if (status.isSymbolicLink() || !status.isDirectory()) throw new Error(`${label} must be a regular directory.`);
  const directoryReal = await fs.realpath(directory);
  const theme = parseObject(
    await readRegularFile(path.join(directoryReal, "theme.json"), MAX_THEME_FILE_BYTES, `${label} configuration`),
    `${label} configuration`,
  );
  if (typeof theme.image !== "string" || theme.image !== path.basename(theme.image)
      || !/\.(?:png|jpe?g|webp)$/i.test(theme.image)) {
    throw new Error(`${label} artwork name is unsafe.`);
  }
  const artworkPath = path.join(directoryReal, theme.image);
  if (path.dirname(await fs.realpath(artworkPath)) !== directoryReal) throw new Error(`${label} artwork escaped its directory.`);
  const artwork = await readRegularFile(artworkPath, MAX_ARTWORK_FILE_BYTES, `${label} artwork`);
  verifyArtworkMagic(artwork, path.extname(theme.image).toLowerCase());
  let shareManifest: Buffer | undefined;
  try {
    const candidate = await readRegularFile(
      path.join(directoryReal, "share-manifest.json"),
      MAX_MANIFEST_FILE_BYTES,
      `${label} share manifest`,
    );
    parseObject(candidate, `${label} share manifest`);
    shareManifest = candidate;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") {
      // Provenance is optional for non-shared themes. An unsafe or malformed
      // provenance file is ignored rather than copied into an undo backup.
    }
  }
  return { directory: directoryReal, theme, artworkName: theme.image, artwork, shareManifest };
}

async function resolveCurrentTheme(): Promise<ResolvedTheme> {
  for (const directory of [ACTIVE_THEME_DIR, BUNDLED_ASSETS_DIR]) {
    try {
      return await resolveThemeDirectory(directory, directory === ACTIVE_THEME_DIR ? "Active theme" : "Bundled theme");
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    }
  }
  throw new Error("No active or bundled theme is available.");
}

function publicPreview(preview: StoredPreview | null): unknown {
  if (!preview) return null;
  return {
    previewId: preview.previewId,
    stateVersion: preview.stateVersion,
    createdAt: preview.createdAt,
    warnings: preview.warnings,
    // Preview state is durable and can be read from a later task. Only the
    // constrained visual fields belong here; free-form model explanations are
    // intentionally not accepted or persisted by themeDraftSchema.
    spec: preview.spec,
  };
}

function publicAiMetadata(value: unknown): Record<string, string> | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const candidate = value as Record<string, unknown>;
  const result: Record<string, string> = {};
  if (typeof candidate.mood === "string" && ["calm", "focused", "playful", "cinematic", "minimal", "warm"].includes(candidate.mood)) {
    result.mood = candidate.mood;
  }
  if (typeof candidate.previewId === "string" && /^[0-9a-f]{16}$/.test(candidate.previewId)) {
    result.previewId = candidate.previewId;
  }
  return Object.keys(result).length ? result : null;
}

export async function getDesignerState(previewId?: string | null): Promise<Record<string, unknown>> {
  const state = await readState();
  const preview = await getPreview(previewId);
  const current = await resolveCurrentTheme();
  const modes = publicModesSchema.safeParse(current.theme.modes);
  const design = publicDesignSchema.safeParse(current.theme.design);
  const rawId = typeof current.theme.id === "string" ? current.theme.id : "";
  const origin = /^shared-[0-9a-f]{16}$/.test(rawId)
    ? "shared"
    : /^ai-[0-9a-f]{16}$/.test(rawId)
      ? "ai"
      : current.directory === await fs.realpath(BUNDLED_ASSETS_DIR)
        ? "bundled"
        : "local";
  const themeRef = crypto.createHash("sha256")
    .update(canonical(current.theme))
    .update("\0")
    .update(current.artwork)
    .digest("hex");
  return {
    kind: "codex-skin-designer",
    stateVersion: state.stateVersion,
    preview: publicPreview(preview),
    active: {
      // Active themes can originate in third-party .codexskin packages. Never
      // return their IDs, names, labels, taglines, quotes, author, or license to
      // the model. The content hash and constrained visual tokens are enough to
      // reason about state without turning embedded text into prompt context.
      themeRef,
      origin,
      modes: modes.success ? modes.data : null,
      design: design.success ? design.data : null,
      ai: publicAiMetadata(current.theme.ai),
    },
    capabilities: {
      lightAndDark: true,
      hotApply: true,
      undo: state.backups.length > 0,
      artworkChoices: ["keep", "bundled", "generated"],
      restartHandoff: {
        automaticAfterApproval: true,
        requiresSeparateAuthorization: true,
        currentTaskWillEnd: true,
      },
      themeSharing: {
        importDoesNotApply: true,
        applyRequiresFingerprint: true,
      },
    },
  };
}

async function copyTheme(source: ResolvedTheme, destination: string): Promise<void> {
  await fs.mkdir(destination, { mode: 0o700 });
  await fs.writeFile(path.join(destination, source.artworkName), source.artwork, { mode: 0o600, flag: "wx" });
  await atomicWrite(path.join(destination, "theme.json"), source.theme);
  if (source.shareManifest) {
    await fs.writeFile(path.join(destination, "share-manifest.json"), source.shareManifest, { mode: 0o600, flag: "wx" });
  }
}

async function unusedBackupId(suffix: string): Promise<string> {
  const base = Date.now();
  for (let offset = 0; offset < 10_000; offset += 1) {
    const candidate = `${base + offset}-${suffix}`;
    try {
      await fs.lstat(path.join(BACKUPS_DIR, candidate));
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") return candidate;
      throw error;
    }
  }
  throw new Error("Could not allocate a unique theme backup ID.");
}

type ActiveThemeSwap = {
  commit: () => Promise<void>;
  rollback: () => Promise<void>;
};

function errorDetail(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

function recoveryFailure(context: string, error: unknown, recoveryPaths: string[]): Error {
  const paths = [...new Set(recoveryPaths)].join(", ");
  return new Error(
    `${context} Automatic rollback failed. Recovery data was preserved at: ${paths}. ${errorDetail(error)}`,
    { cause: error },
  );
}

async function beginActiveThemeSwap(prepared: string): Promise<ActiveThemeSwap> {
  const preparedStatus = await fs.lstat(prepared);
  if (preparedStatus.isSymbolicLink() || !preparedStatus.isDirectory()) {
    throw new Error("Prepared theme must be a regular directory.");
  }
  const stateRootReal = await fs.realpath(STATE_ROOT);
  const preparedReal = await fs.realpath(prepared);
  if (path.dirname(preparedReal) !== stateRootReal) throw new Error("Prepared theme escaped the controlled state root.");

  const displaced = `${ACTIVE_THEME_DIR}.recovery-previous-${process.pid}-${crypto.randomUUID()}`;
  let hadActive = false;
  try {
    const activeStatus = await fs.lstat(ACTIVE_THEME_DIR);
    if (activeStatus.isSymbolicLink() || !activeStatus.isDirectory()) throw new Error("Active theme path is unsafe.");
    hadActive = true;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
  if (hadActive) await fs.rename(ACTIVE_THEME_DIR, displaced);
  try {
    await fs.rename(prepared, ACTIVE_THEME_DIR);
  } catch (error) {
    if (hadActive) {
      try {
        await fs.rename(displaced, ACTIVE_THEME_DIR);
      } catch (rollbackError) {
        throw recoveryFailure(
          `Could not activate the prepared theme (${errorDetail(error)}).`,
          rollbackError,
          [displaced],
        );
      }
    }
    throw error;
  }

  let phase: "active" | "committed" | "rolled-back" = "active";
  return {
    commit: async () => {
      if (phase !== "active") return;
      phase = "committed";
      if (hadActive) await fs.rm(displaced, { recursive: true, force: true }).catch(() => {});
    },
    rollback: async () => {
      if (phase !== "active") return;
      const failedCandidate = `${ACTIVE_THEME_DIR}.recovery-candidate-${process.pid}-${crypto.randomUUID()}`;
      try {
        await fs.rename(ACTIVE_THEME_DIR, failedCandidate);
      } catch (error) {
        throw recoveryFailure(
          "The active theme could not be moved aside while restoring the previous state.",
          error,
          hadActive ? [displaced, ACTIVE_THEME_DIR] : [ACTIVE_THEME_DIR],
        );
      }

      if (hadActive) {
        try {
          await fs.rename(displaced, ACTIVE_THEME_DIR);
        } catch (restoreError) {
          let candidatePath = failedCandidate;
          try {
            await fs.rename(failedCandidate, ACTIVE_THEME_DIR);
            candidatePath = ACTIVE_THEME_DIR;
          } catch {
            // Keep both directories untouched so the caller can recover either
            // the previous theme or the candidate without losing data.
          }
          throw recoveryFailure(
            "The previous active theme could not be restored.",
            restoreError,
            [displaced, candidatePath],
          );
        }
      }

      phase = "rolled-back";
      await fs.rm(failedCandidate, { recursive: true, force: true }).catch(() => {});
    },
  };
}

async function commitThemeAndState(swap: ActiveThemeSwap, nextState: DesignerState): Promise<void> {
  try {
    await atomicWrite(DESIGNER_STATE_PATH, nextState);
  } catch (stateError) {
    try {
      await swap.rollback();
    } catch (rollbackError) {
      throw new Error(
        `Designer state could not be saved (${errorDetail(stateError)}). ${errorDetail(rollbackError)}`,
        { cause: stateError },
      );
    }
    throw new Error(
      `Designer state could not be saved; the previous active theme was restored. ${errorDetail(stateError)}`,
      { cause: stateError },
    );
  }
  await swap.commit();
}

async function hotApply(): Promise<{ live: boolean; detail: string }> {
  const runtime = await readJson<Record<string, unknown>>(RUNTIME_STATE_PATH, {});
  const port = Number(runtime.port);
  if (!Number.isInteger(port) || port < 1024 || port > 65535) {
    return { live: false, detail: "Theme saved; start Codex Skin once to open its loopback CDP session." };
  }
  try {
    await execFileAsync("/bin/bash", [HOT_APPLY_PATH, String(port)], {
      timeout: 18_000,
      maxBuffer: 2 * 1024 * 1024,
      env: { ...process.env, CODEX_SKIN_THEME_LOCK_HELD: "1" },
    });
    return { live: true, detail: `Theme hot-applied on loopback port ${port}.` };
  } catch {
    return {
      live: false,
      detail: "Theme saved, but the verified local hot-apply session was unavailable. No application restart was requested.",
    };
  }
}

export async function exportActiveTheme(author?: string, license?: string): Promise<Record<string, unknown>> {
  await ensureDirectories();
  if (!await exists(path.join(ACTIVE_THEME_DIR, "theme.json"))) {
    throw new Error("No active Codex Skin theme is available to export.");
  }
  const stamp = new Date().toISOString().replace(/[:.]/g, "-");
  const fileName = `codex-skin-${stamp}-${crypto.randomUUID().slice(0, 8)}.codexskin`;
  const output = controlledPackagePath(SHARE_EXPORTS_DIR, fileName);
  const commandArgs = ["export", "--theme-dir", ACTIVE_THEME_DIR, "--output", output];
  if (author) commandArgs.push("--author", author);
  if (license) commandArgs.push("--license", license);
  const result = await runThemePack(commandArgs);
  return {
    ...publicFields(result, [
      "ok", "action", "packageId", "fingerprint", "packageSha256", "bytes",
      "privacyNotice", "artwork",
    ]),
    fileName,
    untrustedText: untrustedTextSummary(result.sharedText),
  };
}

export async function inspectThemePackage(fileName: string): Promise<Record<string, unknown>> {
  await ensureDirectories();
  const input = controlledPackagePath(SHARE_IMPORTS_DIR, fileName);
  const result = await runThemePack(["inspect", "--input", input]);
  if (typeof result.packageSha256 !== "string" || !/^[0-9a-f]{64}$/.test(result.packageSha256)) {
    throw new Error("Theme package inspection did not return a valid package SHA-256.");
  }
  return {
    ...publicFields(result, [
      "ok", "action", "packageId", "fingerprint", "packageSha256",
      "createdAt", "privacyNotice", "modes", "design", "artwork",
    ]),
    // The decoder validated only this package format's fixed source-project
    // marker and version shape. This does not authenticate an author,
    // publisher, repository, or release signature.
    formatValidated: true,
    untrustedText: untrustedTextSummary(result.sharedText),
  };
}

export async function importThemePackage(fileName: string, expectedPackageSha256: string): Promise<Record<string, unknown>> {
  await ensureDirectories();
  if (!/^[0-9a-f]{64}$/.test(expectedPackageSha256)) throw new Error("Expected package SHA-256 is invalid.");
  const input = controlledPackagePath(SHARE_IMPORTS_DIR, fileName);
  const result = await runThemePack([
    "import",
    "--input", input,
    "--themes-root", THEMES_ROOT,
    "--expected-sha256", expectedPackageSha256,
  ]);
  return {
    ...publicFields(result, [
      "ok", "action", "themeId", "fingerprint", "packageSha256", "artwork",
      "alreadyInstalled", "replaced",
    ]),
    importedOnly: true,
    activeThemeChanged: false,
  };
}

async function readImportedTheme(themeId: string, expectedFingerprint: string): Promise<{
  theme: Record<string, unknown>;
  manifest: Record<string, unknown>;
  artwork: Buffer;
}> {
  if (!/^shared-[0-9a-f]{16}$/.test(themeId)) throw new Error("Imported theme ID is invalid.");
  if (!/^[0-9a-f]{64}$/.test(expectedFingerprint)) throw new Error("Imported theme fingerprint is invalid.");
  if (themeId !== `shared-${expectedFingerprint.slice(0, 16)}`) throw new Error("Theme ID does not match the confirmed fingerprint.");
  await ensureDirectories();
  const rootReal = await fs.realpath(THEMES_ROOT);
  const source = path.join(THEMES_ROOT, themeId);
  const sourceStatus = await fs.lstat(source);
  if (sourceStatus.isSymbolicLink() || !sourceStatus.isDirectory()) throw new Error("Imported theme must be a regular directory.");
  const sourceReal = await fs.realpath(source);
  if (path.dirname(sourceReal) !== rootReal) throw new Error("Imported theme escaped the controlled theme library.");

  const manifest = parseObject(
    await readRegularFile(path.join(sourceReal, "share-manifest.json"), MAX_MANIFEST_FILE_BYTES, "Imported theme manifest"),
    "Imported theme manifest",
  );
  assertExactKeys(manifest, [
    "format", "formatVersion", "packageId", "name", "contentSha256", "packageSha256",
    "author", "license", "importedAt",
  ], "Imported theme manifest");
  if (
    manifest.format !== "codex-skin-theme"
    || manifest.formatVersion !== 1
    || manifest.packageId !== themeId
    || manifest.contentSha256 !== expectedFingerprint
    || typeof manifest.packageSha256 !== "string"
    || !/^[0-9a-f]{64}$/.test(manifest.packageSha256)
    || typeof manifest.name !== "string"
    || typeof manifest.importedAt !== "string"
    || !Number.isFinite(Date.parse(manifest.importedAt))
  ) {
    throw new Error("Imported theme manifest does not match the confirmed theme and fingerprint.");
  }
  const theme = parseObject(
    await readRegularFile(path.join(sourceReal, "theme.json"), MAX_THEME_FILE_BYTES, "Imported theme configuration"),
    "Imported theme configuration",
  );
  assertExactKeys(theme, [
    "schemaVersion", "id", "name", "brandSubtitle", "tagline", "workTagline", "projectPrefix",
    "projectLabel", "statusText", "quote", "image", "colors", "modes", "design",
  ], "Imported theme configuration");
  if (theme.schemaVersion !== 1 || theme.id !== themeId || theme.image !== "artwork.jpg") {
    throw new Error("Imported theme configuration does not match its verified package.");
  }
  const artwork = await readRegularFile(
    path.join(sourceReal, "artwork.jpg"),
    MAX_ARTWORK_FILE_BYTES,
    "Imported theme artwork",
  );
  if (artwork[0] !== 0xff || artwork[1] !== 0xd8 || artwork.at(-2) !== 0xff || artwork.at(-1) !== 0xd9) {
    throw new Error("Imported theme artwork is not a complete JPEG image.");
  }
  const shareableTheme = importedShareableThemeSchema.parse(theme);
  if (manifest.name !== shareableTheme.name) throw new Error("Imported theme manifest name does not match its verified theme.");
  const expectedDark = { ...shareableTheme.modes.dark, line: rgba(shareableTheme.modes.dark.accent, 0.28) };
  const expectedLight = { ...shareableTheme.modes.light, line: rgba(shareableTheme.modes.light.accent, 0.22) };
  if (
    canonical(theme.colors) !== canonical(expectedDark)
    || canonical(theme.modes) !== canonical({ light: expectedLight, dark: expectedDark })
    || canonical(theme.design) !== canonical(shareableTheme.design)
  ) {
    throw new Error("Imported theme derived palettes or design tokens changed after verification.");
  }
  const author = manifest.author === null || typeof manifest.author === "string" ? manifest.author : undefined;
  const license = manifest.license === null || typeof manifest.license === "string" ? manifest.license : undefined;
  if (author === undefined || license === undefined) throw new Error("Imported theme attribution fields are invalid.");
  const actualFingerprint = crypto.createHash("sha256")
    .update(canonical({ theme: shareableTheme, author, license }))
    .update("\0")
    .update(artwork)
    .digest("hex");
  if (actualFingerprint !== expectedFingerprint) {
    throw new Error("Imported theme files changed after verification; the confirmed fingerprint no longer matches.");
  }
  return { theme, manifest, artwork };
}

async function verifiedActiveShareFingerprint(current: ResolvedTheme): Promise<string | null> {
  if (current.directory !== await fs.realpath(ACTIVE_THEME_DIR).catch(() => "")) return null;
  try {
    const manifest = parseObject(
      await readRegularFile(
        path.join(current.directory, "share-manifest.json"),
        MAX_MANIFEST_FILE_BYTES,
        "Active shared-theme manifest",
      ),
      "Active shared-theme manifest",
    );
    assertExactKeys(manifest, [
      "format", "formatVersion", "packageId", "name", "contentSha256", "packageSha256",
      "author", "license", "importedAt",
    ], "Active shared-theme manifest");
    const author = manifest.author === null || typeof manifest.author === "string" ? manifest.author : undefined;
    const license = manifest.license === null || typeof manifest.license === "string" ? manifest.license : undefined;
    if (
      manifest.format !== "codex-skin-theme"
      || manifest.formatVersion !== 1
      || manifest.packageId !== current.theme.id
      || manifest.name !== current.theme.name
      || typeof manifest.contentSha256 !== "string"
      || !/^[0-9a-f]{64}$/.test(manifest.contentSha256)
      || typeof manifest.packageSha256 !== "string"
      || !/^[0-9a-f]{64}$/.test(manifest.packageSha256)
      || author === undefined
      || license === undefined
    ) return null;
    const shareableTheme = importedShareableThemeSchema.parse(current.theme);
    const actual = crypto.createHash("sha256")
      .update(canonical({ theme: shareableTheme, author, license }))
      .update("\0")
      .update(current.artwork)
      .digest("hex");
    return manifest.contentSha256 === actual ? actual : null;
  } catch {
    // A missing or malformed provenance manifest only disables the idempotent
    // fast path. The verified imported theme can still safely replace it.
    return null;
  }
}

export async function applyImportedTheme(themeId: string, expectedFingerprint: string): Promise<Record<string, unknown>> {
  return await withThemeMutation(async () => {
    const imported = await readImportedTheme(themeId, expectedFingerprint);
    const current = await resolveCurrentTheme();
    const activeFingerprint = await verifiedActiveShareFingerprint(current);
    const currentMatchesImported = activeFingerprint === expectedFingerprint
      && current.theme.id === themeId
      && canonical(current.theme) === canonical(imported.theme)
      && crypto.createHash("sha256").update(current.artwork).digest("hex")
        === crypto.createHash("sha256").update(imported.artwork).digest("hex");
    if (currentMatchesImported) {
      return {
        ...await getDesignerState(),
        applied: {
          themeId,
          fingerprint: expectedFingerprint,
          alreadyApplied: true,
          live: false,
          detail: "This imported theme is already active; the existing undo point was preserved.",
        },
      };
    }

    const state = await readState();
    const backupId = await unusedBackupId(`import-${themeId}`);
    const backupPath = path.join(BACKUPS_DIR, backupId);
    const prepared = path.join(STATE_ROOT, `.theme-import-${process.pid}-${crypto.randomUUID()}`);
    let committed = false;
    await fs.mkdir(prepared, { recursive: true, mode: 0o700 });
    try {
      await fs.writeFile(path.join(prepared, "artwork.jpg"), imported.artwork, { mode: 0o600, flag: "wx" });
      await atomicWrite(path.join(prepared, "theme.json"), imported.theme);
      await atomicWrite(path.join(prepared, "share-manifest.json"), imported.manifest);
      await execFileAsync(process.execPath, [INJECTOR_PATH, "--check-payload", "--theme-dir", prepared], {
        timeout: 12_000,
        maxBuffer: 2 * 1024 * 1024,
      });
      await copyTheme(current, backupPath);
      const swap = await beginActiveThemeSwap(prepared);
      const backups = [{
        id: backupId,
        path: backupPath,
        createdAt: new Date().toISOString(),
        previewId: `import:${themeId}`,
      }, ...state.backups].slice(0, 8);
      await commitThemeAndState(swap, {
        ...state,
        stateVersion: state.stateVersion + 1,
        lastAppliedPreviewId: null,
        backups,
      });
      committed = true;
    } finally {
      await fs.rm(prepared, { recursive: true, force: true }).catch(() => {});
      if (!committed) await fs.rm(backupPath, { recursive: true, force: true }).catch(() => {});
    }

    for (const stale of state.backups.slice(7)) await fs.rm(stale.path, { recursive: true, force: true }).catch(() => {});
    const live = await hotApply();
    return {
      ...await getDesignerState(),
      applied: { themeId, fingerprint: expectedFingerprint, ...live },
    };
  });
}

export async function applyPreview(previewId: string): Promise<Record<string, unknown>> {
  return await withThemeMutation(async () => {
    const preview = await getPreview(previewId);
    if (!preview || preview.previewId !== previewId) throw new Error("Preview not found. Create a new preview before applying.");
    const current = await resolveCurrentTheme();
    const artworkTheme: { artworkName: string; artwork: Buffer } = preview.spec.artwork === "bundled"
      ? await resolveThemeDirectory(BUNDLED_ASSETS_DIR, "Bundled theme")
      : preview.spec.artwork === "generated" && preview.spec.generatedArtworkId
        ? {
          artworkName: "artwork.jpg",
          artwork: (await resolveRegisteredGeneratedArtwork(preview.spec.generatedArtworkId)).artwork,
        }
        : current;
    const extension = path.extname(artworkTheme.artworkName).toLowerCase();
    const outputArtwork = `background-ai-${previewId}${extension}`;
    const expectedTheme = { ...preview.theme, image: outputArtwork };
    const alreadyApplied = current.theme.id === `ai-${previewId}`
      && canonical(current.theme) === canonical(expectedTheme)
      && crypto.createHash("sha256").update(current.artwork).digest("hex")
        === crypto.createHash("sha256").update(artworkTheme.artwork).digest("hex");
    if (alreadyApplied) {
      const live = await hotApply();
      return {
        ...await getDesignerState(previewId),
        applied: {
          previewId,
          alreadyApplied: true,
          ...live,
          detail: live.live
            ? "This preview was already active and has now been reapplied to the live window; the existing undo point was preserved."
            : "This preview is already saved as active, but the live window still needs the separate restart confirmation shown in the designer card; the existing undo point was preserved.",
        },
      };
    }
    const state = await readState();
    const backupId = await unusedBackupId(previewId);
    const backupPath = path.join(BACKUPS_DIR, backupId);
    const prepared = path.join(STATE_ROOT, `.theme-ai-${process.pid}-${crypto.randomUUID()}`);
    let committed = false;
    await fs.mkdir(prepared, { recursive: true, mode: 0o700 });
    try {
      await fs.writeFile(path.join(prepared, outputArtwork), artworkTheme.artwork, { mode: 0o600, flag: "wx" });
      await atomicWrite(path.join(prepared, "theme.json"), expectedTheme);
      await execFileAsync(process.execPath, [INJECTOR_PATH, "--check-payload", "--theme-dir", prepared], {
        timeout: 12_000,
        maxBuffer: 2 * 1024 * 1024,
      });
      await copyTheme(current, backupPath);
      const swap = await beginActiveThemeSwap(prepared);
      const backups = [{
        id: backupId,
        path: backupPath,
        createdAt: new Date().toISOString(),
        previewId,
      }, ...state.backups].slice(0, 8);
      await commitThemeAndState(swap, {
        ...state,
        stateVersion: state.stateVersion + 1,
        lastAppliedPreviewId: previewId,
        backups,
      });
      committed = true;
    } finally {
      await fs.rm(prepared, { recursive: true, force: true }).catch(() => {});
      if (!committed) await fs.rm(backupPath, { recursive: true, force: true }).catch(() => {});
    }

    for (const stale of state.backups.slice(7)) await fs.rm(stale.path, { recursive: true, force: true }).catch(() => {});
    const live = await hotApply();
    return { ...await getDesignerState(previewId), applied: { previewId, ...live } };
  });
}

export async function undoLastApply(expectedStateVersion?: number): Promise<Record<string, unknown>> {
  return await withThemeMutation(async () => {
    const state = await readState();
    if (expectedStateVersion !== undefined && state.stateVersion !== expectedStateVersion) {
      throw new Error("Designer state changed after widget confirmation; review the current state before undoing.");
    }
    const backup = state.backups[0];
    if (!backup) throw new Error("No Codex Skin theme backup is available to restore.");
    const backupTheme = await resolveThemeDirectory(backup.path, "Theme backup");
    const prepared = path.join(STATE_ROOT, `.theme-undo-${process.pid}-${crypto.randomUUID()}`);
    try {
      await copyTheme(backupTheme, prepared);
      await execFileAsync(process.execPath, [INJECTOR_PATH, "--check-payload", "--theme-dir", prepared], {
        timeout: 12_000,
        maxBuffer: 2 * 1024 * 1024,
      });
      const swap = await beginActiveThemeSwap(prepared);
      await commitThemeAndState(swap, {
        ...state,
        stateVersion: state.stateVersion + 1,
        lastAppliedPreviewId: null,
        backups: state.backups.slice(1),
      });
    } finally {
      await fs.rm(prepared, { recursive: true, force: true }).catch(() => {});
    }
    await fs.rm(backup.path, { recursive: true, force: true }).catch(() => {});
    const live = await hotApply();
    return { ...await getDesignerState(), restored: { backupId: backup.id, ...live } };
  });
}
