import { describe, expect, test } from "bun:test";
import {
  canonicalizeSystemPrompt,
  ensureSessionAffinityHeader,
  setRequestPriorityHeader,
  sortPayloadTools,
  sortSkillBlocks,
} from "../config/pi/prompt-cache";

describe("pi prompt-cache extension helpers", () => {
  test("sorts skill blocks by ASCII name and location", () => {
    const unsorted = [
      "Header text",
      "<available_skills>",
      "  <skill>",
      "    <name>zeta</name>",
      "    <description>Last</description>",
      "    <location>/home/user/.agents/skills/zeta/SKILL.md</location>",
      "  </skill>",
      "  <skill>",
      "    <name>alpha</name>",
      "    <description>Second location</description>",
      "    <location>/home/user/.pi/agent/skills/alpha/SKILL.md</location>",
      "  </skill>",
      "  <skill>",
      "    <name>alpha</name>",
      "    <description>First location</description>",
      "    <location>/home/user/.agents/skills/alpha/SKILL.md</location>",
      "  </skill>",
      "</available_skills>",
    ].join("\n");

    const sorted = sortSkillBlocks(unsorted);
    expect(sorted.indexOf("First location")).toBeLessThan(
      sorted.indexOf("Second location")
    );
    expect(sorted.indexOf("Second location")).toBeLessThan(
      sorted.indexOf("Last")
    );
  });

  test("produces byte-identical static prefixes across different worktrees", () => {
    const buildPrompt = (cwd: string) =>
      [
        "You are a coding assistant.",
        "<tools>\n- bash: run\n- read: read\n</tools>",
        "<rules>\n- Be concise\n</rules>",
        "<docs>\n- Main docs\n</docs>",
        `<project_context>\n<project_instructions path="/home/user/AGENTS.md">\nglobal rules\n</project_instructions>\n\n<project_instructions path="${cwd}/AGENTS.md">\nrepo rules\n</project_instructions>\n</project_context>`,
        `<skills>\nResolve relative paths against the skill's directory (parent of SKILL.md). Use absolute paths in tool calls.\n<available_skills>\n  <skill>\n    <name>z-skill</name>\n    <description>Z</description>\n    <location>${cwd}/.agents/skills/z/SKILL.md</location>\n  </skill>\n  <skill>\n    <name>a-skill</name>\n    <description>A</description>\n    <location>${cwd}/.agents/skills/a/SKILL.md</location>\n  </skill>\n</available_skills>\n</skills>`,
        `<cwd>\n${cwd}\n</cwd>`,
      ].join("\n\n");

    const cwdA = "/home/user/.worktrees/wt-a/repo";
    const cwdB = "/home/user/.worktrees/wt-b/repo";
    const outA = canonicalizeSystemPrompt(
      buildPrompt(cwdA),
      cwdA,
      "/home/user"
    );
    const outB = canonicalizeSystemPrompt(
      buildPrompt(cwdB),
      cwdB,
      "/home/user"
    );

    const splitA = outA.indexOf("\n\n<cwd>\n");
    const splitB = outB.indexOf("\n\n<cwd>\n");
    expect(splitA).toBeGreaterThan(0);
    expect(outA.slice(0, splitA)).toBe(outB.slice(0, splitB));
    expect(outA.indexOf("<skills>")).toBeLessThan(
      outA.indexOf("<project_context>")
    );
    expect(outA.match(/<cwd>/g)).toHaveLength(1);
    expect(outA.slice(splitA)).toContain(cwdA);
    expect(outB.slice(splitB)).toContain(cwdB);
  });

  test("canonicalization is idempotent across repeated turns", () => {
    const cwd = "/home/user/.worktrees/wt-a/repo";
    const prompt = [
      "Preamble",
      `<project_context>\n<project_instructions path="${cwd}/AGENTS.md">\nrules\n</project_instructions>\n</project_context>`,
      `<cwd>\n${cwd}\n</cwd>`,
    ].join("\n\n");
    const once = canonicalizeSystemPrompt(prompt, cwd, "/home/user");
    const twice = canonicalizeSystemPrompt(once, cwd, "/home/user");
    expect(twice).toBe(once);
  });

  test("sorts payload tools deterministically and keeps cache_control on last tool", () => {
    const payload = {
      model: "example-model",
      tools: [
        { type: "function", function: { name: "write" } },
        { type: "function", function: { name: "bash" } },
        {
          type: "function",
          function: { name: "read" },
          cache_control: { type: "ephemeral" },
        },
      ],
    };

    const result = sortPayloadTools(payload) as {
      tools: Array<{
        function: { name: string };
        cache_control?: { type: string };
      }>;
    };
    expect(result.tools.map((t) => t.function.name)).toEqual([
      "bash",
      "read",
      "write",
    ]);
    expect(result.tools[0].cache_control).toBeUndefined();
    expect(result.tools[1].cache_control).toBeUndefined();
    expect(result.tools[2].cache_control).toEqual({ type: "ephemeral" });
    expect(sortPayloadTools(result)).toBeUndefined();
  });

  test("copies session-id or fallback session id to x-session-affinity when missing", () => {
    const headers: Record<string, string | null | undefined> = {
      "session-id": "sess-123",
    };
    ensureSessionAffinityHeader(headers);
    expect(headers["x-session-affinity"]).toBe("sess-123");

    const fromFallback: Record<string, string | null | undefined> = {};
    ensureSessionAffinityHeader(fromFallback, "sess-fallback");
    expect(fromFallback["x-session-affinity"]).toBe("sess-fallback");

    const existing: Record<string, string | null | undefined> = {
      "session-id": "sess-123",
      "x-session-affinity": "pinned-456",
    };
    ensureSessionAffinityHeader(existing, "sess-fallback");
    expect(existing["x-session-affinity"]).toBe("pinned-456");
  });

  test("marks requests only when the launcher asks for the executor class", () => {
    const executor: Record<string, string | null | undefined> = {};
    setRequestPriorityHeader(executor, "executor");
    expect(executor).toEqual({ "x-request-priority": "executor" });

    for (const priority of ["", "planner", "interactive", "Executor"]) {
      const headers: Record<string, string | null | undefined> = {};
      setRequestPriorityHeader(headers, priority);
      expect(headers).toEqual({});
    }
  });
});
