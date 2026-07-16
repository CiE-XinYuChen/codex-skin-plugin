import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";

const here = path.dirname(fileURLToPath(import.meta.url));
const aiRoot = path.resolve(here, "..");
const distRoot = path.join(aiRoot, "dist");
const output = path.join(distRoot, "server.mjs");

await fs.rm(distRoot, { recursive: true, force: true });
await fs.mkdir(distRoot, { recursive: true, mode: 0o755 });

const result = await build({
  entryPoints: [path.join(aiRoot, "src", "server.ts")],
  outfile: output,
  bundle: true,
  platform: "node",
  format: "esm",
  target: "node20",
  legalComments: "external",
  banner: {
    js: 'import { createRequire as __codexSkinCreateRequire } from "node:module"; const require = __codexSkinCreateRequire(import.meta.url);',
  },
  metafile: true,
  sourcemap: false,
  logLevel: "info",
});

function packageRootForInput(input) {
  const normalized = input.split(path.sep).join("/");
  const marker = "/node_modules/";
  const markerIndex = normalized.lastIndexOf(marker);
  const relativeStart = markerIndex >= 0 ? markerIndex + marker.length :
    normalized.startsWith("node_modules/") ? "node_modules/".length : -1;
  if (relativeStart < 0) return null;
  const remainder = normalized.slice(relativeStart);
  const parts = remainder.split("/");
  const packageParts = parts[0]?.startsWith("@") ? parts.slice(0, 2) : parts.slice(0, 1);
  if (packageParts.length < 1 || packageParts.some((part) => !part)) return null;
  const prefix = markerIndex >= 0 ? normalized.slice(0, relativeStart) : "node_modules/";
  return path.resolve(aiRoot, prefix, ...packageParts);
}

const packageRoots = new Set();
for (const input of Object.keys(result.metafile.inputs)) {
  const packageRoot = packageRootForInput(input);
  if (packageRoot) packageRoots.add(packageRoot);
}

const notices = [];
for (const packageRoot of [...packageRoots].sort()) {
  let metadata;
  try {
    metadata = JSON.parse(await fs.readFile(path.join(packageRoot, "package.json"), "utf8"));
  } catch {
    continue;
  }
  const name = typeof metadata.name === "string" ? metadata.name : path.basename(packageRoot);
  const version = typeof metadata.version === "string" ? metadata.version : "unknown";
  const license = typeof metadata.license === "string" ? metadata.license : "See included notice";
  const entries = await fs.readdir(packageRoot).catch(() => []);
  const noticeFiles = entries
    .filter((entry) => /^(license|licence|notice|copying)(\.|$)/iu.test(entry))
    .sort((left, right) => left.localeCompare(right));
  const texts = [];
  for (const noticeFile of noticeFiles) {
    const fullPath = path.join(packageRoot, noticeFile);
    const status = await fs.lstat(fullPath).catch(() => null);
    if (!status?.isFile() || status.size > 512 * 1024) continue;
    texts.push(`--- ${noticeFile} ---\n${(await fs.readFile(fullPath, "utf8")).trim()}`);
  }
  notices.push([
    `================================================================================`,
    `${name}@${version}`,
    `Declared license: ${license}`,
    texts.length ? texts.join("\n\n") : "No standalone license file was published in this installed package; consult its package metadata and upstream source.",
  ].join("\n"));
}

const header = [
  "Codex Skin AI Designer — third-party software notices",
  "",
  "This file is generated from the exact dependency files included in dist/server.mjs.",
  "The project MIT license does not replace the licenses listed below.",
  "Additional preserved source comments are in server.mjs.LEGAL.txt.",
  "",
].join("\n");
await fs.writeFile(path.join(distRoot, "THIRD_PARTY_LICENSES.txt"), `${header}${notices.join("\n\n")}\n`, { mode: 0o644 });
const legalCommentsPath = `${output}.LEGAL.txt`;
try {
  await fs.access(legalCommentsPath);
} catch {
  await fs.writeFile(
    legalCommentsPath,
    "No separate legal comments were emitted by esbuild. See THIRD_PARTY_LICENSES.txt for the bundled dependency licenses and notices.\n",
    { mode: 0o644 },
  );
}

const outputStatus = await fs.stat(output);
if (outputStatus.size < 100_000) throw new Error("AI Designer bundle is unexpectedly small.");
if (notices.length < 1) throw new Error("No third-party package notices were generated.");

process.stdout.write(`Built ${path.relative(aiRoot, output)} with ${notices.length} third-party package notices.\n`);
