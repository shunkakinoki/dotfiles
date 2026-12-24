import {
  afterAll,
  beforeAll,
  describe,
  expect,
  setDefaultTimeout,
  test,
} from "bun:test";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// `make patches-check` points this at a freshly installed, patched package.
const packageDir = process.env.OPENCLAW_PACKAGE_DIR;

type ChatMessage = { role: string };
type ChatRequest = { model: string; messages: ChatMessage[] };

setDefaultTimeout(120_000);

describe.skipIf(!packageDir)("OpenClaw model supply loss", () => {
  let root: string;

  beforeAll(() => {
    root = mkdtempSync(join(tmpdir(), "openclaw-behavior-"));
  });
  afterAll(() => {
    rmSync(root, { recursive: true, force: true });
  });

  async function runTurn(
    name: string,
    available: string[],
    toolArguments?: Record<string, unknown>
  ) {
    const work = join(root, name);
    mkdirSync(join(work, "home"), { recursive: true });
    mkdirSync(join(work, "repo"));
    const marker = join(work, "repo", "tool-runs");
    const requests: ChatRequest[] = [];

    const server = Bun.serve({
      hostname: "127.0.0.1",
      port: 0,
      async fetch(request) {
        if (!new URL(request.url).pathname.endsWith("/chat/completions"))
          return Response.json({ object: "list", data: [] });
        const body = (await request.json()) as ChatRequest;
        requests.push(body);
        const toolHasRun = body.messages.some((m) => m.role === "tool");
        // Any model that cannot see the result asks again, so lost history shows
        // up as a second run of the command.
        const reachable =
          body.model === "first" || available.includes(body.model);
        if (toolArguments && reachable && !toolHasRun)
          return completion(body.model, {
            tool_calls: [
              {
                index: 0,
                id: "call_once",
                type: "function",
                function: {
                  name: "exec",
                  arguments: JSON.stringify(toolArguments),
                },
              },
            ],
          });
        if (!available.includes(body.model))
          return Response.json(
            {
              error: {
                message: `No sellers currently meet the minimum discount for '${body.model}'.`,
                type: "invalid_request_error",
              },
            },
            { status: 404 }
          );
        return completion(body.model, { content: `answered by ${body.model}` });
      },
    });

    const model = (id: string) => ({
      id,
      name: id,
      reasoning: false,
      input: ["text"],
      cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
      contextWindow: 200000,
      maxTokens: 4096,
    });
    const config = join(work, "openclaw.json");
    writeFileSync(
      config,
      JSON.stringify({
        // The default log file is shared with any gateway on the same host.
        logging: { file: join(work, "openclaw.log") },
        models: {
          mode: "merge",
          providers: {
            fake: {
              baseUrl: `http://127.0.0.1:${server.port}/v1`,
              apiKey: "test-only",
              api: "openai-completions",
              models: ["first", "second", "third"].map(model),
            },
          },
        },
        agents: {
          defaults: {
            model: {
              primary: "fake/first",
              fallbacks: ["fake/second", "fake/third"],
            },
          },
        },
      })
    );

    try {
      const child = Bun.spawn(
        [
          "node",
          join(packageDir!, "openclaw.mjs"),
          "agent",
          "exec",
          "Run the command once, then report.",
          "--config",
          config,
          "--cwd",
          join(work, "repo"),
          "--json",
        ],
        {
          cwd: join(work, "repo"),
          env: { PATH: process.env.PATH, HOME: join(work, "home") },
          stdout: "pipe",
          stderr: "pipe",
        }
      );
      const [stdout, stderr, exitCode] = await Promise.all([
        new Response(child.stdout).text(),
        new Response(child.stderr).text(),
        child.exited,
      ]);
      return {
        exitCode,
        output: stdout + stderr,
        requests,
        toolRuns: existsSync(marker)
          ? readFileSync(marker, "utf8").trim().split("\n").length
          : 0,
      };
    } finally {
      server.stop(true);
    }
  }

  const once = { command: "echo ran >> tool-runs" };
  const modelsTried = (requests: ChatRequest[]) => [
    ...new Set(requests.map((r) => r.model)),
  ];

  test("switches model when no tool has run", async () => {
    const run = await runTurn("no-tool", ["second", "third"]);

    expect(run.output).toContain("answered by second");
    expect(run.exitCode).toBe(0);
    expect(modelsTried(run.requests)).toEqual(["first", "second"]);
  });

  test("continues on the next model without repeating the tool call", async () => {
    const run = await runTurn("continues", ["second", "third"], once);

    expect(run.toolRuns).toBe(1);
    expect(run.output).toContain("answered by second");
    expect(run.exitCode).toBe(0);
    expect(modelsTried(run.requests)).toEqual(["first", "second"]);
    const second = run.requests.filter((r) => r.model === "second");
    expect(second).toHaveLength(1);
    expect(second[0]!.messages.filter((m) => m.role === "tool")).toHaveLength(
      1
    );
  });

  test("does not repeat a command that is still running in the background", async () => {
    const run = await runTurn("background", ["second", "third"], {
      command: "echo ran >> tool-runs; sleep 5",
      background: true,
    });

    expect(run.toolRuns).toBe(1);
  });

  test("tries every configured model, then fails without repeating the tool call", async () => {
    const run = await runTurn("exhausted", [], once);

    expect(run.toolRuns).toBe(1);
    expect(run.exitCode).not.toBe(0);
    expect(run.output).toContain(
      "No sellers currently meet the minimum discount"
    );
    expect(modelsTried(run.requests)).toEqual(["first", "second", "third"]);
  });
});

function completion(model: string, delta: Record<string, unknown>) {
  const chunk = (choice: Record<string, unknown>) =>
    `data: ${JSON.stringify({
      id: "chatcmpl-test",
      object: "chat.completion.chunk",
      created: 0,
      model,
      choices: [{ index: 0, finish_reason: null, delta: {}, ...choice }],
    })}\n\n`;
  return new Response(
    chunk({ delta: { role: "assistant", ...delta } }) +
      chunk({ finish_reason: delta.tool_calls ? "tool_calls" : "stop" }) +
      "data: [DONE]\n\n",
    { headers: { "content-type": "text/event-stream" } }
  );
}
