import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Must exceed DCG hook_timeout_ms (10000) so DCG's own budget fires first.
const HOOK_TIMEOUT_MS = 15000;

const SHELL_TOOLS = new Set([
  "bash",
  "sh",
  "shell",
  "exec",
  "execute",
  "run_shell_command",
  "bash_command",
]);

const FILE_READ_TOOLS = new Set(["read", "read_file", "view", "cat"]);
const FILE_WRITE_TOOLS = new Set([
  "write",
  "write_file",
  "edit",
  "edit_file",
  "multiedit",
  "apply_patch",
  "str_replace_editor",
]);

const PROTECTED_PATH_PATTERNS: readonly RegExp[] = [
  /(?:^|[/~])\.env(?:\.(?!(?:example|sample|template)$)[^/]+)?$/i,
  /(?:^|\/)\.(?:ssh|aws|cli-proxy-api|doppler|codex-t3)(?:\/|$)/,
  /(?:^|\/)\.config\/agenix(?:\/|$)/,
  /(?:^|\/)\.config\/gh(?:\/|$)/,
  /(?:^|\/)\.config\/opencode\/(?:service\.json|hooks\.json|plugins(?:\/|$))/,
  /(?:^|\/)\.pi\/agent\/extensions(?:\/|$)/,
  /(?:^|\/)\.t3\/userdata\/secrets(?:\/|$)/,
  /(?:^|\/)\.gnupg\/private-keys/,
  /(?:^|\/)\.hermes\/(?:\.env|config\.yaml)$/,
  /(?:^|\/)\.openclaw\/openclaw\.json$/,
  /(?:^|\/)\.roborev\/config\.toml$/,
  /(?:^|\/)\.codex\/auth\.json$/,
  /(?:^|\/)\.factory\/settings\.json$/,
  /(?:^|\/)\.paperclip\/generated\.env$/,
  /(?:^|\/)\.local\/state\/docker-postgres\/password$/,
  /(?:^|\/)\.docker\/config\.json$/,
  /(?:^|\/)\.kube\/config$/,
  /(?:^|\/)\.netrc$/,
  /(?:^|\/)\.git-credentials$/,
  /(?:^|\/)hm-dotenv\.cache$/,
  /^\/proc\/[^/]+\/environ$/,
  /^\/etc\/rancher\/k3s\/k3s\.yaml$/,
  /^\/var\/lib\/rancher\/k3s\/server\//,
];

const SHELL_HOOKS = [
  "security.sh",
  "dcg-guard.sh",
  "block-git-push.sh",
  "block-git-identity.sh",
  "block-gh-settings.sh",
] as const;

export function isProtectedSecretPath(filePath: string): boolean {
  const normalized = filePath.trim().replaceAll("\\", "/");
  if (!normalized) return false;
  return PROTECTED_PATH_PATTERNS.some((pattern) => pattern.test(normalized));
}

function hooksDir(): string {
  return join(homedir(), "dotfiles", "config", "shared", "hooks");
}

function runCommandHook(
  hookPath: string,
  payload: string,
  cwd: string
): string | undefined {
  if (!existsSync(hookPath)) return undefined;
  const result = spawnSync(hookPath, [], {
    cwd,
    input: payload,
    encoding: "utf8",
    timeout: HOOK_TIMEOUT_MS,
  });
  if (result.error) {
    const code = (result.error as NodeJS.ErrnoException).code;
    if (code === "ETIMEDOUT") {
      return `BLOCKED: security hook timed out after ${HOOK_TIMEOUT_MS}ms (${hookPath})`;
    }
    return `BLOCKED: security hook failed to execute (${hookPath}): ${result.error.message}`;
  }
  if (result.status !== 0) {
    return (
      (result.stderr || "").trim() ||
      `BLOCKED by ${hookPath} (exit ${String(result.status ?? "signal")})`
    );
  }
  return undefined;
}

type ToolCallEvent = {
  readonly toolName?: unknown;
  readonly input?: unknown;
};

function normalizeSecretGuardInput(
  input: Record<string, unknown>
): Record<string, unknown> {
  const normalized: Record<string, unknown> = { ...input };
  if (Array.isArray(input.edits)) {
    normalized.edits = input.edits.map((entry) => {
      if (!entry || typeof entry !== "object") return entry;
      const obj = entry as Record<string, unknown>;
      if (
        typeof obj.newText === "string" &&
        typeof obj.new_string !== "string"
      ) {
        return { ...obj, new_string: obj.newText };
      }
      return obj;
    });
  }
  if (
    typeof input.newText === "string" &&
    typeof input.new_string !== "string"
  ) {
    normalized.new_string = input.newText;
  }
  return normalized;
}

export function evaluatePiToolCall(
  event: ToolCallEvent,
  cwd: string = process.cwd(),
  customHooksDir?: string
): { readonly block: true; readonly reason: string } | undefined {
  const rawName = typeof event?.toolName === "string" ? event.toolName : "";
  const toolName = rawName.toLowerCase();
  const input =
    event?.input && typeof event.input === "object"
      ? (event.input as Record<string, unknown>)
      : {};

  if (FILE_READ_TOOLS.has(toolName) || FILE_WRITE_TOOLS.has(toolName)) {
    const filePath =
      typeof input.path === "string"
        ? input.path
        : typeof input.file_path === "string"
          ? input.file_path
          : typeof input.filePath === "string"
            ? input.filePath
            : "";
    const resolvedPath = filePath
      ? filePath.startsWith("~/")
        ? filePath
        : resolve(cwd, filePath)
      : "";
    if (
      (filePath && isProtectedSecretPath(filePath)) ||
      (resolvedPath && isProtectedSecretPath(resolvedPath))
    ) {
      return {
        block: true,
        reason: `BLOCKED by pi security-guard: ${rawName} on protected secret path '${filePath}'`,
      };
    }
    if (FILE_WRITE_TOOLS.has(toolName)) {
      const dir = customHooksDir ?? hooksDir();
      const payload = JSON.stringify({
        tool_name: rawName,
        tool_input: normalizeSecretGuardInput(input),
      });
      const reason = runCommandHook(join(dir, "secret-guard.sh"), payload, cwd);
      if (reason) return { block: true, reason };
    }
    return undefined;
  }

  if (SHELL_TOOLS.has(toolName)) {
    const command =
      typeof input.command === "string"
        ? input.command
        : typeof input.cmd === "string"
          ? input.cmd
          : "";
    if (!command) return undefined;
    const dir = customHooksDir ?? hooksDir();
    const payload = JSON.stringify({
      tool_name: "Bash",
      tool_input: { command },
    });
    for (const hook of SHELL_HOOKS) {
      const reason = runCommandHook(join(dir, hook), payload, cwd);
      if (reason) return { block: true, reason };
    }
  }

  return undefined;
}

/**
 * Enforces shared PreToolUse security guardrails (security.sh, dcg-guard.sh,
 * block-git-push.sh, block-git-identity.sh, block-gh-settings.sh, secret-guard.sh,
 * and protected secret-path file denials) on every Pi tool call.
 */
export default function securityGuardPiExtension(pi: ExtensionAPI): void {
  pi.on("tool_call", (event: ToolCallEvent) => evaluatePiToolCall(event));
}
