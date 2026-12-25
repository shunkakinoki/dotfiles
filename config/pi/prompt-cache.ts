// Deterministic prompt-prefix and request-header normalization for Pi.
//
// Keeps static system-prompt sections ahead of dynamic per-worktree state,
// sorts skills and tool declarations by ASCII codepoint order, strips
// ephemeral worktree prefixes from <project_instructions path="...">,
// ensures session-affinity headers reach CLIProxyAPI even on APIs where
// pi-ai does not emit x-session-affinity by default, and passes the
// launcher's request priority on to the Boundless gate.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { homedir } from "node:os";

const STATIC_SECTION_ORDER = [
  "tools",
  "rules",
  "docs",
  "addendum",
  "skills",
  "project_context",
] as const;

const DYNAMIC_TAIL_SECTIONS = new Set(["cwd"]);

function compareAscii(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0;
}

function normalizeInstructionPath(
  filePath: string,
  cwd: string,
  home: string
): string {
  const normalizedPath = filePath.replaceAll("\\", "/");
  const normalizedCwd = cwd.replaceAll("\\", "/").replace(/\/+$/, "");
  const normalizedHome = home.replaceAll("\\", "/").replace(/\/+$/, "");

  if (normalizedCwd && normalizedPath.startsWith(`${normalizedCwd}/`)) {
    return normalizedPath.slice(normalizedCwd.length + 1);
  }
  if (normalizedHome && normalizedPath.startsWith(`${normalizedHome}/`)) {
    return `~/${normalizedPath.slice(normalizedHome.length + 1)}`;
  }
  return normalizedPath;
}

export function sortSkillBlocks(
  skillsXml: string,
  cwd = "",
  home = homedir()
): string {
  const normalizedXml = skillsXml
    .replace(
      /<location>([\s\S]*?)<\/location>/g,
      (_match, rawPath: string) =>
        `<location>${normalizeInstructionPath(rawPath, cwd, home)}</location>`
    )
    .replace(
      "Use absolute paths in tool calls.",
      "Resolve paths relative to the cwd section (or ~) when not absolute."
    );
  const listMatch = normalizedXml.match(
    /(<available_skills>\n)([\s\S]*?)(\n<\/available_skills>)/
  );
  if (!listMatch) return normalizedXml;

  const [, open, body, close] = listMatch;
  const blocks = body.match(/  <skill>[\s\S]*?<\/skill>/g);
  if (!blocks || blocks.length <= 1) return normalizedXml;

  const keyed = blocks.map((block) => {
    const name = block.match(/<name>([\s\S]*?)<\/name>/)?.[1] ?? "";
    const location = block.match(/<location>([\s\S]*?)<\/location>/)?.[1] ?? "";
    return { block, name, location };
  });

  keyed.sort(
    (a, b) =>
      compareAscii(a.name, b.name) || compareAscii(a.location, b.location)
  );
  const sortedBody = keyed.map((entry) => entry.block).join("\n");
  return normalizedXml.replace(
    `${open}${body}${close}`,
    `${open}${sortedBody}${close}`
  );
}

export function normalizeProjectContextPaths(
  projectContext: string,
  cwd: string,
  home = homedir()
): string {
  return projectContext.replace(
    /<project_instructions path="([^"]+)">/g,
    (_match, rawPath: string) =>
      `<project_instructions path="${normalizeInstructionPath(rawPath, cwd, home)}">`
  );
}

/**
 * Splits Pi's rendered XML-sectioned system prompt into preamble + named
 * sections, normalizes ordering and paths, and keeps dynamic <cwd> last.
 */
export function canonicalizeSystemPrompt(
  prompt: string,
  cwd: string,
  home = homedir()
): string {
  if (!prompt) return prompt;

  const sectionPattern =
    /(?:^|\n\n)<([a-z][a-z0-9_-]*)>\n([\s\S]*?)\n<\/\1>(?=\n\n|$)/g;
  const sections = new Map<string, string>();
  let preambleEnd = prompt.length;
  let match: RegExpExecArray | null;

  while ((match = sectionPattern.exec(prompt)) !== null) {
    if (sections.size === 0) {
      preambleEnd = match.index;
    }
    const name = match[1];
    let body = match[2];
    if (name === "skills") {
      body = sortSkillBlocks(body, cwd, home);
    } else if (name === "project_context") {
      body = normalizeProjectContextPaths(body, cwd, home);
    }
    sections.set(name, `<${name}>\n${body}\n</${name}>`);
  }

  if (sections.size === 0) return prompt;

  const preamble = prompt.slice(0, preambleEnd).trimEnd();
  const ordered: string[] = [];
  if (preamble) ordered.push(preamble);

  for (const name of STATIC_SECTION_ORDER) {
    const section = sections.get(name);
    if (section !== undefined) ordered.push(section);
  }

  const staticSet = new Set<string>(STATIC_SECTION_ORDER);
  const customNames = [...sections.keys()]
    .filter((name) => !staticSet.has(name) && !DYNAMIC_TAIL_SECTIONS.has(name))
    .sort(compareAscii);
  for (const name of customNames) {
    ordered.push(sections.get(name)!);
  }

  for (const name of [...DYNAMIC_TAIL_SECTIONS].sort(compareAscii)) {
    const section = sections.get(name);
    if (section !== undefined) ordered.push(section);
  }

  return ordered.join("\n\n");
}

function getToolName(tool: unknown): string {
  if (!tool || typeof tool !== "object") return "";
  const record = tool as {
    name?: unknown;
    function?: { name?: unknown };
    custom?: { name?: unknown };
  };
  if (typeof record.function?.name === "string") return record.function.name;
  if (typeof record.custom?.name === "string") return record.custom.name;
  if (typeof record.name === "string") return record.name;
  return "";
}

/**
 * Returns a new request payload with tools sorted deterministically by name,
 * relocating any Anthropic-style cache_control marker onto the final tool.
 * Returns undefined when the payload already satisfies the invariant.
 */
export function sortPayloadTools(payload: unknown): unknown | undefined {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    return undefined;
  }
  const record = payload as Record<string, unknown>;
  if (!Array.isArray(record.tools) || record.tools.length <= 1) {
    return undefined;
  }

  const tools = record.tools as unknown[];
  const names = tools.map(getToolName);
  let alreadySorted = true;
  for (let i = 1; i < names.length; i += 1) {
    if (compareAscii(names[i - 1], names[i]) > 0) {
      alreadySorted = false;
      break;
    }
  }
  if (alreadySorted) return undefined;

  let carriedCacheControl: unknown;
  const cleaned = tools.map((tool) => {
    if (
      tool &&
      typeof tool === "object" &&
      !Array.isArray(tool) &&
      "cache_control" in tool
    ) {
      const copy = { ...(tool as Record<string, unknown>) };
      if (copy.cache_control !== undefined) {
        carriedCacheControl = copy.cache_control;
      }
      delete copy.cache_control;
      return { tool: copy, name: getToolName(copy) };
    }
    return { tool, name: getToolName(tool) };
  });

  cleaned.sort((a, b) => compareAscii(a.name, b.name));
  const sortedTools = cleaned.map((entry) => entry.tool);

  if (carriedCacheControl !== undefined) {
    const lastIndex = sortedTools.length - 1;
    const last = sortedTools[lastIndex];
    if (last && typeof last === "object" && !Array.isArray(last)) {
      sortedTools[lastIndex] = {
        ...(last as Record<string, unknown>),
        cache_control: carriedCacheControl,
      };
    }
  }

  return { ...record, tools: sortedTools };
}

function getHeaderValue(
  headers: Record<string, string | null | undefined>,
  targetName: string
): string | undefined {
  const target = targetName.toLowerCase();
  for (const [key, value] of Object.entries(headers)) {
    if (key.toLowerCase() === target && typeof value === "string" && value) {
      return value;
    }
  }
  return undefined;
}

export function ensureSessionAffinityHeader(
  headers: Record<string, string | null | undefined>,
  fallbackSessionId?: string
): void {
  if (getHeaderValue(headers, "x-session-affinity")) return;
  const sessionId =
    getHeaderValue(headers, "session-id") ??
    getHeaderValue(headers, "session_id") ??
    (fallbackSessionId && fallbackSessionId.length > 0
      ? fallbackSessionId
      : undefined);
  if (sessionId) {
    headers["x-session-affinity"] = sessionId;
  }
}

export function setRequestPriorityHeader(
  headers: Record<string, string | null | undefined>,
  priority = process.env.LLM_REQUEST_PRIORITY
): void {
  if (priority === "executor") {
    headers["x-request-priority"] = priority;
  }
}

export default function piPromptCache(pi: ExtensionAPI): void {
  const home = homedir();

  pi.on("before_agent_start", (event, ctx) => {
    const options = event.systemPromptOptions;
    if (options.forceSystemPrompt !== undefined) return undefined;

    options.skills.sort(
      (a, b) =>
        compareAscii(a.name, b.name) || compareAscii(a.filePath, b.filePath)
    );
    options.selectedTools.sort(compareAscii);
    for (const file of options.contextFiles) {
      file.path = normalizeInstructionPath(file.path, ctx.cwd, home);
    }

    const rendered = event.systemPrompt;
    const canonical = canonicalizeSystemPrompt(rendered, ctx.cwd, home);
    if (canonical === rendered) return undefined;
    return { systemPrompt: canonical };
  });

  pi.on("before_provider_request", (event) => {
    return sortPayloadTools(event.payload);
  });

  pi.on("before_provider_headers", (event, ctx) => {
    const sid = ctx.sessionManager?.getSessionId?.();
    ensureSessionAffinityHeader(
      event.headers,
      typeof sid === "string" ? sid : undefined
    );
    setRequestPriorityHeader(event.headers);
  });
}
