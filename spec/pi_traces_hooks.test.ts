import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import {
  chmodSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import os from "node:os";
import path from "node:path";
import tracesPiHook, {
  buildTracesEnv,
  buildTracesPayload,
} from "../config/pi/traces-hooks";

const INDEX_SESSION = path.resolve(
  import.meta.dir,
  "../config/pi/traces-index-session.sh"
);

let tmp = "";

beforeAll(() => {
  tmp = mkdtempSync(path.join(os.tmpdir(), "pi-traces-hooks-"));
});

afterAll(() => {
  rmSync(tmp, { recursive: true, force: true });
});

describe("pi traces-hooks extension", () => {
  test("includes session_file when a non-empty path is provided", () => {
    expect(
      buildTracesPayload("sess-123", "/home/user/.pi/agent/sessions/p/s.jsonl")
    ).toEqual({
      session_id: "sess-123",
      session_file: "/home/user/.pi/agent/sessions/p/s.jsonl",
    });
  });

  test("omits session_file when absent or empty", () => {
    expect(buildTracesPayload("sess-123")).toEqual({
      session_id: "sess-123",
    });
    expect(buildTracesPayload("sess-123", "")).toEqual({
      session_id: "sess-123",
    });
  });

  test("hands the guard the indexing wrapper only when it is installed", () => {
    expect(buildTracesEnv("/s.jsonl", INDEX_SESSION)).toMatchObject({
      TRACES_BIN: INDEX_SESSION,
      TRACES_SESSION_FILE: "/s.jsonl",
    });
    expect(buildTracesEnv("/s.jsonl", path.join(tmp, "missing"))).toBe(
      process.env
    );
  });
});

describe("pi traces-hooks events", () => {
  function drive(sessionFile?: string) {
    const sent: string[] = [];
    const handlers = new Map<string, (event: unknown, ctx: unknown) => void>();
    tracesPiHook(
      {
        on: (name: string, handler: (event: unknown, ctx: unknown) => void) =>
          handlers.set(name, handler),
      } as never,
      (event) => {
        sent.push(event);
      }
    );
    const ctx = {
      sessionManager: {
        getSessionId: () => "sess-123",
        getSessionFile: () => sessionFile,
      },
    };
    return { sent, fire: (name: string) => handlers.get(name)?.({}, ctx) };
  }

  test("first shares a new session when it settles, not mid-run", () => {
    const file = path.join(tmp, "new-session.jsonl");
    const { sent, fire } = drive(file);

    fire("session_start");
    fire("before_agent_start");
    writeFileSync(file, "{}\n");
    fire("turn_end");
    expect(sent).toEqual(["session-start"]);
    fire("agent_settled");
    expect(sent).toEqual(["session-start", "agent-done"]);

    fire("before_agent_start");
    fire("agent_settled");
    fire("session_shutdown");
    expect(sent.slice(2)).toEqual([
      "prompt-submitted",
      "agent-done",
      "session-end",
    ]);
  });

  test("reports nothing for a session Pi never saves", () => {
    const { sent, fire } = drive();
    for (const event of [
      "session_start",
      "before_agent_start",
      "turn_end",
      "agent_settled",
      "session_shutdown",
    ]) {
      fire(event);
    }
    expect(sent).toEqual([]);
  });
});

describe("traces-index-session.sh", () => {
  const payload = '{"session_id":"sess-123"}';
  let file = "";

  beforeAll(() => {
    mkdirSync(path.join(tmp, "bin"));
    const traces = path.join(tmp, "bin/traces");
    writeFileSync(
      traces,
      '#!/bin/sh\necho "$*" >>"$TRACES_LOG"\ncat >>"$TRACES_LOG"\n'
    );
    chmodSync(traces, 0o755);
    file = path.join(tmp, "session.jsonl");
    writeFileSync(file, "{}\n");
  });

  function run(event: string, sessionFile: string): string[] {
    const log = path.join(tmp, "traces.log");
    writeFileSync(log, "");
    Bun.spawnSync([INDEX_SESSION, "hook", "agent", event, "--agent", "pi"], {
      env: {
        PATH: `${path.join(tmp, "bin")}:${process.env.PATH}`,
        TRACES_LOG: log,
        TRACES_SESSION_FILE: sessionFile,
      },
      stdin: Buffer.from(payload),
    });
    return readFileSync(log, "utf8").split("\n").filter(Boolean);
  }

  const hook = (event: string) => [`hook agent ${event} --agent pi`, payload];

  test("indexes the session's file without publishing it, then runs the hook", () => {
    for (const event of ["prompt-submitted", "agent-done", "session-end"]) {
      expect(run(event, file)).toEqual([
        `share off --source-path ${file} --agent pi --source agent_hook --json`,
        ...hook(event),
      ]);
    }
  });

  test("runs only the hook when there is nothing to index", () => {
    expect(run("session-start", file)).toEqual(hook("session-start"));
    expect(run("agent-done", path.join(tmp, "missing"))).toEqual(
      hook("agent-done")
    );
  });
});
