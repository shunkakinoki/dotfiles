import { expect, test } from "bun:test";
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { spawnSync } from "node:child_process";
import {
  createFallbackPolicy,
  loadFallbackConfig,
} from "../config/pi/fallback.ts";

test("a Surplus coding model fails over to the next Surplus model before free without thrashing", () => {
  const config = loadFallbackConfig(resolve("config/pi/fallback.json"));
  expect(config.enabled).toBe(true);
  expect(config.retry_on_errors).toContain(524);
  expect(config.max_fallback_attempts).toBe(14);
  expect(config.fallback_models.slice(0, 9)).toEqual([
    "cliproxyapi/gemma-4-26b-a4b-it",
    "cliproxyapi/gemma-4-31b",
    "cliproxyapi/openai-gpt-oss-120b",
    "cliproxyapi/openai-gpt-oss-safeguard-20b",
    "cliproxyapi/openai-gpt-oss-20b",
    "cliproxyapi/qwen-3-8-27b",
    "cliproxyapi/glm-4.7-flash",
    "cliproxyapi/nvidia-nemotron-3-nano-30b-a3b",
    "cliproxyapi/free",
  ]);
  const freeIndex = config.fallback_models.indexOf("cliproxyapi/free");
  const coderNextIndex = config.fallback_models.indexOf(
    "cliproxyapi/qwen3-coder-next"
  );
  expect(freeIndex).toBeGreaterThan(0);
  expect(coderNextIndex).toBeGreaterThan(freeIndex);
  expect(config.fallback_models.length).toBeGreaterThan(1);

  const policy = createFallbackPolicy(config);
  const visited: string[] = [];
  let current = config.fallback_models[0]!;
  const start = 1_000_000;

  // Walk the entire chain on transient 524/503 blips: every Surplus model is
  // tried in order before cliproxyapi/free, and cooled-down models are never
  // revisited within the cooldown window.
  for (let i = 1; i < config.fallback_models.length; i += 1) {
    policy.recordStatus(i === 1 ? 524 : 503);
    const decision = policy.onError(current, "upstream error", start + i * 100);
    expect(decision.action).toBe("switch");
    if (decision.action !== "switch") break;
    expect(decision.from).toBe(current);
    expect(decision.to).toBe(config.fallback_models[i]);
    expect(visited).not.toContain(decision.to);
    policy.commit();
    visited.push(current);
    current = decision.to;
  }

  expect(current).toBe(config.fallback_models.at(-1));

  // Failing on the final free fallback exhausts the chain instead of thrashing
  // back to any cooled-down Surplus model.
  policy.recordStatus(429);
  const exhausted = policy.onError(
    current,
    "429 rate limited",
    start + config.fallback_models.length * 100
  );
  expect(exhausted).toEqual({
    action: "exhausted",
    reason: "no fallback model available",
  });
});

test("a 504 on free reports exhaustion through the event context", () => {
  const testHome = mkdtempSync(join(tmpdir(), "pi-fallback-"));
  try {
    const agentDir = join(testHome, ".pi", "agent");
    mkdirSync(agentDir, { recursive: true });
    writeFileSync(
      join(agentDir, "fallback.json"),
      JSON.stringify({
        enabled: true,
        fallback_models: ["cliproxyapi/free"],
      })
    );
    const result = spawnSync(
      process.execPath,
      [
        "-e",
        `
      import fallback from ${JSON.stringify(resolve("config/pi/fallback.ts"))};
      const handlers = new Map();
      const notices = [];
      fallback({
        on: (event, handler) => handlers.set(event, handler),
        setModel: () => { throw new Error("must stay on free"); },
        sendMessage: () => { throw new Error("must not retry indefinitely"); },
      });
      handlers.get("after_provider_response")({ status: 504 });
      await handlers.get("agent_end")({ messages: [{
        role: "assistant", stopReason: "error", errorMessage: "504 status code",
      }] }, {
        model: { provider: "cliproxyapi", id: "free" },
        ui: { notify: (message) => notices.push(message) },
        modelRegistry: { find: () => { throw new Error("no alternate model"); } },
      });
      if (notices.length !== 1 || !notices[0].includes("no fallback model available")) {
        throw new Error(JSON.stringify(notices));
      }
      notices.length = 0;
      handlers.get("before_provider_request")({});
      await handlers.get("agent_end")({ messages: [{
        role: "assistant", stopReason: "error", errorMessage: "400 invalid request",
      }] }, {
        model: { provider: "cliproxyapi", id: "free" },
        ui: { notify: (message) => notices.push(message) },
      });
      if (notices.length !== 0) throw new Error("stale status triggered fallback");
      console.log("exhaustion handled");
    `,
      ],
      { env: { ...process.env, HOME: testHome }, encoding: "utf8" }
    );
    expect(result.stderr).toBe("");
    expect(result.status).toBe(0);
    expect(result.stdout).toContain("exhaustion handled");
  } finally {
    rmSync(testHome, { recursive: true, force: true });
  }
});
