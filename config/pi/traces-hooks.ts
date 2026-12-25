import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

// The guard dedupes and caps the detached uploads `traces hook agent` starts;
// calling traces directly would let every Pi turn stack another upload.
const TRACES_HOOK_GUARD = path.join(
  os.homedir(),
  "dotfiles/config/shared/hooks/traces-agent-hook.sh"
);

const TRACES_INDEX_SESSION = path.join(
  os.homedir(),
  "dotfiles/config/pi/traces-index-session.sh"
);

export function buildTracesEnv(
  sessionFilePath: string,
  tracesBin = TRACES_INDEX_SESSION
): NodeJS.ProcessEnv {
  // The guard silently skips tracing when TRACES_BIN does not exist.
  if (!fs.existsSync(tracesBin)) return process.env;
  return {
    ...process.env,
    TRACES_BIN: tracesBin,
    TRACES_SESSION_FILE: sessionFilePath,
  };
}

export function buildTracesPayload(
  sessionId: string,
  sessionFilePath?: string
): { session_id: string; session_file?: string } {
  return sessionFilePath
    ? { session_id: sessionId, session_file: sessionFilePath }
    : { session_id: sessionId };
}

function sendTraces(event: string, sessionId: string, sessionFilePath: string) {
  try {
    const child = spawn(TRACES_HOOK_GUARD, [event, "--agent", "pi"], {
      stdio: ["pipe", "ignore", "ignore"],
      detached: true,
      env: buildTracesEnv(sessionFilePath),
    });
    // spawn ENOENT is async; the try/catch above cannot see it.
    child.on("error", () => {});
    child.stdin.on("error", () => {});
    child.stdin.end(
      JSON.stringify(buildTracesPayload(sessionId, sessionFilePath))
    );
    child.unref();
  } catch {
    // Hooks should never interrupt the user's Pi turn when Traces is absent.
  }
}

function sessionID(ctx: unknown): string {
  const manager = (ctx as { sessionManager?: { getSessionId?: () => unknown } })
    ?.sessionManager;
  const sid = manager?.getSessionId?.();
  return typeof sid === "string" ? sid : "";
}

function sessionFile(ctx: unknown): string {
  const manager = (
    ctx as { sessionManager?: { getSessionFile?: () => unknown } }
  )?.sessionManager;
  const file = manager?.getSessionFile?.();
  return typeof file === "string" ? file : "";
}

export default function tracesPiHook(
  pi: ExtensionAPI,
  send = sendTraces
): void {
  // Traces keys a session by Pi's own session id, so a turn is dropped rather
  // than filed under a guessed id.
  let session = "";
  let file = "";

  function report(event: string, ctx: unknown) {
    const nextSession = sessionID(ctx);
    const nextFile = sessionFile(ctx);
    if (nextSession && nextSession !== session) {
      session = nextSession;
      file = nextFile;
    } else {
      session = nextSession || session;
      file = nextFile || file;
    }
    // Without a session file there is nothing to share, and Traces would rescan
    // every session on the host looking for it. session-start shares nothing.
    if (!session || !file) return;
    if (event !== "session-start" && !fs.existsSync(file)) return;
    send(event, session, file);
  }

  // Pi emits agent_end once per attempt from inside its retry/compaction loop,
  // but agent_settled once per prompt. Extensions cannot tell a retry from a
  // real ending, so prefer settled. agent_settled only exists from Pi 0.80.5,
  // and Pi's loader accepts a subscription to an unknown event without firing
  // it, so agent_end stays registered as the fallback for older Pi.
  let sawAgentSettled = false;

  pi.on("session_start", (_event, ctx) => {
    report("session-start", ctx);
  });

  // A new session has no file yet here, so it is first shared when it settles.
  // Do not report its prompt later in the run instead: the guard scrubs secrets
  // only on agent-done and session-end.
  pi.on("before_agent_start", (_event, ctx) => {
    report("prompt-submitted", ctx);
  });

  pi.on("agent_end", (_event, ctx) => {
    if (!sawAgentSettled) report("agent-done", ctx);
  });

  pi.on("agent_settled", (_event, ctx) => {
    sawAgentSettled = true;
    report("agent-done", ctx);
  });

  pi.on("session_shutdown", (_event, ctx) => {
    report("session-end", ctx);
    session = "";
    file = "";
  });
}
