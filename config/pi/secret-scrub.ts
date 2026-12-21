import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

type SecretRule = {
  readonly regex: RegExp;
  readonly replacement: string;
};

const SECRET_RULES: readonly SecretRule[] = [
  // PEM private keys (complete or truncated, multiline and JSON-escaped single-line)
  {
    regex:
      /-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----|$)/gu,
    replacement: "[REDACTED:pem-private-key]",
  },
  // Crypto seed phrases (12 or 24 lowercase words in mnemonic/seed-phrase context)
  {
    regex:
      /((?:mnemonic|seed[\s_-]?phrase|recovery[\s_-]?phrase|backup[\s_-]?phrase|wallet[\s_-]?seed)["']?\s*[:=]\s*["']?)([a-z]{3,8}(?:[ \t]+[a-z]{3,8}){11}(?:(?:[ \t]+[a-z]{3,8}){12})?)/giu,
    replacement: "$1[REDACTED:seed-phrase]",
  },
  // Solana 64-byte JSON integer array keypairs
  {
    regex:
      /\[(?:\s*(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\s*,){63}\s*(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\s*\]/gu,
    replacement: "[REDACTED:solana-keypair]",
  },
  // BIP-32 extended private keys (xprv/tprv/yprv/zprv)
  {
    regex: /\b(?:xprv|tprv|yprv|zprv)[1-9A-HJ-NP-Za-km-z]{100,112}\b/gu,
    replacement: "[REDACTED:bip32-xprv]",
  },
  // Context-keyed EVM/crypto hex private keys (64 hex chars, optional 0x)
  {
    regex:
      /((?:private[\s_-]?key|priv[\s_-]?key|wallet[\s_-]?key|signer[\s_-]?key|eth[\s_-]?key|evm[\s_-]?key|deployer[\s_-]?key|secret[\s_-]?key)["']?\s*[:=]\s*["']?)(?:0x)?[0-9a-fA-F]{64}\b/giu,
    replacement: "$1[REDACTED:hex-private-key]",
  },
  // Context-keyed base58 Solana/WIF private keys (51-88 base58 chars)
  {
    regex:
      /((?:solana[\s_-]?(?:private|secret)[\s_-]?key|private[\s_-]?key|secret[\s_-]?key|wif)["']?\s*[:=]\s*["']?)[1-9A-HJ-NP-Za-km-z]{51,88}\b/giu,
    replacement: "$1[REDACTED:private-key]",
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
  // Generic long sk- provider keys (e.g. OpenCode/Surplus/custom gateways)
  {
    regex: /\bsk-[A-Za-z0-9_-]{32,}\b/gu,
    replacement: "[REDACTED:api-key]",
  },
  // Cloud / infra / secrets / package registries
  {
    regex: /\bdp\.(?:st|pt|sa|ct|audit|scim|cli)\.[A-Za-z0-9._-]{20,}\b/gu,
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
    regex: /\b(?:ya29\.[A-Za-z0-9._-]{30,}|GOCSPX-[A-Za-z0-9_-]{20,})\b/gu,
    replacement: "[REDACTED:google-oauth-secret]",
  },
  {
    regex: /\btskey-(?:auth|api|client|oauth|ephemeral)-[A-Za-z0-9_-]{16,}\b/gu,
    replacement: "[REDACTED:tailscale-key]",
  },
  {
    regex: /\bpscale_(?:tkn|pw|oauth)_[A-Za-z0-9._-]{20,}\b/gu,
    replacement: "[REDACTED:planetscale-token]",
  },
  {
    regex: /\b(?:vcp|vck|vercel)_[A-Za-z0-9_-]{20,}\b/gu,
    replacement: "[REDACTED:vercel-token]",
  },
  {
    regex: /\b(?:sbp_[A-Fa-f0-9]{30,}|sb_secret_[A-Za-z0-9_-]{20,})\b/gu,
    replacement: "[REDACTED:supabase-token]",
  },
  {
    regex: /\bsntry[su]_[A-Za-z0-9_-]{20,}\b/gu,
    replacement: "[REDACTED:sentry-token]",
  },
  {
    regex:
      /\bhttps:\/\/(?:hooks\.slack\.com\/services\/T[A-Za-z0-9]+\/B[A-Za-z0-9]+\/[A-Za-z0-9]+|discord(?:app)?\.com\/api\/webhooks\/\d+\/[A-Za-z0-9_-]{30,})\b/gu,
    replacement: "[REDACTED:webhook-url]",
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
    regex: /\b(?:gh[pousrh]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b/gu,
    replacement: "[REDACTED:github-pat]",
  },
  {
    regex: /\bcf(?:ut|at)_[A-Za-z0-9_-]{20,}\b/gu,
    replacement: "[REDACTED:cloudflare-token]",
  },
  {
    regex: /\b\d{8,10}:AA[A-Za-z0-9_-]{33}\b/gu,
    replacement: "[REDACTED:telegram-bot-token]",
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
  // Bare JWTs, auth headers, git/npmrc/curl/query/cookie/DB credentials
  {
    regex:
      /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/gu,
    replacement: "[REDACTED:jwt]",
  },
  {
    regex:
      /\b((?:Bearer|Basic)[ \t]+)(?!\[REDACTED:)[A-Za-z0-9._~+/-]{16,}=*/giu,
    replacement: "$1[REDACTED:auth-token]",
  },
  {
    regex: /\bx-access-token:[^/\s@"'`\\]{10,}(@)/gu,
    replacement: "x-access-token:[REDACTED:git-token]$1",
  },
  {
    regex: /(\/\/[^\s]+\/:_authToken=|:_auth=)[^\s'"\\]{12,}/gu,
    replacement: "$1[REDACTED:npmrc-token]",
  },
  {
    regex:
      /(\bcurl\b[^\n]{0,200}(?:-u|--user)[ \t]+['"]?[^:\s'"]+:)(?!\[REDACTED:)[^\s'"]{8,}/gu,
    replacement: "$1[REDACTED:basic-auth]",
  },
  {
    regex:
      /([?&](?:key|token|api_key|apikey|access_token|refresh_token|sig|signature|secret|client_secret|auth|password|x-amz-signature|x-amz-security-token|x-goog-signature)=)[^&\s"'`<>\\]{16,}/giu,
    replacement: "$1[REDACTED:query-secret]",
  },
  {
    regex:
      /(\b(?:set-cookie|cookie)\\?"?[ \t]*:[ \t]*\\?"?)[^\r\n"'`\\]{12,}/giu,
    replacement: "$1[REDACTED:cookie]",
  },
  {
    regex:
      /(\b(?:x-api-key|x-auth-token|x-goog-api-key|x-cf-token|x-access-token|x-secret-key|x-webhook-secret)[ \t]*:[ \t]*)[A-Za-z0-9._~+/=-]{16,}/giu,
    replacement: "$1[REDACTED:header-secret]",
  },
  {
    regex:
      /((?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|rediss|amqps?|clickhouse|nats|libsql):\/\/[^/\s:@"'`]+:)[^/\s@"'`\\]{8,}(@)/gu,
    replacement: "$1[REDACTED:db-password]$2",
  },
  // Lowercase / quoted / JSON-escaped secret fields
  {
    regex:
      /(\\?"(?:[A-Za-z0-9_.-]*(?:api[_-]?key|apikey|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|service[_-]?token|client[_-]?secret|webhook[_-]?secret|signing[_-]?secret|session[_-]?secret|private[_-]?key|secret[_-]?key|encryption[_-]?key|master[_-]?key|password|passwd|x-api-key|x-auth-token|x-goog-api-key|authorization))\\?"\s*:\s*\\?")(?!\[REDACTED:|<|\$\{?|\{env:|DUMMY|EXAMPLE|PLACEHOLDER)(?:(?:Bearer|Basic|Token|ApiKey|Bot)\s+)?[A-Za-z0-9._~+/=-]{16,}/giu,
    replacement: "$1[REDACTED:json-secret]",
  },
  // Generic high-sensitivity env/JSON secret assignments
  {
    regex:
      /(\b[A-Z0-9_]*(?:PRIVATE_KEY|SECRET_ACCESS_KEY|SECRET_KEY|API_KEY|API_SECRET|ACCESS_KEY|CLIENT_SECRET|ACCESS_TOKEN|AUTH_TOKEN|BEARER_TOKEN|BOT_TOKEN|TELEGRAM_TOKEN|SIGNING_KEY|ENCRYPTION_KEY|USER_KEY|MASTER_KEY|WALLET_SECRET|WEBHOOK_SECRET|SESSION_SECRET|TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|PAT)\b["']?\s*[:=]\s*\\?["']?)(?!\[REDACTED:|<|\$\{?|\{env:|process\.env|DUMMY|EXAMPLE|PLACEHOLDER|your_|(?:true|false|null|undefined|none)(?:$|[\s,"'}]))[A-Za-z0-9_/+.-]{16,}/gu,
    replacement: "$1[REDACTED:generic-secret]",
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
  content: readonly ToolResultContentItem[] | undefined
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
