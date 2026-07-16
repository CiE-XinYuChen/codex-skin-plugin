((cssText, artDataUrl, themeConfig) => {
  const STATE_KEY = "__CODEX_SKIN_PLUGIN_STATE__";
  const DISABLED_KEY = "__CODEX_SKIN_PLUGIN_DISABLED__";
  const STYLE_ID = "codex-skin-plugin-style";
  const CHROME_ID = "codex-skin-plugin-chrome";
  const SHELL_ATTR = "data-codex-skin-shell";
  const PRODUCT_ATTR = "data-codex-skin-product";
  const SURFACE_ATTR = "data-codex-skin-surface";
  const DENSITY_ATTR = "data-codex-skin-density";
  const VERSION = __CODEX_SKIN_PLUGIN_VERSION_JSON__;
  const THEME = themeConfig && typeof themeConfig === "object" ? themeConfig : {};
  const THEME_VARIABLES = [
    "--cs-bg", "--cs-panel", "--cs-panel-2", "--cs-green", "--cs-lime",
    "--cs-cyan", "--cs-purple", "--cs-text", "--cs-muted", "--cs-line",
    "--codex-skin-name", "--codex-skin-tagline", "--codex-skin-project-prefix",
    "--codex-skin-project-label", "--codex-skin-surface-title",
    "--codex-skin-surface-subtitle", "--codex-skin-surface-tagline",
    "--cs-radius-panel", "--cs-radius-card", "--cs-glass-blur", "--cs-density-scale",
  ];
  const OBSERVER_OPTIONS = {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: ["class", "aria-label", "data-theme", "data-appearance", "data-color-mode", "style"],
  };
  window[DISABLED_KEY] = false;

  const previous = window[STATE_KEY];
  if (previous?.observer) previous.observer.disconnect();
  if (previous?.timer) clearInterval(previous.timer);
  if (previous?.scheduler?.timeout) clearTimeout(previous.scheduler.timeout);
  if (previous?.resizeHandler) window.removeEventListener("resize", previous.resizeHandler);
  if (previous?.mediaHandler && previous?.mediaQuery) {
    try { previous.mediaQuery.removeEventListener("change", previous.mediaHandler); } catch {}
  }
  if (previous?.artUrl) URL.revokeObjectURL(previous.artUrl);

  const artUrl = (() => {
    const comma = artDataUrl.indexOf(",");
    const mime = /^data:([^;,]+)/.exec(artDataUrl)?.[1] || "image/png";
    const binary = atob(artDataUrl.slice(comma + 1));
    const bytes = new Uint8Array(binary.length);
    for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
    return URL.createObjectURL(new Blob([bytes], { type: mime }));
  })();

  const cssString = (value) => JSON.stringify(String(value ?? ""));

  const setStyleProperty = (node, name, value) => {
    if (!node?.style || node.style.getPropertyValue(name) === value) return;
    node.style.setProperty(name, value);
  };

  const setAttribute = (node, name, value) => {
    if (!node || node.getAttribute(name) === value) return;
    node.setAttribute(name, value);
  };

  const toggleClass = (node, name, enabled) => {
    if (!node || node.classList.contains(name) === enabled) return;
    node.classList.toggle(name, enabled);
  };

  const setText = (node, value) => {
    if (node && node.textContent !== value) node.textContent = value;
  };

  const parseRgb = (value) => {
    if (!value || value === "transparent") return null;
    const m = String(value).match(/rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)/i);
    if (!m) return null;
    return { r: Number(m[1]), g: Number(m[2]), b: Number(m[3]) };
  };

  const luminance = ({ r, g, b }) => {
    const lin = [r, g, b].map((c) => {
      const x = c / 255;
      return x <= 0.03928 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4;
    });
    return 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2];
  };

  /** Detect Codex app light/dark shell for CSS branching. */
  const detectShellMode = () => {
    const root = document.documentElement;
    const body = document.body;
    const cls = `${root.className || ""} ${body?.className || ""}`.toLowerCase();

    if (/\b(dark|theme-dark|appearance-dark)\b/.test(cls)) return "dark";
    if (/\b(light|theme-light|appearance-light)\b/.test(cls)) return "light";

    const dataTheme = (
      root.getAttribute("data-theme") ||
      root.getAttribute("data-appearance") ||
      root.getAttribute("data-color-mode") ||
      body?.getAttribute("data-theme") ||
      body?.getAttribute("data-appearance") ||
      ""
    ).toLowerCase();
    if (dataTheme.includes("dark")) return "dark";
    if (dataTheme.includes("light")) return "light";

    // Radios in profile menu (if present in DOM)
    const checked = document.querySelector('input[name="appearance-theme"]:checked');
    if (checked) {
      const label = (checked.getAttribute("aria-label") || checked.value || "").toLowerCase();
      if (label.includes("暗") || label.includes("dark")) return "dark";
      if (label.includes("浅") || label.includes("light")) return "light";
      if (label.includes("系统") || label.includes("system")) {
        return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
      }
    }

    try {
      const cs = getComputedStyle(root).colorScheme || "";
      if (cs.includes("dark") && !cs.includes("light")) return "dark";
      if (cs.includes("light") && !cs.includes("dark")) return "light";
    } catch {}

    // Background luminance of main surfaces
    const samples = [
      body,
      document.querySelector("main.main-surface"),
      document.querySelector("aside.app-shell-left-panel"),
    ].filter(Boolean);
    let votesLight = 0;
    let votesDark = 0;
    for (const el of samples) {
      try {
        const rgb = parseRgb(getComputedStyle(el).backgroundColor);
        if (!rgb) continue;
        const L = luminance(rgb);
        if (L >= 0.55) votesLight += 1;
        else if (L <= 0.25) votesDark += 1;
      } catch {}
    }
    if (votesLight > votesDark) return "light";
    if (votesDark > votesLight) return "dark";

    try {
      if (window.matchMedia("(prefers-color-scheme: dark)").matches) return "dark";
    } catch {}
    return "light";
  };

  const isVisible = (node) => {
    if (!(node instanceof Element)) return false;
    const rect = node.getBoundingClientRect();
    const style = getComputedStyle(node);
    return rect.width > 0 && rect.height > 0 && style.display !== "none" && style.visibility !== "hidden";
  };

  const normalizedText = (node) => String(node?.innerText || node?.textContent || "")
    .trim().replace(/\s+/g, " ");

  const detectProductMode = () => {
    const sidebar = document.querySelector("aside.app-shell-left-panel");
    const labelled = document.querySelector(
      'button[aria-label^="Switch mode"], button[aria-label^="切换模式"]',
    );
    const fallback = [...(sidebar?.querySelectorAll("button") || [])].find((button) => {
      const value = normalizedText(button);
      return /^(?:Codex|ChatGPT\s*Work)$/i.test(value);
    });
    const modeSwitch = labelled || fallback || null;

    for (const candidate of document.querySelectorAll(".codex-skin-mode-switch")) {
      if (candidate !== modeSwitch) candidate.classList.remove("codex-skin-mode-switch");
    }
    toggleClass(modeSwitch, "codex-skin-mode-switch", true);

    const descriptor = `${modeSwitch?.getAttribute("aria-label") || ""} ${normalizedText(modeSwitch)}`.toLowerCase();
    if (/chatgpt\s*work|\bwork\b|工作/.test(descriptor)) return { product: "work", modeSwitch };
    if (/codex/.test(descriptor)) return { product: "codex", modeSwitch };

    // Compatibility fallback for pre-merge Codex builds that had no product switcher.
    const legacyShell = Boolean(sidebar && document.querySelector("main.main-surface"));
    return { product: legacyShell ? "codex" : "unknown", modeSwitch };
  };

  const detectChatSurface = () => {
    const dialogs = [...document.querySelectorAll('[role="dialog"]')].filter(isVisible);
    const chatDialog = dialogs.find((dialog) => {
      const form = dialog.querySelector("form");
      if (!form) return false;

      // The current merged app gives Quick Chat its native composer chrome.
      // This structural signature is stable across locales and does not turn
      // unrelated forms that merely mention ChatGPT into a chat surface.
      const composer = dialog.querySelector(".composer-surface-chrome");
      if (composer && (composer.closest("form") || form.contains(composer))) return true;

      // Compatibility path for older chat renderers: require an actual editor
      // plus a ChatGPT-specific control, never copy alone.
      const editor = dialog.querySelector('.ProseMirror, [contenteditable="true"]');
      const chatControl = dialog.querySelector(
        '[data-codex-intelligence-trigger], [aria-label*="ChatGPT" i]',
      );
      return Boolean(editor && chatControl);
    }) || null;

    for (const candidate of document.querySelectorAll(".codex-skin-chat-surface")) {
      if (candidate !== chatDialog) candidate.classList.remove("codex-skin-chat-surface");
    }
    toggleClass(chatDialog, "codex-skin-chat-surface", true);
    return chatDialog;
  };

  const detectSurface = () => {
    const { product, modeSwitch } = detectProductMode();
    const chatDialog = detectChatSurface();
    return {
      product,
      surface: chatDialog ? "chat" : product,
      modeSwitch,
      chatDialog,
    };
  };

  const applyTheme = (root, shell, product, surface) => {
    const colors = THEME.modes?.[shell] || THEME.colors || {};
    const accent = colors.accent || (shell === "light" ? "#e25563" : "#7cff46");
    const accentAlt = colors.accentAlt || accent;
    const secondary = colors.secondary || (shell === "light" ? "#f3a8af" : "#36d7e8");
    const highlight = colors.highlight || (shell === "light" ? "#c93d4c" : "#642a8c");

    let variables;
    if (shell === "light") {
      variables = {
        "--cs-bg": colors.background || "#f6f2f3",
        "--cs-panel": colors.panel || "#ffffff",
        "--cs-panel-2": colors.panelAlt || "#fff7f8",
        "--cs-green": accent,
        "--cs-lime": accentAlt,
        "--cs-cyan": secondary,
        "--cs-purple": highlight,
        "--cs-text": colors.text || "#1f1a1b",
        "--cs-muted": colors.muted || "#6b5f62",
        "--cs-line": colors.line || "rgba(196, 120, 128, .22)",
      };
    } else {
      variables = {
        "--cs-bg": colors.background || "#071116",
        "--cs-panel": colors.panel || "#0b1a20",
        "--cs-panel-2": colors.panelAlt || "#10272c",
        "--cs-green": accent,
        "--cs-lime": accentAlt,
        "--cs-cyan": secondary,
        "--cs-purple": highlight,
        "--cs-text": colors.text || "#e9fff1",
        "--cs-muted": colors.muted || "#9ebdb3",
        "--cs-line": colors.line || "rgba(124, 255, 70, .28)",
      };
    }

    for (const [name, value] of Object.entries(variables)) {
      if (typeof value === "string" && value) setStyleProperty(root, name, value);
    }
    const radius = Math.min(32, Math.max(14, Number(THEME.design?.radius) || 24));
    const blur = Math.min(30, Math.max(0, Number(THEME.design?.blur) || 18));
    const densityScale = THEME.design?.density === "compact" ? .9 : THEME.design?.density === "airy" ? 1.08 : 1;
    setStyleProperty(root, "--cs-radius-panel", `${radius}px`);
    setStyleProperty(root, "--cs-radius-card", `${Math.max(12, radius - 3)}px`);
    setStyleProperty(root, "--cs-glass-blur", `${blur}px`);
    setStyleProperty(root, "--cs-density-scale", String(densityScale));
    setStyleProperty(root, "--codex-skin-name", cssString(THEME.name || "Codex Skin Plugin"));
    setStyleProperty(root, "--codex-skin-tagline", cssString(THEME.tagline || "Make something wonderful."));
    setStyleProperty(root, "--codex-skin-project-prefix", cssString(THEME.projectPrefix || "选择项目 · "));
    setStyleProperty(root, "--codex-skin-project-label", cssString(THEME.projectLabel || "◉  选择项目"));
    const modeName = product === "work" ? "WORK" : "CODEX";
    setStyleProperty(
      root,
      "--codex-skin-surface-title",
      cssString(`${THEME.name || "Codex Skin Plugin"} · ${modeName}`),
    );
    setStyleProperty(
      root,
      "--codex-skin-surface-subtitle",
      cssString(surface === "chat" ? "ASK · EXPLORE · CREATE" : product === "work" ? "CREATE · RESEARCH · DELIVER" : "BUILD · DEBUG · SHIP"),
    );
    setStyleProperty(
      root,
      "--codex-skin-surface-tagline",
      cssString(product === "work"
        ? THEME.workTagline || "把灵感、资料与执行集中在一个工作台。"
        : THEME.tagline || "把喜欢的画面变成可交互的 Codex 工作台。"),
    );
  };

  const existingStyle = document.getElementById(STYLE_ID);
  if (existingStyle) {
    setText(existingStyle, cssText);
    if (existingStyle.dataset.codexSkinVersion !== VERSION) existingStyle.dataset.codexSkinVersion = VERSION;
  }

  let observer = null;
  const ensureTheme = (root) => {
    const shell = detectShellMode();
    const detected = detectSurface();
    const { product, surface, chatDialog } = detected;
    toggleClass(root, "codex-skin-plugin", true);
    setAttribute(root, SHELL_ATTR, shell);
    setAttribute(root, PRODUCT_ATTR, product);
    setAttribute(root, SURFACE_ATTR, surface);
    setAttribute(root, DENSITY_ATTR, THEME.design?.density || "balanced");
    setStyleProperty(root, "--codex-skin-art", `url("${artUrl}")`);
    applyTheme(root, shell, product, surface);

    let style = document.getElementById(STYLE_ID);
    if (!style) {
      style = document.createElement("style");
      style.id = STYLE_ID;
      (document.head || root).appendChild(style);
    }
    if (style.dataset.codexSkinVersion !== VERSION) {
      setText(style, cssText);
      style.dataset.codexSkinVersion = VERSION;
    }

    const shellMain = document.querySelector("main.main-surface") || document.querySelector("main");
    const homeIndicator = document.querySelector('[data-testid="home-icon"]');
    const home = homeIndicator?.closest('[role="main"]') ||
      [...document.querySelectorAll('[role="main"]')].find((candidate) =>
        candidate.querySelector('[data-feature="game-source"]') ||
        candidate.querySelector('.group\\/home-suggestions')) || null;
    for (const candidate of document.querySelectorAll('[role="main"].codex-skin-home')) {
      if (candidate !== home) candidate.classList.remove("codex-skin-home");
    }
    toggleClass(home, "codex-skin-home", true);
    for (const candidate of document.querySelectorAll(".codex-skin-work-home, .codex-skin-codex-home")) {
      if (candidate !== home) candidate.classList.remove("codex-skin-work-home", "codex-skin-codex-home");
    }
    toggleClass(home, "codex-skin-work-home", product === "work");
    toggleClass(home, "codex-skin-codex-home", product === "codex");

    const state = window[STATE_KEY];
    if (state) {
      state.product = product;
      state.surface = surface;
    }

    if (!shellMain || !document.body) return;
    toggleClass(shellMain, "codex-skin-home-shell", Boolean(home));
    toggleClass(shellMain, "codex-skin-chat-shell", surface === "chat");
    toggleClass(shellMain, "codex-skin-work-shell", surface === "work");
    toggleClass(shellMain, "codex-skin-codex-shell", surface === "codex");
    let chrome = document.getElementById(CHROME_ID);
    if (!chrome || chrome.parentElement !== document.body) {
      chrome?.remove();
      chrome = document.createElement("div");
      chrome.id = CHROME_ID;
      chrome.setAttribute("aria-hidden", "true");
      chrome.innerHTML = `
        <div class="codex-skin-brand">
          <span class="codex-skin-portal-mark">◉</span>
          <span><b></b><small></small></span>
        </div>
        <div class="codex-skin-status"><i></i><span></span></div>
        <div class="codex-skin-quote"></div>
        <div class="codex-skin-particles"><i></i><i></i><i></i><i></i><i></i><i></i><i></i><i></i></div>
        <div class="codex-skin-orbit"></div>`;
      document.body.appendChild(chrome);
    }
    setText(chrome.querySelector(".codex-skin-brand b"), THEME.name || "Codex Skin Plugin");
    setText(chrome.querySelector(".codex-skin-brand small"), product === "work"
      ? "CHATGPT WORK · CODEX SKIN"
      : THEME.brandSubtitle || "CODEX SKIN PLUGIN");
    setText(chrome.querySelector(".codex-skin-status span"), product === "work"
      ? "WORK MODE ONLINE"
      : THEME.statusText || "CODEX SKIN ONLINE");
    setText(chrome.querySelector(".codex-skin-quote"), THEME.quote || "MAKE SOMETHING WONDERFUL");
    const shellBox = shellMain.getBoundingClientRect();
    setStyleProperty(chrome, "left", `${Math.round(shellBox.left)}px`);
    setStyleProperty(chrome, "top", `${Math.round(shellBox.top)}px`);
    setStyleProperty(chrome, "width", `${Math.round(shellBox.width)}px`);
    setStyleProperty(chrome, "height", `${Math.round(shellBox.height)}px`);
    toggleClass(chrome, "codex-skin-home-shell", Boolean(home));
    setAttribute(chrome, "data-codex-skin-shell", shell);
    setAttribute(chrome, "data-codex-skin-product", product);
    setAttribute(chrome, "data-codex-skin-surface", surface);
    toggleClass(chrome, "codex-skin-chat-active", Boolean(chatDialog));
  };

  const ensure = () => {
    if (window[DISABLED_KEY]) return;
    const root = document.documentElement;
    if (!root) return;

    // The injected style and chrome are themselves DOM mutations. Temporarily
    // pause observation so an ensure pass cannot schedule another ensure pass.
    observer?.disconnect();
    try {
      ensureTheme(root);
    } finally {
      if (!window[DISABLED_KEY] && observer && document.documentElement) {
        observer.observe(document.documentElement, OBSERVER_OPTIONS);
      }
    }
  };

  const cleanup = () => {
    window[DISABLED_KEY] = true;
    document.documentElement?.classList.remove("codex-skin-plugin");
    document.documentElement?.removeAttribute(SHELL_ATTR);
    document.documentElement?.removeAttribute(PRODUCT_ATTR);
    document.documentElement?.removeAttribute(SURFACE_ATTR);
    document.documentElement?.removeAttribute(DENSITY_ATTR);
    document.documentElement?.style.removeProperty("--codex-skin-art");
    for (const name of THEME_VARIABLES) document.documentElement?.style.removeProperty(name);
    document.querySelectorAll(".codex-skin-home").forEach((node) => node.classList.remove("codex-skin-home"));
    document.querySelectorAll(".codex-skin-home-shell, .codex-skin-chat-shell, .codex-skin-work-shell, .codex-skin-codex-shell")
      .forEach((node) => node.classList.remove(
        "codex-skin-home-shell", "codex-skin-chat-shell", "codex-skin-work-shell", "codex-skin-codex-shell",
      ));
    document.querySelectorAll(".codex-skin-work-home, .codex-skin-codex-home")
      .forEach((node) => node.classList.remove("codex-skin-work-home", "codex-skin-codex-home"));
    document.querySelectorAll(".codex-skin-chat-surface")
      .forEach((node) => node.classList.remove("codex-skin-chat-surface"));
    document.querySelectorAll(".codex-skin-mode-switch")
      .forEach((node) => node.classList.remove("codex-skin-mode-switch"));
    document.getElementById(STYLE_ID)?.remove();
    document.getElementById(CHROME_ID)?.remove();
    const state = window[STATE_KEY];
    state?.observer?.disconnect();
    if (state?.timer) clearInterval(state.timer);
    if (state?.scheduler?.timeout) clearTimeout(state.scheduler.timeout);
    if (state?.resizeHandler) window.removeEventListener("resize", state.resizeHandler);
    if (state?.mediaHandler && state?.mediaQuery) {
      try { state.mediaQuery.removeEventListener("change", state.mediaHandler); } catch {}
    }
    if (state?.artUrl) URL.revokeObjectURL(state.artUrl);
    delete window[STATE_KEY];
    return true;
  };

  const scheduler = { timeout: null };
  const scheduleEnsure = () => {
    if (scheduler.timeout) clearTimeout(scheduler.timeout);
    scheduler.timeout = setTimeout(() => {
      scheduler.timeout = null;
      ensure();
    }, 180);
  };
  const pluginOwnsMutationTarget = (target) => {
    const style = document.getElementById(STYLE_ID);
    const chrome = document.getElementById(CHROME_ID);
    return target === style || target === chrome || Boolean(chrome?.contains(target));
  };
  observer = new MutationObserver((records) => {
    if (records.some((record) => !pluginOwnsMutationTarget(record.target))) scheduleEnsure();
  });
  observer.observe(document.documentElement, OBSERVER_OPTIONS);
  const timer = setInterval(ensure, 4000);
  const resizeHandler = scheduleEnsure;
  window.addEventListener("resize", resizeHandler, { passive: true });

  let mediaQuery = null;
  let mediaHandler = null;
  try {
    mediaQuery = window.matchMedia("(prefers-color-scheme: dark)");
    mediaHandler = () => scheduleEnsure();
    mediaQuery.addEventListener("change", mediaHandler);
  } catch {}

  window[STATE_KEY] = {
    ensure,
    cleanup,
    observer,
    timer,
    scheduler,
    resizeHandler,
    mediaQuery,
    mediaHandler,
    artUrl,
    version: VERSION,
    themeId: THEME.id || "custom",
    detectShellMode,
    detectSurface,
    product: "unknown",
    surface: "unknown",
  };
  ensure();
  return {
    installed: true,
    version: VERSION,
    themeId: THEME.id || "custom",
    shell: detectShellMode(),
    product: window[STATE_KEY]?.product || "unknown",
    surface: window[STATE_KEY]?.surface || "unknown",
  };
})(__CODEX_SKIN_PLUGIN_CSS_JSON__, __CODEX_SKIN_PLUGIN_ART_JSON__, __CODEX_SKIN_PLUGIN_THEME_JSON__)
