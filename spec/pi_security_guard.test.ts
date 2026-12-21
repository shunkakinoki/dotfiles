import { describe, expect, test } from "bun:test";
import { join } from "node:path";
import securityGuardPiExtension, {
  evaluatePiToolCall,
  isProtectedSecretPath,
} from "../config/pi/security-guard";

const HOOKS_DIR = join(import.meta.dir, "..", "config", "shared", "hooks");

describe("pi security-guard extension", () => {
  test("isProtectedSecretPath blocks secret files and allows .env.example", () => {
    expect(isProtectedSecretPath(".env")).toBe(true);
    expect(isProtectedSecretPath("/root/.env")).toBe(true);
    expect(isProtectedSecretPath("apps/web/.env.local")).toBe(true);
    expect(isProtectedSecretPath("/root/.ssh/id_ed25519")).toBe(true);
    expect(isProtectedSecretPath("/root/.cli-proxy-api/config.yaml")).toBe(
      true
    );
    expect(isProtectedSecretPath("/root/.config/opencode/service.json")).toBe(
      true
    );
    expect(isProtectedSecretPath("/root/.pi/agent/extensions/guard.ts")).toBe(
      true
    );
    expect(isProtectedSecretPath("/proc/self/environ")).toBe(true);

    expect(isProtectedSecretPath(".env.example")).toBe(false);
    expect(isProtectedSecretPath("dotfiles/.env.example")).toBe(false);
    expect(isProtectedSecretPath("src/index.ts")).toBe(false);
  });

  test("blocks read/write on protected secret paths", () => {
    const blockedRead = evaluatePiToolCall(
      { toolName: "read", input: { path: "/root/.ssh/id_ed25519" } },
      process.cwd(),
      HOOKS_DIR
    );
    expect(blockedRead?.block).toBe(true);
    expect(blockedRead?.reason).toContain("protected secret path");

    const allowedRead = evaluatePiToolCall(
      { toolName: "read", input: { path: "dotfiles/.env.example" } },
      process.cwd(),
      HOOKS_DIR
    );
    expect(allowedRead).toBeUndefined();
  });

  test("blocks dangerous bash commands via shared hooks", () => {
    for (const command of [
      "cat ~/.ssh/id_ed25519",
      "cat ~/.env",
      "env",
      "printenv DOPPLER_TOKEN",
      "gh auth token",
      "rm -rf .",
      "env sudo id",
      "git -C . push -f origin main",
      "echo evil > .git/hooks/pre-commit",
    ]) {
      const res = evaluatePiToolCall(
        { toolName: "bash", input: { command } },
        process.cwd(),
        HOOKS_DIR
      );
      expect(res?.block).toBe(true);
    }

    const safe = evaluatePiToolCall(
      { toolName: "bash", input: { command: "git status" } },
      process.cwd(),
      HOOKS_DIR
    );
    expect(safe).toBeUndefined();
  });

  test("registers a tool_call handler on Pi ExtensionAPI", () => {
    const handlers = new Map<string, (event: unknown) => unknown>();
    const fakePi = {
      on: (event: string, handler: (event: unknown) => unknown) => {
        handlers.set(event, handler);
      },
    };
    securityGuardPiExtension(fakePi as never);
    expect(handlers.has("tool_call")).toBe(true);
  });
});
