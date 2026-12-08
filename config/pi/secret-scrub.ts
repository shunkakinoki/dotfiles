import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

type SecretRule = {
  readonly regex: RegExp;
  readonly replacement: string;
};

const SECRET_RULES: readonly SecretRule[] = [
  // PEM private keys (multiline and JSON-escaped single-line)
  {
    regex:
      /-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----[\s\S]*?-----END (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----/gu,
    replacement: "[REDACTED:pem-private-key]",
  },
  // AI / LLM providers
  {
    regex: /\bsk-or-v1-[A-Za-z0-9]{16,}\b/gu,
    replacement: "[REDACTED:openrouter-key]",
  },
  {
    regex: /\bsk-ant-(?:api|admin)[A-Za-z0-9_-]{20,}\b/gu,
    replacement: "[REDACTED:anthropic-key]",
  },
  {
    regex: /\bsk-(?:proj|svcacct|live|test)-[A-Za-z0-9_-]{20,}\b/gu,
    replacement: "[REDACTED:openai-key]",
  },
  {
    regex: /\bgsk_[A-Za-z0-9]{20,}\b/gu,
    replacement: "[REDACTED:groq-key]",
  },
  {
    regex: /\bhf_[A-Za-z0-9]{20,}\b/gu,
    replacement: "[REDACTED:huggingface-token]",
  },
  {
    regex: /\br8_[A-Za-z0-9]{20,}\b/gu,
    replacement: "[REDACTED:replicate-token]",
  },
  {
    regex: /\bpplx-[A-Za-z0-9]{20,}\b/gu,
    replacement: "[REDACTED:perplexity-key]",
  },
  {
    regex: /\bxai-[A-Za-z0-9]{20,}\b/gu,
    replacement: "[REDACTED:xai-key]",
  },
  // Cloud / infra / secrets / package registries
  {
    regex: /\bdp\.(?:st|pt|sa|ct|audit)\.[A-Za-z0-9._-]{20,}\b/gu,
    replacement: "[REDACTED:doppler-token]",
  },
  {
    regex: /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/gu,
    replacement: "[REDACTED:aws-access-key]",
  },
  {
    regex: /\bAIzaSy[A-Za-z0-9_-]{30,}\b/gu,
    replacement: "[REDACTED:google-api-key]",
  },
  {
    regex: /\btskey-(?:auth|api|client|oauth)-[A-Za-z0-9_-]{16,}\b/gu,
    replacement: "[REDACTED:tailscale-key]",
  },
  {
    regex: /\bpscale_(?:tkn|pw|oauth)_[A-Za-z0-9._-]{20,}\b/gu,
    replacement: "[REDACTED:planetscale-token]",
  },
  {
    regex: /\bvcp_[A-Za-z0-9]{20,}\b/gu,
    replacement: "[REDACTED:vercel-token]",
  },
  {
    regex: /\bsbp_[A-Fa-f0-9]{30,}\b/gu,
    replacement: "[REDACTED:supabase-token]",
  },
  {
    regex: /\bnpm_[A-Za-z0-9]{30,}\b/gu,
    replacement: "[REDACTED:npm-token]",
  },
  {
    regex: /\bpypi-[A-Za-z0-9_-]{30,}\b/gu,
    replacement: "[REDACTED:pypi-token]",
  },
  {
    regex: /\bAGE-SECRET-KEY-1[QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L]{58}\b/gu,
    replacement: "[REDACTED:age-secret-key]",
  },
  // VCS / messaging / payments / analytics / email
  {
    regex:
      /\b(?:(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})\b/gu,
    replacement: "[REDACTED:github-pat]",
  },
  {
    regex: /\bglpat-[A-Za-z0-9_-]{20,}\b/gu,
    replacement: "[REDACTED:gitlab-token]",
  },
  {
    regex: /\bxox[baprs]-[A-Za-z0-9-]{20,}\b/gu,
    replacement: "[REDACTED:slack-token]",
  },
  {
    regex:
      /\b(?:(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{20,}|whsec_[A-Za-z0-9]{20,})\b/gu,
    replacement: "[REDACTED:stripe-key]",
  },
  {
    regex: /\blin_api_[A-Za-z0-9]{20,}\b/gu,
    replacement: "[REDACTED:linear-key]",
  },
  {
    regex: /\bph[cx]_[A-Za-z0-9]{20,}\b/gu,
    replacement: "[REDACTED:posthog-key]",
  },
  {
    regex: /\bre_[A-Za-z0-9]{20,}\b/gu,
    replacement: "[REDACTED:resend-key]",
  },
  {
    regex: /\bSG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b/gu,
    replacement: "[REDACTED:sendgrid-key]",
  },
  // Bearer JWTs and DB connection URL passwords
  {
    regex:
      /\bBearer([ \t]+)eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/gu,
    replacement: "Bearer$1[REDACTED:jwt]",
  },
  {
    regex:
      /((?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|rediss):\/\/[^/\s:@"'`]+:)[^/\s@"'`]{8,}(@)/gu,
    replacement: "$1[REDACTED:db-password]$2",
  },
];

export function scrubSecretText(text: string): {
  readonly text: string;
  readonly changed: boolean;
} {
  let scrubbed = text;
  let changed = false;
  for (const rule of SECRET_RULES) {
    const next = scrubbed.replace(rule.regex, rule.replacement);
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
