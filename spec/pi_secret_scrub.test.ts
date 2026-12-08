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
});
