#!/usr/bin/env node

import fs from "node:fs";
import path from "node:path";
import process from "node:process";

const [pluginArgument, marketplaceArgument] = process.argv.slice(2);
if (!pluginArgument || process.argv.length > 4) {
  console.error("Usage: node validate-plugin.mjs <plugin-root> [marketplace.json]");
  process.exit(2);
}

const errors = [];
const pluginRoot = path.resolve(pluginArgument);
const semver = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/u;
const pluginName = /^[a-z0-9]+(?:-[a-z0-9]+)*$/u;
const hexColor = /^#[0-9a-f]{6}$/iu;

function regularFile(file, label) {
  try {
    const status = fs.lstatSync(file);
    if (!status.isFile() || status.isSymbolicLink()) {
      errors.push(`${label} must be a regular non-symbolic-link file`);
      return false;
    }
    return true;
  } catch {
    errors.push(`${label} is missing`);
    return false;
  }
}

function jsonObject(file, label) {
  if (!regularFile(file, label)) return null;
  try {
    const value = JSON.parse(fs.readFileSync(file, "utf8"));
    if (!value || Array.isArray(value) || typeof value !== "object") throw new Error("not an object");
    return value;
  } catch {
    errors.push(`${label} must contain a valid JSON object`);
    return null;
  }
}

function nonEmpty(value, label) {
  if (typeof value !== "string" || !value.trim()) {
    errors.push(`${label} must be a non-empty string`);
    return false;
  }
  return true;
}

function noUnknown(value, allowed, label) {
  for (const key of Object.keys(value)) {
    if (!allowed.has(key)) errors.push(`${label}.${key} is not accepted`);
  }
}

function relativeContractPath(value, expected, label) {
  if (!nonEmpty(value, label)) return false;
  const normalized = value.replace(/\\/gu, "/").replace(/\/+$/u, "");
  if (path.posix.isAbsolute(normalized) || normalized.split("/").some((part) => part === "..")) {
    errors.push(`${label} must stay inside the plugin archive`);
    return false;
  }
  if (normalized !== expected) {
    errors.push(`${label} must resolve to ${expected}`);
    return false;
  }
  return true;
}

function parseSimpleYamlValue(raw) {
  const value = raw.trim();
  if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
    try {
      return value.startsWith('"') ? JSON.parse(value) : value.slice(1, -1).replace(/''/gu, "'");
    } catch {
      return null;
    }
  }
  return value;
}

function validateSkill(skillRoot) {
  const skillFile = path.join(skillRoot, "SKILL.md");
  if (!regularFile(skillFile, `skill ${path.basename(skillRoot)} SKILL.md`)) return;
  const text = fs.readFileSync(skillFile, "utf8");
  const match = text.match(/^---\n([\s\S]*?)\n---(?:\n|$)/u);
  if (!match) {
    errors.push(`skill ${path.basename(skillRoot)} must have closed YAML frontmatter`);
    return;
  }
  const frontmatter = new Map();
  for (const line of match[1].split("\n")) {
    if (!line.trim() || line.trimStart().startsWith("#")) continue;
    const field = line.match(/^([a-zA-Z0-9_-]+):\s*(.+)$/u);
    if (!field) {
      errors.push(`skill ${path.basename(skillRoot)} uses unsupported or malformed frontmatter`);
      continue;
    }
    frontmatter.set(field[1], parseSimpleYamlValue(field[2]));
  }
  nonEmpty(frontmatter.get("name"), `skill ${path.basename(skillRoot)} frontmatter.name`);
  nonEmpty(frontmatter.get("description"), `skill ${path.basename(skillRoot)} frontmatter.description`);
  if (text.includes("[TODO:")) errors.push(`skill ${path.basename(skillRoot)} contains a TODO placeholder`);

  const agentFile = path.join(skillRoot, "agents", "openai.yaml");
  if (!fs.existsSync(agentFile)) return;
  if (!regularFile(agentFile, `skill ${path.basename(skillRoot)} agents/openai.yaml`)) return;
  const agentText = fs.readFileSync(agentFile, "utf8");
  if (agentText.includes("[TODO:")) errors.push(`skill ${path.basename(skillRoot)} agent manifest contains a TODO placeholder`);
  if (!/^interface:\s*$/mu.test(agentText)) errors.push(`skill ${path.basename(skillRoot)} agent manifest must contain interface`);
  for (const field of ["display_name", "short_description"]) {
    const fieldMatch = agentText.match(new RegExp(`^\\s{2}${field}:\\s*(.+)$`, "mu"));
    if (!fieldMatch || !nonEmpty(parseSimpleYamlValue(fieldMatch[1]), `skill ${path.basename(skillRoot)} agent interface.${field}`)) continue;
  }
}

let rootStatus;
try {
  rootStatus = fs.lstatSync(pluginRoot);
} catch {
  errors.push("plugin root is missing");
}
if (rootStatus && (!rootStatus.isDirectory() || rootStatus.isSymbolicLink())) errors.push("plugin root must be a regular directory");

const manifest = jsonObject(path.join(pluginRoot, ".codex-plugin", "plugin.json"), ".codex-plugin/plugin.json");
if (manifest) {
  noUnknown(manifest, new Set([
    "id", "name", "version", "description", "skills", "apps", "mcpServers", "interface",
    "author", "homepage", "repository", "license", "keywords",
  ]), "plugin.json");
  if (nonEmpty(manifest.name, "plugin.json.name")) {
    if (!pluginName.test(manifest.name) || manifest.name.length > 64) errors.push("plugin.json.name must use <=64 lowercase hyphen-case characters");
    if (manifest.name !== path.basename(pluginRoot)) errors.push("plugin folder name must equal plugin.json.name");
  }
  if (!nonEmpty(manifest.version, "plugin.json.version") || !semver.test(manifest.version || "")) errors.push("plugin.json.version must be strict semver");
  nonEmpty(manifest.description, "plugin.json.description");
  if (JSON.stringify(manifest).includes("[TODO:")) errors.push("plugin.json contains a TODO placeholder");

  if (manifest.skills !== undefined) relativeContractPath(manifest.skills, "./skills", "plugin.json.skills");
  if (manifest.mcpServers !== undefined) relativeContractPath(manifest.mcpServers, "./.mcp.json", "plugin.json.mcpServers");

  if (!manifest.interface || Array.isArray(manifest.interface) || typeof manifest.interface !== "object") {
    errors.push("plugin.json.interface must be an object");
  } else {
    noUnknown(manifest.interface, new Set([
      "displayName", "shortDescription", "longDescription", "developerName", "category", "capabilities",
      "websiteURL", "privacyPolicyURL", "termsOfServiceURL", "brandColor", "composerIcon", "logo",
      "logoDark", "screenshots", "defaultPrompt", "default_prompt",
    ]), "plugin.json.interface");
    for (const field of ["displayName", "shortDescription", "longDescription", "developerName", "category"]) {
      nonEmpty(manifest.interface[field], `plugin.json.interface.${field}`);
    }
    if (!Array.isArray(manifest.interface.capabilities) || !manifest.interface.capabilities.every((item) => typeof item === "string" && item.trim())) {
      errors.push("plugin.json.interface.capabilities must be an array of non-empty strings");
    }
    const prompt = manifest.interface.defaultPrompt ?? manifest.interface.default_prompt;
    const promptValid = (typeof prompt === "string" && prompt.trim()) ||
      (Array.isArray(prompt) && prompt.length > 0 && prompt.every((item) => typeof item === "string" && item.trim()));
    if (!promptValid) errors.push("plugin.json.interface.defaultPrompt must be a non-empty string or string array");
    if (manifest.interface.brandColor !== undefined && !hexColor.test(manifest.interface.brandColor)) {
      errors.push("plugin.json.interface.brandColor must use #RRGGBB");
    }
  }
}

const mcp = jsonObject(path.join(pluginRoot, ".mcp.json"), ".mcp.json");
if (mcp) {
  noUnknown(mcp, new Set(["mcpServers"]), ".mcp.json");
  if (!mcp.mcpServers || Array.isArray(mcp.mcpServers) || typeof mcp.mcpServers !== "object") {
    errors.push(".mcp.json.mcpServers must be an object");
  } else {
    for (const [name, server] of Object.entries(mcp.mcpServers)) {
      nonEmpty(name, ".mcp.json server name");
      if (!server || Array.isArray(server) || typeof server !== "object") {
        errors.push(`.mcp.json server ${name} must be an object`);
        continue;
      }
      nonEmpty(server.command, `.mcp.json server ${name}.command`);
      if (server.args !== undefined && (!Array.isArray(server.args) || !server.args.every((item) => typeof item === "string"))) {
        errors.push(`.mcp.json server ${name}.args must be an array of strings`);
      }
      if (server.cwd !== undefined && (typeof server.cwd !== "string" || path.isAbsolute(server.cwd) || server.cwd.split(/[\\/]/u).includes(".."))) {
        errors.push(`.mcp.json server ${name}.cwd must stay inside the plugin`);
      }
    }
  }
}

const skillsRoot = path.join(pluginRoot, "skills");
if (fs.existsSync(skillsRoot)) {
  const status = fs.lstatSync(skillsRoot);
  if (!status.isDirectory() || status.isSymbolicLink()) errors.push("skills must be a regular directory");
  else {
    const skillDirectories = fs.readdirSync(skillsRoot, { withFileTypes: true }).filter((entry) => entry.isDirectory() && !entry.name.startsWith("."));
    if (skillDirectories.length < 1) errors.push("skills directory is empty");
    for (const entry of skillDirectories) validateSkill(path.join(skillsRoot, entry.name));
  }
}

if (marketplaceArgument) {
  const marketplacePath = path.resolve(marketplaceArgument);
  const marketplace = jsonObject(marketplacePath, "marketplace.json");
  if (marketplace) {
    nonEmpty(marketplace.name, "marketplace.name");
    if (!marketplace.interface || typeof marketplace.interface !== "object" || Array.isArray(marketplace.interface)) {
      errors.push("marketplace.interface must be an object");
    } else {
      nonEmpty(marketplace.interface.displayName, "marketplace.interface.displayName");
    }
    if (!Array.isArray(marketplace.plugins)) {
      errors.push("marketplace.plugins must be an array");
    } else if (manifest) {
      const entry = marketplace.plugins.find((item) => item?.name === manifest.name);
      if (!entry) errors.push(`marketplace.plugins is missing ${manifest.name}`);
      else {
        const expectedPath = `./plugins/${manifest.name}`;
        if (entry.source?.source !== "local" || entry.source?.path !== expectedPath) errors.push(`marketplace source must be local path ${expectedPath}`);
        if (!["NOT_AVAILABLE", "AVAILABLE", "INSTALLED_BY_DEFAULT"].includes(entry.policy?.installation)) errors.push("marketplace policy.installation is invalid");
        if (!["ON_INSTALL", "ON_USE"].includes(entry.policy?.authentication)) errors.push("marketplace policy.authentication is invalid");
        nonEmpty(entry.category, "marketplace plugin category");
      }
    }
  }
}

if (errors.length) {
  console.error("Plugin validation failed:");
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}

process.stdout.write(`Plugin validation passed: ${pluginRoot}\n`);
