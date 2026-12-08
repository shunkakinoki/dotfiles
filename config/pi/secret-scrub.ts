import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const SECRET_RULES: readonly { readonly id: string; readonly regex: RegExp }[] =
  [
    { id: "openrouter-key", regex: /\bsk-or-v1-[A-Za-z0-9]{16,}\b/gu },
    {
      id: "anthropic-key",
      regex: /\bsk-ant-(?:api|admin)[A-Za-z0-9_-]{20,}\b/gu,
    },
    {
      id: "openai-key",
      regex: /\bsk-(?:proj|svcacct|live)-[A-Za-z0-9_-]{20,}\b/gu,
    },
    {
      id: "doppler-token",
      regex: /\bdp\.(?:st|pt|sa|ct)\.[A-Za-z0-9._-]{20,}\b/gu,
    },
    {
      id: "github-pat",
      regex: /\b(?:ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})\b/gu,
    },
    { id: "google-api-key", regex: /\bAIzaSy[A-Za-z0-9_-]{30,}\b/gu },
    { id: "slack-token", regex: /\bxox[baprs]-[A-Za-z0-9-]{20,}\b/gu },
    { id: "aws-access-key", regex: /\bAKIA[0-9A-Z]{16}\b/gu },
  ];

export function scrubSecretText(text: string): {
  readonly text: string;
  readonly changed: boolean;
} {
  let scrubbed = text;
  let changed = false;
  for (const rule of SECRET_RULES) {
    const next = scrubbed.replace(rule.regex, `[REDACTED:${rule.id}]`);
    if (next !== scrubbed) {
      scrubbed = next;
      changed = true;
    }
  }
  return { text: scrubbed, changed };
}

type ToolResultContentItem = {
  readonly type?: string;
  readonly text?: string;
  readonly [key: string]: unknown;
};

type ToolResultEvent = {
  readonly content?: readonly ToolResultContentItem[];
};

export function scrubToolResultContent(
  content: readonly ToolResultContentItem[] | undefined,
): readonly ToolResultContentItem[] | undefined {
  if (!Array.isArray(content)) return undefined;
  let anyChanged = false;
  const next = content.map((item) => {
    if (item && typeof item.text === "string") {
      const result = scrubSecretText(item.text);
      if (result.changed) {
        anyChanged = true;
        return { ...item, text: result.text };
      }
    }
    return item;
  });
  return anyChanged ? next : undefined;
}

/**
 * Redacts raw provider and cloud credentials from tool outputs before Pi
 * persists them to ~/.pi/agent/sessions/*.jsonl or sends them back to the LLM.
 */
export default function secretScrubPiExtension(pi: ExtensionAPI): void {
  pi.on("tool_result", (event: ToolResultEvent) => {
    const scrubbed = scrubToolResultContent(event?.content);
    if (!scrubbed) return undefined;
    return { content: scrubbed };
  });
}
