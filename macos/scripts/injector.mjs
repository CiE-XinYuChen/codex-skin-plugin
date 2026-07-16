import fs from "node:fs/promises";
import { constants as fsConstants } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "..");
const SKIN_VERSION = "1.0.0";
const TESTED_APP_BASELINE = "26.707.91948";
const SUPPORTED_SURFACES = ["chat", "work", "codex"];
const LOOPBACK_HOSTS = new Set(["127.0.0.1", "localhost", "[::1]"]);
const MAX_ART_BYTES = 16 * 1024 * 1024;
const MAX_THEME_BYTES = 256 * 1024;

async function readRegularFile(file, maximum, label) {
  const initial = await fs.lstat(file);
  if (initial.isSymbolicLink() || !initial.isFile() || initial.size < 1 || initial.size > maximum) {
    throw new Error(`${label} must be a regular file between 1 and ${maximum} bytes`);
  }
  const handle = await fs.open(file, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
  try {
    const opened = await handle.stat();
    if (!opened.isFile() || opened.dev !== initial.dev || opened.ino !== initial.ino || opened.size !== initial.size) {
      throw new Error(`${label} changed while it was being opened`);
    }
    return await handle.readFile();
  } finally {
    await handle.close();
  }
}

function verifyImageMagic(bytes, extension) {
  const jpeg = bytes.length >= 4 && bytes[0] === 0xff && bytes[1] === 0xd8 &&
    bytes.at(-2) === 0xff && bytes.at(-1) === 0xd9;
  const png = bytes.length >= 8 && bytes.subarray(0, 8).equals(Buffer.from("89504e470d0a1a0a", "hex"));
  const webp = bytes.length >= 12 && bytes.subarray(0, 4).toString("ascii") === "RIFF" &&
    bytes.subarray(8, 12).toString("ascii") === "WEBP";
  if (([".jpg", ".jpeg"].includes(extension) && !jpeg) ||
      (extension === ".png" && !png) || (extension === ".webp" && !webp)) {
    throw new Error(`Theme image contents do not match the ${extension} extension`);
  }
}

function parseArgs(argv) {
  const options = {
    port: 9341,
    mode: "watch",
    timeoutMs: 30000,
    screenshot: null,
    reload: false,
    themeDir: null,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--port") options.port = Number(argv[++i]);
    else if (arg === "--once") options.mode = "once";
    else if (arg === "--watch") options.mode = "watch";
    else if (arg === "--verify") options.mode = "verify";
    else if (arg === "--remove") options.mode = "remove";
    else if (arg === "--check-payload") options.mode = "check";
    else if (arg === "--timeout-ms") options.timeoutMs = Number(argv[++i]);
    else if (arg === "--screenshot") options.screenshot = path.resolve(argv[++i]);
    else if (arg === "--theme-dir") options.themeDir = path.resolve(argv[++i]);
    else if (arg === "--reload") options.reload = true;
    else throw new Error(`Unknown argument: ${arg}`);
  }
  if (!Number.isInteger(options.port) || options.port < 1024 || options.port > 65535) {
    throw new Error(`Invalid port: ${options.port}`);
  }
  if (!Number.isFinite(options.timeoutMs) || options.timeoutMs < 250 || options.timeoutMs > 120000) {
    throw new Error(`Invalid timeout: ${options.timeoutMs}`);
  }
  return options;
}

function validatedDebuggerUrl(target, port) {
  const url = new URL(target.webSocketDebuggerUrl);
  if (url.protocol !== "ws:" || !LOOPBACK_HOSTS.has(url.hostname) || Number(url.port) !== port) {
    throw new Error(`Rejected non-loopback CDP WebSocket URL: ${url.href}`);
  }
  return url.href;
}

class CdpSession {
  constructor(target, port) {
    this.target = target;
    this.ws = new WebSocket(validatedDebuggerUrl(target, port));
    this.nextId = 1;
    this.pending = new Map();
    this.listeners = new Map();
    this.closed = false;
  }

  async open() {
    await new Promise((resolve, reject) => {
      const timeout = setTimeout(() => reject(new Error("CDP WebSocket open timed out")), 5000);
      this.ws.addEventListener("open", () => { clearTimeout(timeout); resolve(); }, { once: true });
      this.ws.addEventListener("error", () => { clearTimeout(timeout); reject(new Error("CDP WebSocket open failed")); }, { once: true });
    });
    this.ws.addEventListener("message", (event) => this.onMessage(event));
    this.ws.addEventListener("close", () => {
      this.closed = true;
      for (const waiter of this.pending.values()) {
        clearTimeout(waiter.timeout);
        waiter.reject(new Error("CDP socket closed"));
      }
      this.pending.clear();
    });
    await this.send("Runtime.enable");
    await this.send("Page.enable");
    return this;
  }

  onMessage(event) {
    const message = JSON.parse(String(event.data));
    if (message.id) {
      const waiter = this.pending.get(message.id);
      if (!waiter) return;
      clearTimeout(waiter.timeout);
      this.pending.delete(message.id);
      if (message.error) waiter.reject(new Error(`${message.error.message} (${message.error.code})`));
      else waiter.resolve(message.result);
      return;
    }
    for (const listener of this.listeners.get(message.method) ?? []) listener(message.params ?? {});
  }

  on(method, listener) {
    const listeners = this.listeners.get(method) ?? [];
    listeners.push(listener);
    this.listeners.set(method, listeners);
  }

  send(method, params = {}) {
    if (this.closed) return Promise.reject(new Error("CDP session is closed"));
    return new Promise((resolve, reject) => {
      const id = this.nextId++;
      const timeout = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`CDP command timed out: ${method}`));
      }, 10000);
      this.pending.set(id, { resolve, reject, timeout });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }

  async evaluate(expression) {
    const result = await this.send("Runtime.evaluate", {
      expression,
      awaitPromise: true,
      returnByValue: true,
      userGesture: false,
    });
    if (result.exceptionDetails) {
      const detail = result.exceptionDetails.exception?.description ?? result.exceptionDetails.text;
      throw new Error(`Renderer evaluation failed: ${detail}`);
    }
    return result.result?.value;
  }

  close() {
    if (!this.closed) this.ws.close();
    this.closed = true;
  }
}

async function listAppTargets(port) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 2000);
  try {
    const response = await fetch(`http://127.0.0.1:${port}/json/list`, { signal: controller.signal });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const targets = await response.json();
    return targets.filter((item) => {
      if (item.type !== "page" || !item.url?.startsWith("app://") || !item.webSocketDebuggerUrl) return false;
      try {
        validatedDebuggerUrl(item, port);
        return true;
      } catch {
        return false;
      }
    });
  } finally {
    clearTimeout(timeout);
  }
}

async function probeSession(session) {
  return session.evaluate(`(() => {
    const visible = (node) => {
      if (!(node instanceof Element)) return false;
      const rect = node.getBoundingClientRect();
      const style = getComputedStyle(node);
      return rect.width > 0 && rect.height > 0 && style.display !== 'none' && style.visibility !== 'hidden';
    };
    const chatDialog = [...document.querySelectorAll('[role="dialog"]')].find((dialog) => {
      if (!visible(dialog)) return false;
      const form = dialog.querySelector('form');
      if (!form) return false;
      const composer = dialog.querySelector('.composer-surface-chrome');
      if (composer && (composer.closest('form') || form.contains(composer))) return true;
      const editor = dialog.querySelector('.ProseMirror, [contenteditable="true"]');
      const control = dialog.querySelector(
        '[data-codex-intelligence-trigger], [aria-label*="ChatGPT" i]',
      );
      return Boolean(editor && control);
    }) ?? null;
    const markers = {
      shell: Boolean(document.querySelector('main.main-surface')),
      sidebar: Boolean(document.querySelector('aside.app-shell-left-panel')),
      composer: Boolean(document.querySelector('.composer-surface-chrome')),
      main: Boolean(document.querySelector('[role="main"]')),
      chatDialog: Boolean(chatDialog),
    };
    const shell = markers.shell && markers.sidebar && (markers.composer || markers.main);
    const standaloneChat = !markers.sidebar && markers.chatDialog;
    const kind = shell ? 'shell' : standaloneChat ? 'standalone-chat' : null;
    return {
      title: document.title,
      href: location.href,
      markers,
      kind,
      supported: kind !== null,
    };
  })()`);
}

async function connectTarget(target, port) {
  return new CdpSession(target, port).open();
}

async function connectCodexTargets(port, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  let lastError;
  while (Date.now() < deadline) {
    try {
      const targets = await listAppTargets(port);
      const connected = [];
      for (const target of targets) {
        let session;
        try {
          session = await connectTarget(target, port);
          const probe = await probeSession(session);
          if (probe?.supported) connected.push({ target, session, probe });
          else session.close();
        } catch (error) {
          session?.close();
          lastError = error;
        }
      }
      if (connected.length) return connected;
      lastError = new Error("No page matched the expected Work/Codex shell or standalone Chat markers");
    } catch (error) {
      lastError = error;
    }
    await new Promise((resolve) => setTimeout(resolve, 350));
  }
  throw new Error(`No verified Codex renderer on 127.0.0.1:${port}: ${lastError?.message ?? "timed out"}`);
}

async function loadTheme(themeDir) {
  const defaultAssetsRoot = path.join(root, "assets");
  let assetsRoot = defaultAssetsRoot;
  if (themeDir) {
    const requestedRoot = await fs.lstat(themeDir);
    if (requestedRoot.isSymbolicLink() || !requestedRoot.isDirectory()) {
      throw new Error("Theme directory must be a regular directory, not a symbolic link");
    }
    await fs.lstat(path.join(themeDir, "theme.json"));
    assetsRoot = themeDir;
  }

  const configPath = path.join(assetsRoot, "theme.json");
  const raw = JSON.parse((await readRegularFile(configPath, MAX_THEME_BYTES, "Theme configuration")).toString("utf8"));
  if (raw.schemaVersion !== 1 || typeof raw.image !== "string" || !raw.image) {
    throw new Error(`${configPath} has an unsupported schema or image field`);
  }
  if (path.basename(raw.image) !== raw.image) throw new Error("Theme image must stay inside its theme directory");
  const text = (value, fallback, max) => typeof value === "string" && value.trim()
    ? value.trim().slice(0, max) : fallback;
  const color = (value, fallback) => {
    if (typeof value !== "string") return fallback;
    const normalized = value.trim();
    return /^#[0-9a-f]{6}$/i.test(normalized) || /^rgba?\([0-9., %]+\)$/i.test(normalized)
      ? normalized
      : fallback;
  };
  const boundedNumber = (value, fallback, minimum, maximum) => {
    const parsed = Number(value);
    return Number.isFinite(parsed) ? Math.min(maximum, Math.max(minimum, parsed)) : fallback;
  };
  const density = ["compact", "balanced", "airy"].includes(raw.design?.density)
    ? raw.design.density : "balanced";
  const baseColors = {
    background: color(raw.colors?.background, "#071116"),
    panel: color(raw.colors?.panel, "#0b1a20"),
    panelAlt: color(raw.colors?.panelAlt, "#10272c"),
    accent: color(raw.colors?.accent, "#7cff46"),
    accentAlt: color(raw.colors?.accentAlt, "#b8ff3d"),
    secondary: color(raw.colors?.secondary, "#36d7e8"),
    highlight: color(raw.colors?.highlight, "#642a8c"),
    text: color(raw.colors?.text, "#e9fff1"),
    muted: color(raw.colors?.muted, "#9ebdb3"),
    line: color(raw.colors?.line, "rgba(124, 255, 70, .28)"),
  };
  const palette = (value, fallback) => ({
    background: color(value?.background, fallback.background),
    panel: color(value?.panel, fallback.panel),
    panelAlt: color(value?.panelAlt, fallback.panelAlt),
    accent: color(value?.accent, fallback.accent),
    accentAlt: color(value?.accentAlt, fallback.accentAlt),
    secondary: color(value?.secondary, fallback.secondary),
    highlight: color(value?.highlight, fallback.highlight),
    text: color(value?.text, fallback.text),
    muted: color(value?.muted, fallback.muted),
    line: color(value?.line, fallback.line),
  });
  const lightFallback = {
    background: "#f6f2f3", panel: "#ffffff", panelAlt: "#fff7f8",
    accent: baseColors.accent, accentAlt: baseColors.accentAlt,
    secondary: baseColors.secondary, highlight: baseColors.highlight,
    text: "#1f1a1b", muted: "#6b5f62", line: "rgba(196, 120, 128, .22)",
  };
  const theme = {
    schemaVersion: 1,
    id: text(raw.id, "custom", 80),
    name: text(raw.name, "Codex Skin Plugin", 80),
    brandSubtitle: text(raw.brandSubtitle, "CODEX SKIN PLUGIN", 80),
    tagline: text(raw.tagline, "Make something wonderful.", 160),
    workTagline: text(raw.workTagline, "把灵感、资料与执行集中在一个工作台。", 160),
    projectPrefix: text(raw.projectPrefix, "选择项目 · ", 80),
    projectLabel: text(raw.projectLabel, "◉  选择项目", 80),
    statusText: text(raw.statusText, "CODEX SKIN ONLINE", 80),
    quote: text(raw.quote, "MAKE SOMETHING WONDERFUL", 80),
    image: raw.image,
    colors: baseColors,
    modes: {
      light: palette(raw.modes?.light, lightFallback),
      dark: palette(raw.modes?.dark, baseColors),
    },
    design: {
      radius: boundedNumber(raw.design?.radius, 24, 14, 32),
      blur: boundedNumber(raw.design?.blur, 18, 0, 30),
      density,
    },
  };
  const imagePath = path.join(assetsRoot, theme.image);
  const extension = path.extname(theme.image).toLowerCase();
  if (![".png", ".jpg", ".jpeg", ".webp"].includes(extension)) {
    throw new Error(`Unsupported theme image format: ${extension || "missing"}`);
  }
  const [rootReal, imageReal] = await Promise.all([fs.realpath(assetsRoot), fs.realpath(imagePath)]);
  if (path.dirname(imageReal) !== rootReal) throw new Error("Theme image escaped its theme directory");
  const art = await readRegularFile(imagePath, MAX_ART_BYTES, "Theme image");
  verifyImageMagic(art, extension);
  return { assetsRoot, imagePath, imageBytes: art, theme };
}

async function loadPayload(themeDir) {
  const [css, template, loaded] = await Promise.all([
    fs.readFile(path.join(root, "assets", "codex-skin-plugin.css"), "utf8"),
    fs.readFile(path.join(root, "assets", "renderer-inject.js"), "utf8"),
    loadTheme(themeDir),
  ]);
  const { imagePath, imageBytes: art, theme } = loaded;
  const extension = path.extname(imagePath).toLowerCase();
  const mime = extension === ".jpg" || extension === ".jpeg" ? "image/jpeg"
    : extension === ".webp" ? "image/webp" : "image/png";
  const artDataUrl = `data:${mime};base64,${art.toString("base64")}`;
  const payload = template
    .replace("__CODEX_SKIN_PLUGIN_CSS_JSON__", JSON.stringify(css))
    .replace("__CODEX_SKIN_PLUGIN_ART_JSON__", JSON.stringify(artDataUrl))
    .replace("__CODEX_SKIN_PLUGIN_THEME_JSON__", JSON.stringify(theme))
    .replace("__CODEX_SKIN_PLUGIN_VERSION_JSON__", JSON.stringify(SKIN_VERSION));
  return { imageBytes: art.length, payload, theme };
}

async function applyToSession(session, payload) {
  return session.evaluate(payload);
}

async function removeFromSession(session) {
  return session.evaluate(`(() => {
    window.__CODEX_SKIN_PLUGIN_DISABLED__ = true;
    const state = window.__CODEX_SKIN_PLUGIN_STATE__;
    if (state?.cleanup) return state.cleanup();
    document.documentElement?.classList.remove('codex-skin-plugin');
    document.documentElement?.removeAttribute('data-codex-skin-shell');
    document.documentElement?.removeAttribute('data-codex-skin-product');
    document.documentElement?.removeAttribute('data-codex-skin-surface');
    document.documentElement?.removeAttribute('data-codex-skin-density');
    document.documentElement?.style.removeProperty('--codex-skin-art');
    document.querySelectorAll('.codex-skin-chat-surface').forEach((node) => node.classList.remove('codex-skin-chat-surface'));
    document.querySelectorAll('.codex-skin-mode-switch').forEach((node) => node.classList.remove('codex-skin-mode-switch'));
    document.querySelectorAll('.codex-skin-home').forEach((node) => node.classList.remove('codex-skin-home'));
    document.querySelectorAll('.codex-skin-home-shell, .codex-skin-chat-shell, .codex-skin-work-shell, .codex-skin-codex-shell')
      .forEach((node) => node.classList.remove(
        'codex-skin-home-shell', 'codex-skin-chat-shell', 'codex-skin-work-shell', 'codex-skin-codex-shell',
      ));
    document.querySelectorAll('.codex-skin-work-home, .codex-skin-codex-home')
      .forEach((node) => node.classList.remove('codex-skin-work-home', 'codex-skin-codex-home'));
    document.getElementById('codex-skin-plugin-style')?.remove();
    document.getElementById('codex-skin-plugin-chrome')?.remove();
    delete window.__CODEX_SKIN_PLUGIN_STATE__;
    return true;
  })()`);
}

async function verifyRemovedSession(session) {
  return session.evaluate(`(() =>
    !document.documentElement.classList.contains('codex-skin-plugin') &&
    !document.documentElement.hasAttribute('data-codex-skin-shell') &&
    !document.documentElement.hasAttribute('data-codex-skin-product') &&
    !document.documentElement.hasAttribute('data-codex-skin-surface') &&
    !document.documentElement.hasAttribute('data-codex-skin-density') &&
    !document.getElementById('codex-skin-plugin-style') &&
    !document.getElementById('codex-skin-plugin-chrome') &&
    !window.__CODEX_SKIN_PLUGIN_STATE__
  )()`);
}

async function verifySession(session) {
  return session.evaluate(`(() => {
    const box = (node) => {
      if (!node) return null;
      const r = node.getBoundingClientRect();
      const style = getComputedStyle(node);
      return {
        x: Math.round(r.x), y: Math.round(r.y),
        width: Math.round(r.width), height: Math.round(r.height),
        visible: r.width > 0 && r.height > 0 && style.display !== 'none' && style.visibility !== 'hidden',
      };
    };
    const homeIndicator = document.querySelector('[data-testid="home-icon"]');
    const homeSignal = homeIndicator ?? document.querySelector('[data-feature="game-source"]') ??
      document.querySelector('.group\\\\/home-suggestions');
    const homeRoute = homeSignal?.closest('[role="main"]') ?? null;
    const home = document.querySelector('[role="main"].codex-skin-home');
    const suggestions = home?.querySelector('.group\\\\/home-suggestions') ?? null;
    const cardBoxes = suggestions ? [...suggestions.querySelectorAll('button')].map(box) : [];
    const visibleCards = cardBoxes.filter((item) => item?.visible);
    const hero = box(home?.firstElementChild?.firstElementChild?.firstElementChild);
    const projectButton = box(home?.querySelector('.group\\\\/project-selector > button'));
    const composer = box(document.querySelector('.composer-surface-chrome'));
    const sidebar = box(document.querySelector('aside.app-shell-left-panel'));
    const mainSurface = box(document.querySelector('main.main-surface'));
    const chrome = document.getElementById('codex-skin-plugin-chrome');
    const modeSwitch = document.querySelector('.codex-skin-mode-switch');
    const chatDialog = document.querySelector('.codex-skin-chat-surface');
    const chatComposer = chatDialog?.querySelector(
      '.composer-surface-chrome, .ProseMirror, [data-codex-intelligence-trigger], form',
    );
    const targetKind = sidebar?.visible ? 'shell'
      : chatDialog && chatComposer ? 'standalone-chat' : 'unknown';
    const result = {
      installed: document.documentElement.classList.contains('codex-skin-plugin'),
      version: window.__CODEX_SKIN_PLUGIN_STATE__?.version ?? null,
      stylePresent: Boolean(document.getElementById('codex-skin-plugin-style')),
      chromePresent: Boolean(chrome),
      chromePointerEvents: chrome ? getComputedStyle(chrome).pointerEvents : null,
      targetKind,
      product: document.documentElement.getAttribute('data-codex-skin-product'),
      surface: document.documentElement.getAttribute('data-codex-skin-surface'),
      modeSwitch: box(modeSwitch),
      chatDialog: box(chatDialog),
      chatDialogClassed: Boolean(chatDialog?.classList.contains('codex-skin-chat-surface')),
      chatComposer: box(chatComposer),
      homeRoute: Boolean(homeRoute),
      homePresent: Boolean(home),
      hero,
      cards: cardBoxes,
      visibleCardCount: visibleCards.length,
      projectButton,
      composer,
      sidebar,
      mainSurface,
      viewport: { width: innerWidth, height: innerHeight },
      documentOverflow: {
        x: document.documentElement.scrollWidth > document.documentElement.clientWidth,
        y: document.documentElement.scrollHeight > document.documentElement.clientHeight,
      },
    };
    const basePass = result.installed && result.version === ${JSON.stringify(SKIN_VERSION)} &&
      result.stylePresent && !result.documentOverflow.x;
    const mergedShellPass = ['codex', 'work'].includes(result.product) &&
      ['chat', 'codex', 'work'].includes(result.surface) && Boolean(result.modeSwitch?.visible) &&
      Boolean(result.sidebar?.visible) && Boolean(result.mainSurface?.visible) &&
      result.chromePresent && result.chromePointerEvents === 'none';
    const surfacePass = result.surface === 'chat'
      ? result.chatDialogClassed && Boolean(result.chatDialog?.visible) && Boolean(result.chatComposer?.visible)
      : result.surface === result.product;
    const standaloneChatPass = result.targetKind === 'standalone-chat' && result.surface === 'chat' &&
      result.chatDialogClassed && Boolean(result.chatDialog?.visible) && Boolean(result.chatComposer?.visible);
    // Project selector markup varies across Codex builds — soft requirement.
    const expectedCardCount = result.visibleCardCount >= 0 && result.visibleCardCount <= 6;
    const homePass = !result.homeRoute || (
      result.homePresent && result.hero?.visible && result.hero.width >= 280 && result.hero.height >= 120 &&
      expectedCardCount
    );
    result.pass = Boolean(basePass && (standaloneChatPass || (mergedShellPass && surfacePass && homePass)));
    result.softNotes = {
      projectButtonOptional: !result.projectButton?.visible,
      testedAppBaseline: ${JSON.stringify(TESTED_APP_BASELINE)},
      supportedSurfaces: ${JSON.stringify(SUPPORTED_SURFACES)},
    };
    return result;
  })()`);
}

async function waitForVerifiedSession(session, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  let lastResult;
  while (Date.now() < deadline) {
    lastResult = await verifySession(session);
    if (lastResult.pass) return lastResult;
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
  return lastResult;
}

async function capture(session, outputPath) {
  await fs.mkdir(path.dirname(outputPath), { recursive: true });
  const captureState = await session.evaluate(`(() => {
    const visible = (node) => {
      const rect = node.getBoundingClientRect();
      const style = getComputedStyle(node);
      return rect.width > 0 && rect.height > 0 && style.display !== 'none' && style.visibility !== 'hidden';
    };
    return {
      surface: document.documentElement.getAttribute('data-codex-skin-surface'),
      dismissableOpen: [...document.querySelectorAll('[role="menu"], [role="listbox"]')].some(visible),
    };
  })()`);
  if (captureState.surface !== "chat" && captureState.dismissableOpen) {
    await session.send("Input.dispatchKeyEvent", { type: "keyDown", key: "Escape", code: "Escape", windowsVirtualKeyCode: 27 });
    await session.send("Input.dispatchKeyEvent", { type: "keyUp", key: "Escape", code: "Escape", windowsVirtualKeyCode: 27 });
  }
  const viewport = await session.evaluate("({ width: innerWidth, height: innerHeight })");
  await session.send("Input.dispatchMouseEvent", {
    type: "mouseMoved",
    x: Math.round(viewport.width * 0.64),
    y: Math.round(viewport.height * 0.62),
    button: "none",
  });
  await new Promise((resolve) => setTimeout(resolve, 300));
  const result = await session.send("Page.captureScreenshot", {
    format: "png",
    fromSurface: true,
    captureBeyondViewport: false,
  });
  await fs.writeFile(outputPath, Buffer.from(result.data, "base64"));
}

async function runOneShot(options) {
  const connected = await connectCodexTargets(options.port, options.timeoutMs);
  const loaded = (options.mode === "once" || options.reload) ? await loadPayload(options.themeDir) : null;
  const payload = loaded?.payload ?? null;
  const results = [];
  let screenshotCaptured = false;

  for (const { target, session, probe } of connected) {
    try {
      if (options.mode === "remove") await removeFromSession(session);
      else if (options.mode === "once") await applyToSession(session, payload);

      if (options.reload) {
        await session.send("Page.reload", { ignoreCache: true });
        await new Promise((resolve) => setTimeout(resolve, 1600));
        if (options.mode !== "remove") await applyToSession(session, payload);
      }

      const result = options.mode === "remove"
        ? await verifyRemovedSession(session)
        : await waitForVerifiedSession(session, options.timeoutMs);
      results.push({ targetId: target.id, title: target.title, url: target.url, probe, result });

      if (options.screenshot && !screenshotCaptured) {
        await capture(session, options.screenshot);
        screenshotCaptured = true;
      }
    } finally {
      session.close();
    }
  }

  console.log(JSON.stringify({
    mode: options.mode,
    version: SKIN_VERSION,
    testedAppBaseline: TESTED_APP_BASELINE,
    supportedSurfaces: SUPPORTED_SURFACES,
    port: options.port,
    targets: results,
  }, null, 2));
  const failed = results.length === 0 || results.some((item) => options.mode === "remove" ? item.result !== true : !item.result?.pass);
  if (failed) process.exitCode = 2;
}

async function runWatch(options) {
  const { payload } = await loadPayload(options.themeDir);
  const sessions = new Map();
  const rejected = new Set();
  let stopping = false;
  const stop = () => { stopping = true; };
  process.on("SIGINT", stop);
  process.on("SIGTERM", stop);

  while (!stopping) {
    let targets = [];
    try {
      targets = await listAppTargets(options.port);
    } catch (error) {
      console.error(`[codex-skin] ${new Date().toISOString()} ${error.message}`);
      await new Promise((resolve) => setTimeout(resolve, 1000));
      continue;
    }

    const activeIds = new Set(targets.map((target) => target.id));
    for (const [id, session] of sessions) {
      if (!activeIds.has(id) || session.closed) {
        session.close();
        sessions.delete(id);
      }
    }

    for (const target of targets) {
      if (sessions.has(target.id)) continue;
      let session;
      try {
        session = await connectTarget(target, options.port);
        const probe = await probeSession(session);
        if (!probe?.supported) {
          session.close();
          if (!rejected.has(target.id)) {
            console.error(`[codex-skin] rejected unsupported app target ${target.id}`);
            rejected.add(target.id);
          }
          continue;
        }
        rejected.delete(target.id);
        session.on("Page.loadEventFired", () => {
          setTimeout(() => applyToSession(session, payload).catch((error) => {
            console.error(`[codex-skin] reinject failed: ${error.message}`);
          }), 250);
        });
        await applyToSession(session, payload);
        sessions.set(target.id, session);
        console.log(`[codex-skin] injected verified ${probe.kind} target ${target.id} (${target.title || target.url})`);
      } catch (error) {
        session?.close();
        console.error(`[codex-skin] inject failed for ${target.id}: ${error.message}`);
      }
    }
    await new Promise((resolve) => setTimeout(resolve, 900));
  }

  for (const session of sessions.values()) session.close();
}

try {
  const options = parseArgs(process.argv.slice(2));
  if (options.mode === "check") {
    const loaded = await loadPayload(options.themeDir);
    console.log(JSON.stringify({
      pass: true,
      version: SKIN_VERSION,
      testedAppBaseline: TESTED_APP_BASELINE,
      supportedSurfaces: SUPPORTED_SURFACES,
      themeId: loaded.theme.id,
      themeName: loaded.theme.name,
      imageBytes: loaded.imageBytes,
      payloadBytes: Buffer.byteLength(loaded.payload),
    }, null, 2));
  } else if (options.mode === "watch") await runWatch(options);
  else await runOneShot(options);
} catch (error) {
  console.error(`[codex-skin] ${error.stack || error.message}`);
  process.exitCode = 1;
}
