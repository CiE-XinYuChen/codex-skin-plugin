import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "..");
const rendererSource = fs.readFileSync(path.join(root, "assets", "renderer-inject.js"), "utf8");
const cssSource = fs.readFileSync(path.join(root, "assets", "codex-skin-plugin.css"), "utf8");
const injectorSource = fs.readFileSync(path.join(root, "scripts", "injector.mjs"), "utf8");

class FakeStyle {
  constructor() {
    this.values = new Map();
    this.setCalls = 0;
  }

  getPropertyValue(name) {
    return this.values.get(name) ?? "";
  }

  setProperty(name, value) {
    this.setCalls += 1;
    this.values.set(name, String(value));
  }

  removeProperty(name) {
    this.values.delete(name);
  }
}

class FakeClassList {
  constructor(...names) {
    this.names = new Set(names.filter(Boolean));
  }

  contains(name) {
    return this.names.has(name);
  }

  add(...names) {
    names.forEach((name) => this.names.add(name));
  }

  remove(...names) {
    names.forEach((name) => this.names.delete(name));
  }

  toggle(name, force) {
    const enabled = force === undefined ? !this.names.has(name) : Boolean(force);
    if (enabled) this.names.add(name);
    else this.names.delete(name);
    return enabled;
  }

  toString() {
    return [...this.names].join(" ");
  }
}

class FakeElement {
  constructor(tagName, options = {}) {
    this.tagName = tagName.toUpperCase();
    this.attributes = new Map(Object.entries(options.attributes ?? {}));
    this.classList = new FakeClassList(...(options.classes ?? []));
    this.style = new FakeStyle();
    this.dataset = {};
    this.children = [];
    this.parentElement = null;
    this.textContent = options.text ?? "";
    this.rect = options.rect ?? { x: 0, y: 0, left: 0, top: 0, width: 640, height: 480 };
    this.computed = {
      display: "block",
      visibility: "visible",
      backgroundColor: "rgb(18, 20, 28)",
      colorScheme: "dark",
      pointerEvents: "auto",
      ...(options.computed ?? {}),
    };
  }

  get className() {
    return this.classList.toString();
  }

  get innerText() {
    return this.textContent;
  }

  getAttribute(name) {
    return this.attributes.get(name) ?? null;
  }

  setAttribute(name, value) {
    this.attributes.set(name, String(value));
  }

  removeAttribute(name) {
    this.attributes.delete(name);
  }

  hasAttribute(name) {
    return this.attributes.has(name);
  }

  appendChild(child) {
    child.parentElement = this;
    this.children.push(child);
    return child;
  }

  contains(candidate) {
    for (let node = candidate; node; node = node.parentElement) {
      if (node === this) return true;
    }
    return false;
  }

  closest(selector) {
    for (let node = this; node; node = node.parentElement) {
      if (selector === "form" && node.tagName === "FORM") return node;
      if (selector === '[role="main"]' && node.getAttribute("role") === "main") return node;
    }
    return null;
  }

  querySelector(selector) {
    return this.querySelectorAll(selector)[0] ?? null;
  }

  querySelectorAll(selector) {
    const descendants = [];
    const visit = (node) => {
      for (const child of node.children) {
        descendants.push(child);
        visit(child);
      }
    };
    visit(this);
    if (selector === "form") return descendants.filter((node) => node.tagName === "FORM");
    if (selector === ".composer-surface-chrome") {
      return descendants.filter((node) => node.classList.contains("composer-surface-chrome"));
    }
    if (selector === '.ProseMirror, [contenteditable="true"]') {
      return descendants.filter((node) => node.classList.contains("ProseMirror") || node.hasAttribute("contenteditable"));
    }
    if (selector === '[data-feature="game-source"]') {
      return descendants.filter((node) => node.getAttribute("data-feature") === "game-source");
    }
    if (selector.includes("data-codex-intelligence-trigger") || selector.includes('aria-label*="ChatGPT"')) {
      return descendants.filter((node) => node.hasAttribute("data-codex-intelligence-trigger") ||
        String(node.getAttribute("aria-label") ?? "").includes("ChatGPT"));
    }
    return [];
  }

  getBoundingClientRect() {
    return this.rect;
  }

  remove() {
    if (this.parentElement) {
      this.parentElement.children = this.parentElement.children.filter((child) => child !== this);
      this.parentElement = null;
    }
  }
}

class FakeMutationObserver {
  constructor(callback) {
    this.callback = callback;
    this.observeCalls = 0;
    this.disconnectCalls = 0;
  }

  observe() {
    this.observeCalls += 1;
  }

  disconnect() {
    this.disconnectCalls += 1;
  }
}

function createDocument({ structuralChat, dialogText, gameSourceHome }) {
  const html = new FakeElement("html", { classes: ["electron-dark"] });
  const head = new FakeElement("head");
  const body = new FakeElement("body");
  const dialog = new FakeElement("section", {
    attributes: { role: "dialog", "aria-label": "任意已有对话" },
    text: dialogText,
    rect: { x: 40, y: 40, left: 40, top: 40, width: 520, height: 600 },
  });
  const form = new FakeElement("form");
  const main = gameSourceHome ? new FakeElement("main", { attributes: { role: "main" } }) : null;
  const gameSource = gameSourceHome
    ? new FakeElement("div", { attributes: { "data-feature": "game-source" } })
    : null;
  dialog.appendChild(form);
  if (structuralChat) form.appendChild(new FakeElement("div", { classes: ["composer-surface-chrome"] }));
  if (main && gameSource) main.appendChild(gameSource);
  html.appendChild(head);
  html.appendChild(body);
  body.appendChild(dialog);
  if (main) body.appendChild(main);
  const allNodes = [html, head, body, dialog, form, ...form.children, ...[main, gameSource].filter(Boolean)];

  const document = {
    documentElement: html,
    head,
    body,
    title: "Runtime contract",
    querySelector(selector) {
      return this.querySelectorAll(selector)[0] ?? null;
    },
    querySelectorAll(selector) {
      if (selector === '[role="dialog"]') return [dialog];
      if (selector === '[role="main"]') return main ? [main] : [];
      if (selector === '[role="main"].codex-skin-home') {
        return main?.classList.contains("codex-skin-home") ? [main] : [];
      }
      if (selector === "main") return main ? [main] : [];
      if (selector.startsWith(".")) {
        const names = selector.split(",").map((part) => part.trim().slice(1));
        return allNodes.filter((node) => names.some((name) => node.classList.contains(name)));
      }
      return [];
    },
    getElementById(id) {
      return allNodes.find((node) => node.id === id) ?? null;
    },
    createElement(tagName) {
      const node = new FakeElement(tagName);
      allNodes.push(node);
      return node;
    },
  };
  return { document, dialog, html, main };
}

function executeRenderer(structuralChat, dialogText = "这里没有产品名称", gameSourceHome = false) {
  const { document, dialog, html, main } = createDocument({ structuralChat, dialogText, gameSourceHome });
  const window = {
    addEventListener() {},
    removeEventListener() {},
    matchMedia() {
      return { matches: true, addEventListener() {}, removeEventListener() {} };
    },
  };
  const source = rendererSource
    .replace("__CODEX_SKIN_PLUGIN_CSS_JSON__", JSON.stringify("/* test */"))
    .replace("__CODEX_SKIN_PLUGIN_ART_JSON__", JSON.stringify("data:image/png;base64,iVBORw0KGgo="))
    .replace("__CODEX_SKIN_PLUGIN_THEME_JSON__", JSON.stringify({
      id: "runtime-contract",
      name: "Runtime Contract",
      modes: { dark: { background: "#101018", text: "#ffffff" } },
      design: { density: "airy", radius: 24, blur: 18 },
    }))
    .replace("__CODEX_SKIN_PLUGIN_VERSION_JSON__", JSON.stringify("1.0.0"));
  const intervals = [];
  const context = {
    window,
    document,
    Element: FakeElement,
    MutationObserver: FakeMutationObserver,
    getComputedStyle: (node) => node.computed,
    Blob,
    Uint8Array,
    atob,
    URL: { createObjectURL: () => "blob:runtime-contract", revokeObjectURL() {} },
    setInterval: (callback) => { intervals.push(callback); return intervals.length; },
    clearInterval() {},
    setTimeout: () => 1,
    clearTimeout() {},
    console,
  };
  const result = vm.runInNewContext(source, context, { filename: "renderer-inject.js" });
  return { result, window, dialog, html, main };
}

const chat = executeRenderer(true);
assert.equal(chat.result.surface, "chat", "structural Quick Chat must be detected without English copy");
assert.equal(chat.html.getAttribute("data-codex-skin-surface"), "chat");
assert.equal(chat.dialog.classList.contains("codex-skin-chat-surface"), true);
assert.equal(chat.html.style.getPropertyValue("--cs-density-scale"), "1.08");

const initialStyleWrites = chat.html.style.setCalls;
chat.window.__CODEX_SKIN_PLUGIN_STATE__.ensure();
assert.equal(chat.html.style.setCalls, initialStyleWrites, "idempotent ensure must not rewrite inline theme styles");

const unrelated = executeRenderer(false, "Configure ChatGPT integration");
assert.equal(unrelated.result.surface, "unknown", "copy alone must not classify a generic form as Chat");
assert.equal(unrelated.dialog.classList.contains("codex-skin-chat-surface"), false);

const emptyHome = executeRenderer(false, "无关表单", true);
assert.equal(
  emptyHome.main.classList.contains("codex-skin-home"),
  true,
  "a game-source home signal must work without home-icon or suggestion cards",
);
assert.match(rendererSource, /candidate\.querySelector\('\[data-feature="game-source"\]'\) \|\|/);

const selectorLiteral = rendererSource.match(
  /candidate\.querySelector\((['"]\.group(?:\\.|[^'"])+home-suggestions['"])\)/,
)?.[1];
assert.ok(selectorLiteral, "home suggestions selector literal must be present");
assert.equal(vm.runInNewContext(selectorLiteral), ".group\\/home-suggestions",
  "direct renderer template must produce exactly one CSS escape");

const chatBlock = cssSource.match(/html\.codex-skin-plugin \.codex-skin-chat-surface \{([\s\S]*?)\n\}/)?.[1];
assert.ok(chatBlock, "Chat surface CSS block must exist");
assert.doesNotMatch(chatBlock, /^\s*width\s*:/m, "theme must not override native Quick Chat width");
assert.match(chatBlock, /^\s*max-width\s*:/m);
assert.match(cssSource, /calc\(126px \* var\(--cs-density-scale, 1\)\)/);
assert.match(cssSource, /border: 1px solid var\(--cs-line\)/);

assert.match(injectorSource, /const standaloneChat = !markers\.sidebar && markers\.chatDialog;/);
assert.match(injectorSource, /probe\?\.supported/);
assert.match(injectorSource, /targetKind === 'standalone-chat'/);
assert.doesNotMatch(rendererSource, /dataset\.dream(?:Shell|Product|Surface)/);

console.log("PASS: localized Chat detection, empty-home fallback, idempotent injection, native Chat sizing, tokens, and standalone target contract.");
