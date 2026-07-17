import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { execFile, spawn } from "node:child_process";
import { once } from "node:events";
import { promisify } from "node:util";
import { fileURLToPath } from "node:url";

const execFileAsync = promisify(execFile);
const testRoot = path.dirname(fileURLToPath(import.meta.url));
const engineRoot = path.resolve(testRoot, "../..");
const stateRoot = await fs.mkdtemp(path.join(os.tmpdir(), "codex-skin-ai-transaction-"));
const activeTheme = path.join(stateRoot, "theme");
const designerRoot = path.join(stateRoot, "ai-designer");
const designerState = path.join(designerRoot, "state.json");
const backupsRoot = path.join(designerRoot, "backups");

process.env.CODEX_SKIN_ENGINE_ROOT = engineRoot;
process.env.CODEX_SKIN_STATE_ROOT = stateRoot;

function canonical(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonical).join(",")}]`;
  if (value && typeof value === "object") {
    const entries = Object.entries(value as Record<string, unknown>).sort(([a], [b]) => a.localeCompare(b));
    return `{${entries.map(([key, item]) => `${JSON.stringify(key)}:${canonical(item)}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

async function readJson(target: string): Promise<Record<string, unknown>> {
  return JSON.parse(await fs.readFile(target, "utf8")) as Record<string, unknown>;
}

function draft(name: string, accent: string) {
  return {
    name,
    mood: "focused" as const,
    tagline: `${name} chat workspace`,
    workTagline: `${name} work workspace`,
    quote: "State follows theme",
    density: "balanced" as const,
    radius: 22,
    blur: 16,
    artwork: "keep" as const,
    light: {
      background: "#F6F3F4",
      panel: "#FFFFFF",
      panelAlt: "#FFF7F8",
      accent,
      accentAlt: "#C83250",
      secondary: "#4257B2",
      highlight: "#7D3C98",
      text: "#2B2224",
      muted: "#6A5B5F",
    },
    dark: {
      background: "#0E1018",
      panel: "#151824",
      panelAlt: "#1D2130",
      accent: "#FF7B8B",
      accentAlt: "#FFADB7",
      secondary: "#8D98FF",
      highlight: "#C985D8",
      text: "#F9F3F5",
      muted: "#B9AEB3",
    },
  };
}

try {
  await fs.mkdir(activeTheme, { recursive: true, mode: 0o700 });
  const bundled = await readJson(path.join(engineRoot, "assets", "theme.json"));
  const bundledImage = String(bundled.image);
  await fs.copyFile(path.join(engineRoot, "assets", bundledImage), path.join(activeTheme, bundledImage));
  await fs.copyFile(path.join(engineRoot, "assets", "theme.json"), path.join(activeTheme, "theme.json"));

  const engine = await import(`../src/theme-engine.ts?transaction=${crypto.randomUUID()}`);
  const first = await engine.createPreview(draft("First", "#B52342"));
  await engine.applyPreview(first.previewId);
  assert.equal((await readJson(path.join(activeTheme, "theme.json"))).id, `ai-${first.previewId}`);
  const stateAfterFirstApply = await readJson(designerState);
  const idempotentPreview = await engine.applyPreview(first.previewId);
  assert.equal((idempotentPreview.applied as Record<string, unknown>).alreadyApplied, true);
  assert.equal((idempotentPreview.applied as Record<string, unknown>).live, false);
  assert.match(String((idempotentPreview.applied as Record<string, unknown>).detail), /restart confirmation shown in the designer card/);
  assert.equal((await readJson(designerState)).stateVersion, stateAfterFirstApply.stateVersion);
  const publicStateAfterApply = await engine.getDesignerState();
  const publicActiveAi = (publicStateAfterApply.active as Record<string, unknown>).ai as Record<string, unknown>;
  assert.deepEqual(publicActiveAi, { mood: "focused", previewId: first.previewId });
  assert.equal("rationale" in publicActiveAi, false, "Free-form AI rationale must not be stored or returned to the model.");
  const persistedFirst = await readJson(path.join(designerRoot, "previews", `${first.previewId}.json`));
  assert.equal(
    "rationale" in (persistedFirst.spec as Record<string, unknown>),
    false,
    "Free-form AI rationale must not be persisted in preview state.",
  );

  const generatedInbox = path.join(stateRoot, "generated-artwork", "inbox");
  const generatedFileName = `imagegen-selected${path.extname(bundledImage).toLowerCase()}`;
  const generatedInboxFile = path.join(generatedInbox, generatedFileName);
  await fs.copyFile(path.join(engineRoot, "assets", bundledImage), generatedInboxFile);
  const generatedSource = await fs.readFile(generatedInboxFile);
  const generatedSourceSha256 = crypto.createHash("sha256").update(generatedSource).digest("hex");
  await assert.rejects(
    engine.registerGeneratedArtwork("../outside.png", generatedSourceSha256),
    /safe image basename/,
  );
  await assert.rejects(
    engine.registerGeneratedArtwork(generatedFileName, "0".repeat(64)),
    /changed after its SHA-256/,
  );
  const generatedSymlinkName = `imagegen-symlink${path.extname(bundledImage).toLowerCase()}`;
  await fs.symlink(generatedFileName, path.join(generatedInbox, generatedSymlinkName));
  await assert.rejects(
    engine.registerGeneratedArtwork(generatedSymlinkName, generatedSourceSha256),
    /regular file/,
  );

  const registered = await engine.registerGeneratedArtwork(generatedFileName, generatedSourceSha256);
  assert.match(String(registered.artworkId), /^generated-[0-9a-f]{64}$/);
  assert.equal(registered.mediaType, "image/jpeg");
  assert.ok(Number(registered.width) > 0 && Number(registered.height) > 0);
  const registeredAgain = await engine.registerGeneratedArtwork(generatedFileName, generatedSourceSha256);
  assert.equal(registeredAgain.artworkId, registered.artworkId);
  assert.equal(registeredAgain.alreadyRegistered, true);
  await assert.rejects(
    engine.createPreview({ ...draft("Missing Generated ID", "#B52342"), artwork: "generated" }),
    /generatedArtworkId is required/,
  );
  const generatedPreview = await engine.createPreview({
    ...draft("ImageGen Preview", "#B52342"),
    artwork: "generated" as const,
    generatedArtworkId: String(registered.artworkId),
  });
  const generatedMetadata = await engine.getPreviewArtworkMetadata(generatedPreview.previewId);
  assert.equal(generatedMetadata?.previewId, generatedPreview.previewId);
  assert.equal(generatedMetadata?.artworkId, registered.artworkId);
  assert.match(String(generatedMetadata?.data), /^[A-Za-z0-9+/]+={0,2}$/);
  await engine.applyPreview(generatedPreview.previewId);
  const generatedActiveTheme = await readJson(path.join(activeTheme, "theme.json"));
  assert.equal(generatedActiveTheme.id, `ai-${generatedPreview.previewId}`);
  assert.equal(
    crypto.createHash("sha256").update(await fs.readFile(path.join(activeTheme, String(generatedActiveTheme.image)))).digest("hex"),
    registered.sha256,
  );
  await engine.undoLastApply();
  assert.equal((await readJson(path.join(activeTheme, "theme.json"))).id, `ai-${first.previewId}`);

  const second = await engine.createPreview(draft("Second", "#A11E65"));
  const activeBeforeFailure = await fs.readFile(path.join(activeTheme, "theme.json"));
  const stateBeforeFailure = await fs.readFile(designerState);
  const backupsBeforeFailure = (await fs.readdir(backupsRoot)).sort();
  await execFileAsync("/usr/bin/chflags", ["uchg", designerState]);
  try {
    await assert.rejects(
      engine.applyPreview(second.previewId),
      /Designer state could not be saved; the previous active theme was restored/,
    );
  } finally {
    await execFileAsync("/usr/bin/chflags", ["nouchg", designerState]);
  }
  assert.deepEqual(await fs.readFile(path.join(activeTheme, "theme.json")), activeBeforeFailure);
  assert.deepEqual(await fs.readFile(designerState), stateBeforeFailure);
  assert.deepEqual((await fs.readdir(backupsRoot)).sort(), backupsBeforeFailure);
  assert.equal((await fs.readdir(stateRoot)).some((name) => name.includes("recovery-")), false);

  await engine.undoLastApply();
  assert.equal((await readJson(path.join(activeTheme, "theme.json"))).id, bundled.id);
  assert.deepEqual(await fs.readdir(backupsRoot), []);

  const concurrent = await Promise.all([
    engine.createPreview(draft("Concurrent A", "#A92B3F")),
    engine.createPreview(draft("Concurrent B", "#96396F")),
  ]);
  assert.equal(new Set(concurrent.map((preview) => preview.stateVersion)).size, 2);

  const mutationLock = path.join(stateRoot, ".theme-mutation.lock");
  const holder = spawn(process.execPath, [
    "-e",
    `const { execFileSync } = require("node:child_process");
     const { unlinkSync } = require("node:fs");
     const lock = process.argv[1];
     execFileSync("/usr/bin/shlock", ["-f", lock, "-p", String(process.pid)]);
     process.stdout.write("locked\\n");
     setTimeout(() => { unlinkSync(lock); }, 600);`,
    mutationLock,
  ], { stdio: ["ignore", "pipe", "pipe"] });
  const holderClosed = new Promise<number | null>((resolve) => holder.once("close", resolve));
  await once(holder.stdout, "data");
  const waitStarted = Date.now();
  await engine.createPreview(draft("Cross Process", "#883F7A"));
  assert.ok(Date.now() - waitStarted >= 400, "The mutation should wait for another process to release shlock.");
  assert.equal(await holderClosed, 0);

  const artwork = path.join(stateRoot, "shared-artwork.jpg");
  await execFileAsync("/usr/bin/sips", [
    "-s", "format", "jpeg",
    path.join(engineRoot, "assets", bundledImage),
    "--out", artwork,
  ]);
  const artworkBytes = await fs.readFile(artwork);
  const dark = {
    background: "#0E1018", panel: "#151824", panelAlt: "#1D2130", accent: "#FF7B8B",
    accentAlt: "#FFADB7", secondary: "#8D98FF", highlight: "#C985D8", text: "#F9F3F5", muted: "#B9AEB3",
  };
  const light = {
    background: "#F6F3F4", panel: "#FFFFFF", panelAlt: "#FFF7F8", accent: "#B52342",
    accentAlt: "#C83250", secondary: "#4257B2", highlight: "#7D3C98", text: "#2B2224", muted: "#6A5B5F",
  };
  const shareable = {
    name: "Verified Shared Theme",
    brandSubtitle: "SHARED CODEX SKIN",
    tagline: "Verified shared chat workspace",
    workTagline: "Verified shared work workspace",
    projectPrefix: "选择项目 ·",
    projectLabel: "◉  选择项目",
    statusText: "SHARED THEME ONLINE",
    quote: "Verify the whole fingerprint",
    modes: { light, dark },
    design: { radius: 22, blur: 16, density: "balanced" },
  };
  const fingerprint = crypto.createHash("sha256")
    .update(canonical({ theme: shareable, author: null, license: null }))
    .update("\0")
    .update(artworkBytes)
    .digest("hex");
  const themeId = `shared-${fingerprint.slice(0, 16)}`;
  const importedRoot = path.join(stateRoot, "themes", themeId);
  const importedTheme = {
    schemaVersion: 1,
    id: themeId,
    ...shareable,
    image: "artwork.jpg",
    colors: { ...dark, line: "rgba(255, 123, 139, 0.28)" },
    modes: {
      light: { ...light, line: "rgba(181, 35, 66, 0.22)" },
      dark: { ...dark, line: "rgba(255, 123, 139, 0.28)" },
    },
  };
  const importedManifest = {
    format: "codex-skin-theme",
    formatVersion: 1,
    packageId: themeId,
    name: shareable.name,
    contentSha256: fingerprint,
    packageSha256: "a".repeat(64),
    author: null,
    license: null,
    importedAt: new Date().toISOString(),
  };
  await fs.mkdir(importedRoot, { recursive: true, mode: 0o700 });
  await fs.writeFile(path.join(importedRoot, "theme.json"), `${JSON.stringify(importedTheme, null, 2)}\n`);
  await fs.copyFile(artwork, path.join(importedRoot, "artwork.jpg"));
  await fs.writeFile(path.join(importedRoot, "share-manifest.json"), `${JSON.stringify(importedManifest, null, 2)}\n`);

  await engine.applyImportedTheme(themeId, fingerprint);
  const stateAfterImport = await readJson(designerState);
  const idempotent = await engine.applyImportedTheme(themeId, fingerprint);
  assert.equal((idempotent.applied as Record<string, unknown>).alreadyApplied, true);
  assert.equal((await readJson(designerState)).stateVersion, stateAfterImport.stateVersion);

  const activeManifestPath = path.join(activeTheme, "share-manifest.json");
  const falseProvenance = { ...importedManifest, contentSha256: "b".repeat(64) };
  await fs.writeFile(activeManifestPath, `${JSON.stringify(falseProvenance, null, 2)}\n`);
  const reapplied = await engine.applyImportedTheme(themeId, fingerprint);
  assert.notEqual((reapplied.applied as Record<string, unknown>).alreadyApplied, true);
  assert.equal(Number((await readJson(designerState)).stateVersion), Number(stateAfterImport.stateVersion) + 1);

  await assert.rejects(fs.lstat(path.join(stateRoot, ".theme-mutation.lock")), { code: "ENOENT" });
  process.stdout.write("PASS: AI theme mutations are serialized, transactional, and verify full shared-theme fingerprints.\n");
} finally {
  await execFileAsync("/usr/bin/chflags", ["-R", "nouchg", stateRoot]).catch(() => {});
  await fs.rm(stateRoot, { recursive: true, force: true });
}
