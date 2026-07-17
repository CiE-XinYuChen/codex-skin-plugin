import { spawn } from "node:child_process";
import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import process from "node:process";
import readline from "node:readline";
import { fileURLToPath } from "node:url";

const launcherArgument = process.argv[2];
if (!launcherArgument) throw new Error("Usage: node test/stdio-bundle-smoke.mjs <start-ai-designer-macos.sh>");
const launcher = path.resolve(process.cwd(), launcherArgument);

const aiRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const engineRoot = path.resolve(aiRoot, "..");
const bundle = path.join(aiRoot, "dist", "server.mjs");
const testRoot = await fs.mkdtemp(path.join(os.tmpdir(), "codex-skin-bundle-smoke-"));
const home = path.join(testRoot, "home");
const stateRoot = path.join(testRoot, "state");
await fs.mkdir(home, { recursive: true });

async function runShortProcess(command, args, label) {
  const processUnderTest = spawn(command, args, {
    cwd: engineRoot,
    env: { ...process.env, HOME: home, NODE: process.execPath, CODEX_SKIN_TEST_MODE: "1" },
    stdio: ["ignore", "pipe", "pipe"],
  });
  let stdout = "";
  let stderr = "";
  processUnderTest.stdout.on("data", (chunk) => { stdout += chunk.toString(); });
  processUnderTest.stderr.on("data", (chunk) => { stderr += chunk.toString(); });
  const exit = await new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      processUnderTest.kill("SIGTERM");
      reject(new Error(`${label} did not exit promptly`));
    }, 4_000);
    processUnderTest.once("exit", (code, signal) => {
      clearTimeout(timer);
      resolve({ code, signal });
    });
  });
  return { ...exit, stdout, stderr };
}

const directWithoutStdio = await runShortProcess(process.execPath, [bundle], "AI Designer bundle without --stdio");
if (directWithoutStdio.code === 0 || directWithoutStdio.signal) {
  throw new Error(`AI Designer bundle accepted a missing --stdio flag: ${JSON.stringify(directWithoutStdio)}`);
}
if (/https?:\/\/|(?:^|[?&])key=/iu.test(directWithoutStdio.stdout)) {
  throw new Error(`AI Designer bundle printed an HTTP URL or query key to stdout: ${directWithoutStdio.stdout}`);
}

const launcherGuide = await runShortProcess("/bin/bash", [launcher], "AI Designer launcher guide");
if (launcherGuide.code !== 0 || launcherGuide.signal) {
  throw new Error(`AI Designer launcher guide failed: ${JSON.stringify(launcherGuide)}`);
}
if (!launcherGuide.stdout.includes("does not expose a local HTTP endpoint") || !launcherGuide.stdout.includes("Secure MCP Tunnel")) {
  throw new Error(`AI Designer launcher did not return the stdio-only guide: ${launcherGuide.stdout}`);
}
if (/https?:\/\/|(?:^|[?&])key=/iu.test(launcherGuide.stdout)) {
  throw new Error(`AI Designer launcher guide printed an HTTP URL or query key: ${launcherGuide.stdout}`);
}

const child = spawn("/bin/bash", [launcher, "--stdio", "--no-install"], {
  cwd: engineRoot,
  env: {
    ...process.env,
    HOME: home,
    NODE: process.execPath,
    CODEX_SKIN_TEST_MODE: "1",
    CODEX_SKIN_ENGINE_ROOT: engineRoot,
    CODEX_SKIN_STATE_ROOT: stateRoot,
  },
  stdio: ["pipe", "pipe", "pipe"],
});

let nextId = 1;
let stderr = "";
const pending = new Map();
const stdoutLines = readline.createInterface({ input: child.stdout });
child.stderr.on("data", (chunk) => { stderr += chunk.toString(); });
child.once("exit", (code, signal) => {
  if (pending.size === 0) return;
  for (const item of pending.values()) {
    item.reject(new Error(`Bundled MCP exited before replying (code=${code}, signal=${signal}). stderr: ${stderr}`));
  }
  pending.clear();
});
stdoutLines.on("line", (line) => {
  let message;
  try {
    message = JSON.parse(line);
  } catch (error) {
    for (const item of pending.values()) item.reject(new Error(`Non-JSON MCP stdout: ${line}`, { cause: error }));
    pending.clear();
    return;
  }
  if (message.id === undefined) return;
  const item = pending.get(message.id);
  if (!item) return;
  pending.delete(message.id);
  if (message.error) item.reject(new Error(`MCP error ${JSON.stringify(message.error)}`));
  else item.resolve(message.result);
});

function request(method, params = {}) {
  const id = nextId++;
  const response = new Promise((resolve, reject) => pending.set(id, { resolve, reject }));
  child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
  return response;
}

function notify(method, params = {}) {
  child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", method, params })}\n`);
}

const timeout = setTimeout(() => {
  for (const item of pending.values()) item.reject(new Error(`Timed out waiting for bundled MCP. stderr: ${stderr}`));
  pending.clear();
  child.kill("SIGTERM");
}, 12_000);

try {
  const initialized = await request("initialize", {
    protocolVersion: "2025-11-25",
    capabilities: {},
    clientInfo: { name: "codex-skin-offline-bundle-smoke", version: "1.0.0" },
  });
  if (initialized?.serverInfo?.name !== "codex-skin-ai-designer") {
    throw new Error(`Unexpected bundled MCP identity: ${JSON.stringify(initialized?.serverInfo)}`);
  }
  notify("notifications/initialized");

  const tools = await request("tools/list");
  const names = tools.tools.map((tool) => tool.name).sort();
  const expected = [
    "codex_skin_apply_imported_theme",
    "codex_skin_apply_preview",
    "codex_skin_create_preview",
    "codex_skin_export_theme_pack",
    "codex_skin_get_state",
    "codex_skin_handoff_restart",
    "codex_skin_handoff_restart_from_widget",
    "codex_skin_import_theme_pack",
    "codex_skin_inspect_theme_pack",
    "codex_skin_register_generated_artwork",
    "codex_skin_request_user_presence",
    "codex_skin_show_designer",
    "codex_skin_undo_last_apply",
  ];
  if (JSON.stringify(names) !== JSON.stringify(expected)) {
    throw new Error(`Unexpected bundled MCP tools: ${JSON.stringify(names)}`);
  }
  const stateTool = tools.tools.find((tool) => tool.name === "codex_skin_get_state");
  if (stateTool?.annotations?.readOnlyHint !== true || stateTool?.annotations?.openWorldHint !== false) {
    throw new Error("Bundled MCP lost its read-only state annotations.");
  }
  const presenceTool = tools.tools.find((tool) => tool.name === "codex_skin_request_user_presence");
  if (presenceTool?.annotations?.readOnlyHint !== true
      || presenceTool?._meta?.ui?.visibility?.join(",") !== "app") {
    throw new Error("Bundled MCP lost its app-only user-presence boundary.");
  }
  const widgetRestartTool = tools.tools.find((tool) => tool.name === "codex_skin_handoff_restart_from_widget");
  if (widgetRestartTool?.annotations?.readOnlyHint !== false
      || widgetRestartTool?.annotations?.destructiveHint !== true
      || widgetRestartTool?.annotations?.openWorldHint !== false
      || widgetRestartTool?._meta?.ui?.visibility?.join(",") !== "app"
      || !widgetRestartTool?.inputSchema?.properties?.expectedStateVersion
      || !widgetRestartTool?.inputSchema?.properties?.userPresenceToken
      || widgetRestartTool?.inputSchema?.properties?.path
      || widgetRestartTool?.inputSchema?.properties?.command
      || widgetRestartTool?.inputSchema?.properties?.port) {
    throw new Error("Bundled MCP lost the app-only restart-card authorization boundary.");
  }
  const generatedArtworkTool = tools.tools.find((tool) => tool.name === "codex_skin_register_generated_artwork");
  if (generatedArtworkTool?.annotations?.readOnlyHint !== false
      || generatedArtworkTool?.annotations?.destructiveHint !== false
      || generatedArtworkTool?.annotations?.openWorldHint !== false
      || generatedArtworkTool?.inputSchema?.properties?.path
      || !generatedArtworkTool?.inputSchema?.properties?.fileName
      || !generatedArtworkTool?.inputSchema?.properties?.expectedSha256) {
    throw new Error("Bundled MCP lost the controlled generated-artwork boundary.");
  }
  const restartHandoffTool = tools.tools.find((tool) => tool.name === "codex_skin_handoff_restart");
  if (restartHandoffTool?.annotations?.readOnlyHint !== false
      || restartHandoffTool?.annotations?.destructiveHint !== true
      || restartHandoffTool?.annotations?.openWorldHint !== false
      || restartHandoffTool?.inputSchema?.additionalProperties !== false
      || Object.keys(restartHandoffTool?.inputSchema?.properties || {}).length !== 0) {
    throw new Error("Bundled MCP lost the explicit destructive boundary for restart handoff.");
  }
  for (const name of [
    "codex_skin_apply_preview",
    "codex_skin_export_theme_pack",
    "codex_skin_import_theme_pack",
    "codex_skin_apply_imported_theme",
    "codex_skin_handoff_restart",
    "codex_skin_handoff_restart_from_widget",
    "codex_skin_undo_last_apply",
  ]) {
    const tool = tools.tools.find((candidate) => candidate.name === name);
    if (tool?.inputSchema?.properties?.confirmation || tool?.inputSchema?.additionalProperties !== false) {
      throw new Error(`Bundled MCP still accepts false confirmation literals for ${name}.`);
    }
  }

  const resources = await request("resources/list");
  const widgetUri = "ui://codex-skin/designer-v1.html";
  if (!resources.resources.some((resource) => resource.uri === widgetUri)) {
    throw new Error("Bundled MCP did not register the designer resource.");
  }
  const widget = await request("resources/read", { uri: widgetUri });
  const widgetText = widget.contents.map((content) => content.text || "").join("\n");
  if (!widgetText.includes('data-host-theme="dark"') || !widgetText.includes("codex-skin-designer")
      || !widgetText.includes("codexSkin/previewArtwork") || !widgetText.includes("ImageGen artwork")
      || !widgetText.includes("应用按钮已停用") || !widgetText.includes("data-has-artwork")
      || !widgetText.includes("安全重启并应用") || !widgetText.includes("codex_skin_handoff_restart_from_widget")
      || !widgetText.includes("successfulStructured")) {
    throw new Error("Bundled MCP designer resource is incomplete.");
  }

  const state = await request("tools/call", { name: "codex_skin_get_state", arguments: {} });
  if (state.isError || state.structuredContent?.kind !== "codex-skin-designer") {
    throw new Error(`Bundled MCP state call failed: ${JSON.stringify(state)}`);
  }
  if (state.structuredContent?.capabilities?.artworkChoices?.join(",") !== "keep,bundled,generated") {
    throw new Error("Bundled MCP state omitted generated artwork capability.");
  }
  const restartCapability = state.structuredContent?.capabilities?.restartHandoff;
  if (restartCapability?.automaticAfterApproval !== true
      || restartCapability?.requiresSeparateAuthorization !== true
      || restartCapability?.currentTaskWillEnd !== true) {
    throw new Error("Bundled MCP state omitted the separately approved restart handoff boundary.");
  }
  const serialized = JSON.stringify(state);
  for (const forbiddenPath of [home, stateRoot, engineRoot]) {
    if (serialized.includes(forbiddenPath)) throw new Error(`Bundled MCP exposed a local path: ${forbiddenPath}`);
  }

  process.stdout.write(`PASS: stdio-only offline AI Designer rejected a missing transport flag, returned a nonresident launcher guide, and exposed ${names.length} MCP tools including separate model and card restart handoffs plus its widget.\n`);
} catch (error) {
  if (stderr) process.stderr.write(stderr);
  throw error;
} finally {
  clearTimeout(timeout);
  child.stdin.end();
  await new Promise((resolve) => {
    const force = setTimeout(() => { child.kill("SIGTERM"); resolve(); }, 2_000);
    child.once("exit", () => { clearTimeout(force); resolve(); });
  });
  stdoutLines.close();
  await fs.rm(testRoot, { recursive: true, force: true });
}
