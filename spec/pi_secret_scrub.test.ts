import { describe, expect, test } from "bun:test";
import secretScrubPiExtension, {
  scrubSecretText,
  scrubToolResultContent,
} from "../config/pi/secret-scrub";

describe("pi secret-scrub extension", () => {
  const fakeOpenRouter = "sk-or-v1-1234567890abcdef1234567890abcdef";
  const fakeDoppler = "dp.st.prd.1234567890abcdefghijklmnop";

  test("scrubSecretText redacts raw provider keys and leaves clean text untouched", () => {
    const dirty = `OPENROUTER_API_KEY=${fakeOpenRouter} DOPPLER_TOKEN=${fakeDoppler}`;
    const res = scrubSecretText(dirty);
    expect(res.changed).toBe(true);
    expect(res.text).toBe(
      "OPENROUTER_API_KEY=[REDACTED:openrouter-key] DOPPLER_TOKEN=[REDACTED:doppler-token]",
    );
    expect(res.text).not.toContain(fakeOpenRouter);
    expect(res.text).not.toContain(fakeDoppler);

    expect(scrubSecretText("export NODE_ENV=production")).toEqual({
      text: "export NODE_ENV=production",
      changed: false,
    });
  });

  test("scrubToolResultContent returns undefined when clean and redacts text items when dirty", () => {
    expect(
      scrubToolResultContent([{ type: "text", text: "all clean" }]),
    ).toBeUndefined();

    const scrubbed = scrubToolResultContent([
      { type: "text", text: `key=${fakeOpenRouter}` },
      { type: "image", data: "abc" },
    ]);
    expect(scrubbed).toEqual([
      { type: "text", text: "key=[REDACTED:openrouter-key]" },
      { type: "image", data: "abc" },
    ]);
  });

  test("registers a tool_result handler on Pi ExtensionAPI", () => {
    const handlers = new Map<string, (event: unknown) => unknown>();
    const fakePi = {
      on: (event: string, handler: (event: unknown) => unknown) => {
        handlers.set(event, handler);
      },
    };
    secretScrubPiExtension(fakePi as never);
    const handler = handlers.get("tool_result");
    expect(handler).toBeDefined();
    expect(
      handler?.({ content: [{ type: "text", text: fakeOpenRouter }] }),
    ).toEqual({
      content: [{ type: "text", text: "[REDACTED:openrouter-key]" }],
    });
    expect(
      handler?.({ content: [{ type: "text", text: "clean output" }] }),
    ).toBeUndefined();
  });

  test("redacts PEM private keys, DB URL passwords, Bearer JWTs, and infra tokens", () => {
    const sample = [
      "-----BEGIN RSA PRIVATE KEY-----\nMIIEpAIBAAKCAQEA...\n-----END RSA PRIVATE KEY-----",
      "postgres://user:mysecretpassword@db.internal:5432/app",
      "Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.sig1234567890",
      "tskey-auth-k1234567890abcdef1234",
      "pscale_tkn_1234567890abcdefghijklmnop",
      ["sk", "live", "1234567890abcdefghijklmnop"].join("_"),
    ].join("\n");
    const res = scrubSecretText(sample);
    expect(res.changed).toBe(true);
    expect(res.text).toContain("[REDACTED:pem-private-key]");
    expect(res.text).toContain(
      "postgres://user:[REDACTED:db-password]@db.internal:5432/app",
    );
    expect(res.text).toContain("Authorization: Bearer [REDACTED:jwt]");
    expect(res.text).toContain("[REDACTED:tailscale-key]");
    expect(res.text).toContain("[REDACTED:planetscale-token]");
    expect(res.text).toContain("[REDACTED:stripe-key]");
    expect(res.text).not.toContain("mysecretpassword");
  });

  test("redacts seed phrases, Solana keypairs, EVM hex private keys, and generic secrets without touching sha256 digests", () => {
    const solanaKeypair = `[${Array.from({ length: 64 }, (_, i) => i + 1).join(",")}]`;
    const fakeMaster = ["superSecret", "MasterValue", "123456"].join("");
    const sample = [
      'seed_phrase: "abandon ability able about above absent absorb abstract absurd abuse access accident"',
      ["ETH_PRIVATE_KEY", "0x0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"].join("="),
      ["CUSTOM_MASTER_KEY", fakeMaster].join("="),
      `keypair=${solanaKeypair}`,
      "digest=sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    ].join("\n");
    const res = scrubSecretText(sample);
    expect(res.changed).toBe(true);
    expect(res.text).toContain('seed_phrase: "[REDACTED:seed-phrase]"');
    expect(res.text).toContain("ETH_PRIVATE_KEY=[REDACTED:hex-private-key]");
    expect(res.text).toContain("CUSTOM_MASTER_KEY=[REDACTED:generic-secret]");
    expect(res.text).toContain("keypair=[REDACTED:solana-keypair]");
    expect(res.text).toContain(
      "digest=sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    );
    expect(res.text).not.toContain("abandon ability able");
    expect(res.text).not.toContain(fakeMaster);
  });
});
