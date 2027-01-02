import assert from "node:assert/strict";
import { mkdtempSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import http from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { gzipSync } from "node:zlib";
import {
	buildRedacted429Sample,
	createSurplusGateServer,
	isRetryableCapacity503,
	isRetryableUpstreamProvider429,
	parseSurplusPoolsFromConfigYaml,
	parseSurplusRoute,
	redactSampleText,
} from "./surplus-gate.mjs";

function listen(server) {
	return new Promise((resolve, reject) => {
		server.once("error", reject);
		server.listen(0, "127.0.0.1", () => {
			const addr = server.address();
			resolve(`http://127.0.0.1:${addr.port}`);
		});
	});
}

function close(server) {
	return new Promise((resolve) => server.close(() => resolve()));
}

function onJsonBody(req, handle) {
	let raw = "";
	req.on("data", (chunk) => {
		raw += chunk;
	});
	req.on("end", () => handle(JSON.parse(raw)));
}

test("parseSurplusPoolsFromConfigYaml isolates trusted/untrusted pools, skips disabled and non-coding models", () => {
	const yaml = `
openai-compatibility:
  - name: "surplus-bulk"
    base-url: "https://api.surplusintelligence.ai/min99/v1"
    models:
      - name: "qwen3-coder-next"
        alias: "surplus-bulk"
      - name: "qwen3-coder-next"
        alias: "qwen3-coder-next"
      - name: deepseek-v3.2
        alias: deepseek-v3.2
      - name: "palmyra-vision-7b"
        alias: "palmyra-vision-7b"
  - name: "surplus-bulk-cooled"
    base-url: "https://api.surplusintelligence.ai/min99/v1"
    models:
      - name: "glm-4.7-flash"
        alias: "surplus-bulk"
  - name: "surplus-bulk-min98"
    base-url: "https://api.surplusintelligence.ai/min98/v1"
    models:
      - name: "gemma-4-31b-it"
        alias: "gemma-4-31b-it"
  - name: "surplus-bulk-min96"
    base-url: "https://api.surplusintelligence.ai/min96/v1"
    models:
      - name: "gemma-4-e2b"
        alias: "gemma-4-e2b"
  - name: "surplus-bulk-untrusted"
    base-url: "https://api.surplusintelligence.ai/min99/v1"
    models:
      - name: "qwen3-coder"
        alias: "untrusted/qwen3-coder"
      - name: minimax-m2.5
        alias: untrusted/minimax-m2.5
      - name: "voxtral-small-24b-2507"
        alias: "untrusted/voxtral-small-24b-2507"
  - name: "surplus-bulk-untrusted-min97"
    base-url: "https://api.surplusintelligence.ai/min97/v1"
    models:
      - name: "glm-4.7"
        alias: "untrusted/glm-4.7"
  - name: "surplus-bulk-untrusted-min96"
    base-url: "https://api.surplusintelligence.ai/min96/v1"
    models:
      - name: "deepseek-v4.1-flash"
        alias: "untrusted/deepseek-v4.1-flash"
  - name: "surplus-bulk-fallback"
    disabled: true
    models:
      - name: "should-not-appear"
        alias: "should-not-appear"
  - name: "openrouter"
    models:
      - name: "claude-sonnet-4"
        alias: "claude-sonnet-4"
payload:
  filter: []
`;
	const pools = parseSurplusPoolsFromConfigYaml(yaml);
	assert.deepEqual(pools.get("trusted:min99"), [
		"qwen3-coder-next",
		"deepseek-v3.2",
		"glm-4.7-flash",
	]);
	assert.deepEqual(pools.get("trusted:min98"), ["gemma-4-31b-it"]);
	assert.equal(pools.has("trusted:min96"), false);
	assert.deepEqual(pools.get("untrusted:min99"), ["qwen3-coder", "minimax-m2.5"]);
	assert.deepEqual(pools.get("untrusted:min97"), ["glm-4.7"]);
	assert.deepEqual(pools.get("untrusted:min96"), ["deepseek-v4.1-flash"]);
	assert.equal(pools.has("trusted:min97"), false);
});

test("parseSurplusRoute and isRetryableCapacity503 classify routes and 503 capacity bodies accurately", () => {
	assert.deepEqual(parseSurplusRoute("/trusted/min99/v1/chat/completions"), {
		trustTier: "trusted",
		discountTier: "min99",
		poolKey: "trusted:min99",
		upstreamPath: "/min99/v1/chat/completions",
	});
	assert.deepEqual(parseSurplusRoute("/untrusted/min97/v1/responses?stream=true"), {
		trustTier: "untrusted",
		discountTier: "min97",
		poolKey: "untrusted:min97",
		upstreamPath: "/min97/v1/responses?stream=true",
	});
	assert.equal(parseSurplusRoute("/trusted/min96/v1/chat/completions"), null);
	assert.deepEqual(parseSurplusRoute("/untrusted/min96/v1/responses?stream=true"), {
		trustTier: "untrusted",
		discountTier: "min96",
		poolKey: "untrusted:min96",
		upstreamPath: "/min96/v1/responses?stream=true",
	});
	assert.equal(parseSurplusRoute("/v1/chat/completions"), null);
	assert.equal(parseSurplusRoute("/other/min99/v1/chat/completions"), null);

	assert.equal(
		isRetryableCapacity503(503, '{"error":{"code":"no_capacity","message":"No capacity"}}'),
		true,
	);
	assert.equal(isRetryableCapacity503(503, '{"error":{"code":"no_offers"}}'), true);
	assert.equal(isRetryableCapacity503(503, "no_healthy_sellers for model"), true);
	assert.equal(isRetryableCapacity503(503, "minimum_discount_not_met"), true);
	assert.equal(isRetryableCapacity503(503, "minimum_discount_supply_cooldown"), true);
	assert.equal(isRetryableCapacity503(503, '{"error":"secret_masking_failed"}'), false);
	assert.equal(isRetryableCapacity503(503, '{"error":"scheduled maintenance"}'), false);
	assert.equal(isRetryableCapacity503(429, '{"error":{"code":"no_capacity"}}'), false);
	assert.equal(isRetryableCapacity503(500, '{"error":{"code":"no_capacity"}}'), false);
});

test("pre-stream 503 capacity fails over in-process within the same trust tier and preserves SSE model attribution", async () => {
	const seenRequests = [];
	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			seenRequests.push({
				url: req.url,
				auth: req.headers.authorization,
				model: parsed.model,
			});
			if (parsed.model === "qwen3-coder") {
				res.writeHead(503, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "no_capacity", message: "No capacity" } }));
				return;
			}
			res.writeHead(200, {
				"content-type": "text/event-stream",
				"cache-control": "no-cache",
			});
			res.write(`data: ${JSON.stringify({ id: "cmpl_1", model: parsed.model, choices: [] })}\n\n`);
			res.write("data: [DONE]\n\n");
			res.end();
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"trusted:min99": ["deepseek-v3.2"],
			"untrusted:min99": ["qwen3-coder", "minimax-m2.5", "glm-4.7"],
		},
		maxFallbacks: 3,
		cooldownMs: 30000,
	});
	const gateUrl = await listen(server);

	try {
		const res = await fetch(`${gateUrl}/untrusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: {
				authorization: "Bearer untrusted-secret-key",
				"content-type": "application/json",
			},
			body: JSON.stringify({
				model: "qwen3-coder",
				stream: true,
				messages: [{ role: "user", content: "hi" }],
			}),
		});

		assert.equal(res.status, 200);
		assert.equal(res.headers.get("x-surplus-failover-from"), "qwen3-coder");
		assert.equal(res.headers.get("x-surplus-served-model"), "minimax-m2.5");
		assert.equal(res.headers.get("x-surplus-failover-attempts"), "1");
		const text = await res.text();
		assert.match(text, /"model":"minimax-m2\.5"/);
		assert.equal(seenRequests.length, 2);
		assert.deepEqual(
			seenRequests.map((r) => ({ url: r.url, auth: r.auth, model: r.model })),
			[
				{
					url: "/min99/v1/chat/completions",
					auth: "Bearer untrusted-secret-key",
					model: "qwen3-coder",
				},
				{
					url: "/min99/v1/chat/completions",
					auth: "Bearer untrusted-secret-key",
					model: "minimax-m2.5",
				},
			],
		);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("chat streams report usage and the finish reason once, after the last delta", async () => {
	const chunk = (choices, usage) =>
		`data: ${JSON.stringify({ id: "cmpl_1", model: "glm-5.3-flash", choices, usage })}\n\n`;
	const delta = (value, finish_reason = null) => [{ index: 0, delta: value, finish_reason }];
	const total = { prompt_tokens: 20, completion_tokens: 3, total_tokens: 23 };
	const stream = Buffer.from(
		[
			chunk(delta({ role: "assistant", content: "" }), { prompt_tokens: 20, completion_tokens: 0 }),
			": keepalive\n\n",
			chunk(delta({ content: "はい" }), { prompt_tokens: 0, completion_tokens: 2 }),
			chunk(delta({ content: "." }, "stop"), { prompt_tokens: 0, completion_tokens: 1 }),
			chunk(delta({}), { prompt_tokens: 0, completion_tokens: 0 }),
			chunk(delta({}), total),
			"data: [DONE]\n\n",
		].join(""),
	);
	const upstream = http.createServer((req, res) => {
		req.resume();
		req.on("end", async () => {
			res.writeHead(200, { "content-type": "text/event-stream; charset=utf-8" });
			// Seven-byte writes split both events and multi-byte characters.
			for (let i = 0; i < stream.length; i += 7) {
				res.write(stream.subarray(i, i + 7));
				await new Promise((resolve) => setImmediate(resolve));
			}
			res.end();
		});
	});
	const { server } = createSurplusGateServer({
		upstreamUrl: await listen(upstream),
		staticPools: { "untrusted:min99": ["glm-5.3-flash"] },
	});
	const gateUrl = await listen(server);

	try {
		const post = (path) =>
			fetch(`${gateUrl}/untrusted/min99/v1/${path}`, {
				method: "POST",
				headers: { "content-type": "application/json" },
				body: JSON.stringify({ model: "glm-5.3-flash", stream: true }),
			}).then((res) => res.text());

		const events = (await post("chat/completions")).trimEnd().split("\n\n");
		assert.equal(events[1], ": keepalive");
		assert.equal(events.at(-1), "data: [DONE]");
		const envelope = { id: "cmpl_1", model: "glm-5.3-flash" };
		assert.deepEqual(
			[events[0], ...events.slice(2, -1)].map((event) => JSON.parse(event.slice(6))),
			[
				{ ...envelope, choices: delta({ role: "assistant", content: "" }) },
				{ ...envelope, choices: delta({ content: "はい" }) },
				{ ...envelope, choices: delta({ content: "." }) },
				{ ...envelope, choices: delta({}, "stop") },
				{ ...envelope, choices: [], usage: total },
			],
		);

		assert.equal(await post("responses"), stream.toString("utf8"));
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("strict trust isolation: trusted 503 never crosses into untrusted pool and vice versa", async () => {
	const seenModels = [];
	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			seenModels.push(parsed.model);
			res.writeHead(503, { "content-type": "application/json" });
			res.end(JSON.stringify({ error: { code: "no_offers", message: "No offers" } }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"trusted:min99": ["trusted-only-a"],
			"untrusted:min99": ["untrusted-only-x", "untrusted-only-y"],
		},
		maxFallbacks: 3,
	});
	const gateUrl = await listen(server);

	try {
		const res = await fetch(`${gateUrl}/trusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "trusted-only-a", messages: [] }),
		});
		assert.equal(res.status, 503);
		assert.equal(res.headers.get("x-surplus-failover-exhausted"), "true");
		assert.deepEqual(seenModels, ["trusted-only-a"]);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("bounded attempt budget stops after maxFallbacks and returns 503 with exhaustion headers", async () => {
	const seenModels = [];
	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			seenModels.push(parsed.model);
			res.writeHead(503, { "content-type": "application/json" });
			res.end(JSON.stringify({ error: { code: "no_capacity", message: "No capacity" } }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"untrusted:min99": ["m1", "m2", "m3", "m4", "m5"],
		},
		maxFallbacks: 2,
		cooldownMs: 30000,
	});
	const gateUrl = await listen(server);

	try {
		const res = await fetch(`${gateUrl}/untrusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "m1", messages: [] }),
		});
		assert.equal(res.status, 503);
		assert.equal(res.headers.get("x-surplus-failover-exhausted"), "true");
		assert.equal(res.headers.get("x-surplus-failover-attempts"), "2");
		assert.equal(seenModels.length, 3);
		assert.equal(seenModels[0], "m1");
		assert.equal(new Set(seenModels).size, 3);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("in-memory cooldown skips recently-dry primary and rotates across healthy models, then recovers after cooldownMs", async () => {
	let clock = 1_000_000;
	let failM1 = true;
	const seenModels = [];

	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			seenModels.push(parsed.model);
			if (parsed.model === "m1" && failM1) {
				res.writeHead(503, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "no_capacity" } }));
				return;
			}
			res.writeHead(200, { "content-type": "application/json" });
			res.end(JSON.stringify({ model: parsed.model, ok: true }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"untrusted:min99": ["m1", "m2", "m3"],
		},
		maxFallbacks: 2,
		cooldownMs: 30000,
		now: () => clock,
	});
	const gateUrl = await listen(server);

	try {
		// 1st request: tries m1 (503) -> fails over to m2 (200), cools m1.
		const r1 = await fetch(`${gateUrl}/untrusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "m1", messages: [] }),
		});
		assert.equal(r1.status, 200);
		assert.equal(r1.headers.get("x-surplus-served-model"), "m2");
		assert.deepEqual(seenModels, ["m1", "m2"]);

		// 2nd request within cooldown: skips cooled m1 directly and rotates to m3.
		clock += 5000;
		const r2 = await fetch(`${gateUrl}/untrusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "m1", messages: [] }),
		});
		assert.equal(r2.status, 200);
		assert.equal(r2.headers.get("x-surplus-served-model"), "m3");
		assert.equal(r2.headers.get("x-surplus-failover-from"), "m1");
		assert.deepEqual(seenModels, ["m1", "m2", "m3"]);

		// After cooldown expires, m1 is tried again and succeeds directly.
		clock += 30000;
		failM1 = false;
		const r3 = await fetch(`${gateUrl}/untrusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "m1", messages: [] }),
		});
		assert.equal(r3.status, 200);
		assert.equal(r3.headers.get("x-surplus-served-model"), "m1");
		assert.equal(r3.headers.get("x-surplus-failover-from"), null);
		assert.deepEqual(seenModels, ["m1", "m2", "m3", "m1"]);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("non-retryable statuses (429, 400, non-capacity 503) and GET /models pass through untouched", async () => {
	const seen = [];
	const upstream = http.createServer((req, res) => {
		if (req.method === "GET") {
			seen.push({ method: "GET", url: req.url });
			res.writeHead(200, { "content-type": "application/json" });
			res.end(JSON.stringify({ data: [{ id: "m1" }] }));
			return;
		}
		onJsonBody(req, (parsed) => {
			seen.push({ method: "POST", model: parsed.model });
			if (parsed.model === "rate-limited") {
				res.writeHead(429, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "rate_limit_exceeded" } }));
				return;
			}
			res.writeHead(503, { "content-type": "application/json" });
			res.end(JSON.stringify({ error: { code: "maintenance" } }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"trusted:min99": ["rate-limited", "maint-model", "healthy-backup"],
		},
		maxFallbacks: 2,
	});
	const gateUrl = await listen(server);

	try {
		const getRes = await fetch(`${gateUrl}/trusted/min99/v1/models`);
		assert.equal(getRes.status, 200);

		const r429 = await fetch(`${gateUrl}/trusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "rate-limited", messages: [] }),
		});
		assert.equal(r429.status, 429);
		assert.equal(r429.headers.get("x-surplus-failover-from"), null);

		const r503Maint = await fetch(`${gateUrl}/trusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "maint-model", messages: [] }),
		});
		assert.equal(r503Maint.status, 503);
		assert.equal(r503Maint.headers.get("x-surplus-failover-from"), null);

		assert.deepEqual(seen, [
			{ method: "GET", url: "/min99/v1/models" },
			{ method: "POST", model: "rate-limited" },
			{ method: "POST", model: "maint-model" },
		]);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("hot-reloads pools from config.yaml and reports live stats on /healthz", async () => {
	const dir = mkdtempSync(join(tmpdir(), "surplus-gate-test-"));
	const configPath = join(dir, "config.yaml");
	let clock = 2_000_000;

	writeFileSync(
		configPath,
		`openai-compatibility:
  - name: "surplus-bulk-untrusted"
    models:
      - name: "model-a"
        alias: "untrusted/model-a"
`,
	);

	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			if (parsed.model === "model-a") {
				res.writeHead(503, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "no_capacity" } }));
				return;
			}
			res.writeHead(200, { "content-type": "application/json" });
			res.end(JSON.stringify({ model: parsed.model }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		configPath,
		reloadIntervalMs: 1000,
		now: () => clock,
	});
	const gateUrl = await listen(server);

	try {
		const h1 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h1.ok, true);
		assert.equal(h1.pools["untrusted:min99"], 1);

		// Update config.yaml with a second model and advance clock past reloadIntervalMs.
		writeFileSync(
			configPath,
			`openai-compatibility:
  - name: "surplus-bulk-untrusted"
    models:
      - name: "model-a"
        alias: "untrusted/model-a"
      - name: "model-b"
        alias: "untrusted/model-b"
`,
		);
		const future = new Date(Date.now() + 2000);
		utimesSync(configPath, future, future);
		clock += 2000;

		const res = await fetch(`${gateUrl}/untrusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "model-a", messages: [] }),
		});
		assert.equal(res.status, 200);
		assert.equal(res.headers.get("x-surplus-served-model"), "model-b");

		const h2 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h2.pools["untrusted:min99"], 2);
		assert.equal(h2.stats.totalFailoverSuccess, 1);
		assert.equal(h2.stats.totalRetryable503, 1);
	} finally {
		await close(server);
		await close(upstream);
		rmSync(dir, { recursive: true, force: true });
	}
});

test("retryable 503 seller-busy cooldown stays flat at cooldownMs without escalating streaks", async () => {
	let clock = 5_000_000;

	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			if (parsed.model === "m1") {
				res.writeHead(503, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "no_capacity" } }));
				return;
			}
			res.writeHead(200, { "content-type": "application/json" });
			res.end(JSON.stringify({ model: parsed.model, ok: true }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server, store } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"untrusted:min98": ["m1", "m2"],
		},
		cooldownMs: 30000,
		maxCooldownMs: 300000,
		now: () => clock,
	});
	const gateUrl = await listen(server);

	const postM1 = () =>
		fetch(`${gateUrl}/untrusted/min98/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "m1", messages: [] }),
		});

	try {
		for (let i = 0; i < 6; i += 1) {
			const res = await postM1();
			assert.equal(res.status, 200);
			assert.equal(res.headers.get("x-surplus-served-model"), "m2");

			const health = await (await fetch(`${gateUrl}/healthz`)).json();
			assert.equal(health.maxCooldownMs, 300000);
			assert.equal(health.cooled["untrusted:min98:m1"], 30000);
			assert.deepEqual(health.cooldownStreaks, {});
			assert.equal(health.cooldownStreakCount, 0);
			assert.equal(health.maxCooldownStreak, 0);

			// Still cooled 1ms before flat 30s expiry.
			clock += 29999;
			assert.equal(store.isCooled("untrusted:min98", "m1"), true);

			// Expires at exact 30s boundary so live sellers are re-probed.
			clock += 1;
			assert.equal(store.isCooled("untrusted:min98", "m1"), false);
		}
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("exponential per-(poolKey, model) cooldown doubles on consecutive 404 minimum_discount_not_met up to maxCooldownMs and resets on 200 OK", async () => {
	let clock = 6_000_000;
	let failM1 = true;

	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			if (parsed.model === "m1" && failM1) {
				res.writeHead(404, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "minimum_discount_not_met" } }));
				return;
			}
			res.writeHead(200, { "content-type": "application/json" });
			res.end(JSON.stringify({ model: parsed.model, ok: true }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server, store } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"untrusted:min99": ["m1", "m2"],
		},
		cooldownMs: 30000,
		maxCooldownMs: 300000,
		now: () => clock,
	});
	const gateUrl = await listen(server);

	const postM1 = () =>
		fetch(`${gateUrl}/untrusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "m1", messages: [] }),
		});

	try {
		const expectedDurations = [30000, 60000, 120000, 240000, 300000, 300000];
		for (let i = 0; i < expectedDurations.length; i += 1) {
			const expectedMs = expectedDurations[i];
			const res = await postM1();
			assert.equal(res.status, 404);
			assert.equal(res.headers.get("x-surplus-served-model"), "m1");

			const health = await (await fetch(`${gateUrl}/healthz`)).json();
			assert.equal(health.maxCooldownMs, 300000);
			assert.equal(health.cooled["untrusted:min99:m1"], expectedMs);
			assert.equal(health.cooldownStreaks["untrusted:min99:m1"], i + 1);
			assert.equal(health.cooldownStreakCount, 1);
			assert.equal(health.maxCooldownStreak, i + 1);

			// Still cooled 1ms before expiry.
			clock += expectedMs - 1;
			assert.equal(store.isCooled("untrusted:min99", "m1"), true);

			// Expires at exact boundary, allowing the next probe.
			clock += 1;
			assert.equal(store.isCooled("untrusted:min99", "m1"), false);
		}

		// A 200 OK from m1 immediately clears the streak back to 0.
		failM1 = false;
		const okRes = await postM1();
		assert.equal(okRes.status, 200);
		assert.equal(okRes.headers.get("x-surplus-served-model"), "m1");
		assert.equal(okRes.headers.get("x-surplus-failover-from"), null);

		const healthAfterOk = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.deepEqual(healthAfterOk.cooldownStreaks, {});
		assert.equal(healthAfterOk.cooldownStreakCount, 0);
		assert.equal(healthAfterOk.maxCooldownStreak, 0);

		// Next 404 starts fresh at base cooldownMs (30s), not capped 300s.
		failM1 = true;
		const postResetRes = await postM1();
		assert.equal(postResetRes.status, 404);
		assert.equal(postResetRes.headers.get("x-surplus-served-model"), "m1");

		const healthAfterReset = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(healthAfterReset.cooled["untrusted:min99:m1"], 30000);
		assert.equal(healthAfterReset.cooldownStreaks["untrusted:min99:m1"], 1);
		assert.equal(healthAfterReset.maxCooldownStreak, 1);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("default maxFallbacks=5 recovers when 5 models return 503 capacity and the 5th fallback succeeds", async () => {
	const seenModels = [];
	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			seenModels.push(parsed.model);
			if (parsed.model !== "m6") {
				res.writeHead(503, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "no_capacity" } }));
				return;
			}
			res.writeHead(200, { "content-type": "application/json" });
			res.end(JSON.stringify({ model: parsed.model, ok: true }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"untrusted:min99": ["m1", "m2", "m3", "m4", "m5", "m6"],
		},
	});
	const gateUrl = await listen(server);

	try {
		const health = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(health.maxFallbacks, 5);

		const res = await fetch(`${gateUrl}/untrusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "m1", messages: [] }),
		});
		assert.equal(res.status, 200);
		assert.equal(res.headers.get("x-surplus-served-model"), "m6");
		assert.equal(res.headers.get("x-surplus-failover-from"), "m1");
		assert.equal(res.headers.get("x-surplus-failover-attempts"), "5");
		assert.deepEqual(seenModels, ["m1", "m2", "m3", "m4", "m5", "m6"]);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("tracks upstream 429, 402, 404, and retryable 503 counters in stats and rolling 10-minute recent10m window", async () => {
	let clock = 10_000_000;

	const upstream = http.createServer((req, res) => {
		if (req.method === "GET") {
			res.writeHead(429, { "content-type": "application/json" });
			res.end(JSON.stringify({ error: { code: "rate_limit_exceeded" } }));
			return;
		}
		onJsonBody(req, (parsed) => {
			if (parsed.model === "m-429") {
				res.writeHead(429, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "rate_limit_exceeded" } }));
				return;
			}
			if (parsed.model === "m-402") {
				res.writeHead(402, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "insufficient_credits" } }));
				return;
			}
			if (parsed.model === "m-404") {
				res.writeHead(404, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "minimum_discount_not_met" } }));
				return;
			}
			if (parsed.model === "m-503") {
				res.writeHead(503, { "content-type": "application/json" });
				res.end(JSON.stringify({ error: { code: "no_capacity" } }));
				return;
			}
			res.writeHead(200, { "content-type": "application/json" });
			res.end(JSON.stringify({ model: parsed.model, ok: true }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"untrusted:min99": ["m-503", "m-ok"],
		},
		maxFallbacks: 1,
		cooldownMs: 30000,
		now: () => clock,
	});
	const gateUrl = await listen(server);

	const postModel = (model) =>
		fetch(`${gateUrl}/untrusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model, messages: [] }),
		});

	try {
		const initialHealth = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(initialHealth.stats.totalUpstream429, 0);
		assert.equal(initialHealth.stats.totalUpstream402, 0);
		assert.equal(initialHealth.stats.totalUpstream404MinDiscount, 0);
		assert.deepEqual(initialHealth.recent10m, {
			upstream429: 0,
			upstream429ByPool: {},
			upstream402: 0,
			upstream404MinDiscount: 0,
			retryable503: 0,
		});
		assert.deepEqual(initialHealth.recent429Samples, []);

		assert.equal((await postModel("m-429")).status, 429);
		assert.equal((await postModel("m-402")).status, 402);
		assert.equal((await postModel("m-404")).status, 404);
		assert.equal((await postModel("m-503")).status, 200);
		// Pass-through GET 429 also increments upstream429.
		assert.equal((await fetch(`${gateUrl}/untrusted/min99/v1/models`)).status, 429);

		const h1 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h1.stats.totalUpstream429, 2);
		assert.equal(h1.stats.totalUpstream402, 1);
		assert.equal(h1.stats.totalUpstream404MinDiscount, 1);
		assert.equal(h1.stats.totalRetryable503, 1);
		assert.deepEqual(h1.recent10m, {
			upstream429: 2,
			upstream429ByPool: { "untrusted:min99": 2 },
			upstream402: 1,
			upstream404MinDiscount: 1,
			retryable503: 1,
		});
		assert.equal(h1.recent429Samples.length, 2);

		// Advance 5 minutes and add one more 402.
		clock += 300_000;
		assert.equal((await postModel("m-402")).status, 402);

		const h2 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h2.stats.totalUpstream402, 2);
		assert.deepEqual(h2.recent10m, {
			upstream429: 2,
			upstream429ByPool: { "untrusted:min99": 2 },
			upstream402: 2,
			upstream404MinDiscount: 1,
			retryable503: 1,
		});

		// Advance another 5 minutes (10 minutes total since first batch):
		// first batch expires, only the second 402 remains in recent10m.
		clock += 300_000;
		const h3 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h3.stats.totalUpstream429, 2);
		assert.equal(h3.stats.totalUpstream402, 2);
		assert.equal(h3.stats.totalUpstream404MinDiscount, 1);
		assert.equal(h3.stats.totalRetryable503, 1);
		assert.deepEqual(h3.recent10m, {
			upstream429: 0,
			upstream429ByPool: {},
			upstream402: 1,
			upstream404MinDiscount: 0,
			retryable503: 0,
		});

		// Advance another 5 minutes: recent10m drops to all zeros while totals persist.
		clock += 300_000;
		const h4 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h4.stats.totalUpstream402, 2);
		assert.deepEqual(h4.recent10m, {
			upstream429: 0,
			upstream429ByPool: {},
			upstream402: 0,
			upstream404MinDiscount: 0,
			retryable503: 0,
		});
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("isRetryableUpstreamProvider429 distinguishes upstream provider/seller 429 from key/account or ambiguous 429", () => {
	assert.equal(
		isRetryableUpstreamProvider429(
			429,
			JSON.stringify({
				error: {
					type: "rate_limit_error",
					code: "upstream_rate_limit",
					message: "Upstream provider returned 429",
				},
			}),
		),
		true,
	);
	assert.equal(
		isRetryableUpstreamProvider429(
			429,
			JSON.stringify({
				error: {
					code: "seller_rate_limited",
					message: "Seller rate limit exceeded for model",
				},
			}),
		),
		true,
	);
	assert.equal(
		isRetryableUpstreamProvider429(
			429,
			JSON.stringify({
				error: {
					code: "rate_limit_exceeded",
					message: "Rate limited by upstream provider",
				},
			}),
		),
		true,
	);
	assert.equal(
		isRetryableUpstreamProvider429(429, "Provider throttled this request"),
		true,
	);

	// Key/account/org rate limits and ambiguous bodies must NOT be retried.
	assert.equal(
		isRetryableUpstreamProvider429(
			429,
			JSON.stringify({ error: { code: "rate_limit_exceeded" } }),
		),
		false,
	);
	assert.equal(
		isRetryableUpstreamProvider429(
			429,
			JSON.stringify({
				error: {
					code: "rate_limit_exceeded",
					message: "API key RPM limit exceeded",
				},
			}),
		),
		false,
	);
	assert.equal(
		isRetryableUpstreamProvider429(
			429,
			JSON.stringify({
				error: {
					code: "account_rate_limit_exceeded",
					message: "Account rate limit reached",
				},
			}),
		),
		false,
	);
	assert.equal(
		isRetryableUpstreamProvider429(
			429,
			JSON.stringify({
				error: {
					code: "upstream_rate_limit",
					message: "API key rate limit exceeded",
				},
			}),
		),
		false,
	);
	assert.equal(isRetryableUpstreamProvider429(429, "Too Many Requests"), false);
	assert.equal(isRetryableUpstreamProvider429(429, ""), false);
	assert.equal(
		isRetryableUpstreamProvider429(503, '{"error":{"code":"upstream_rate_limit"}}'),
		false,
	);
});

test("redactSampleText and buildRedacted429Sample strip secrets and truncate messages to 160 chars", () => {
	const rawSecretMessage =
		"Upstream 429 for Bearer example-bearer-value-999 with api_key=example-inline-secret and token:another-inline-secret and key surplus_example_1234567890 " +
		"x".repeat(200);
	const redacted = redactSampleText(rawSecretMessage);
	assert.ok(redacted !== null);
	assert.ok(redacted.length <= 160);
	assert.ok(!redacted.includes("example-bearer-value-999"));
	assert.ok(!redacted.includes("example-inline-secret"));
	assert.ok(!redacted.includes("another-inline-secret"));
	assert.ok(!redacted.includes("surplus_example_1234567890"));
	assert.match(redacted, /Bearer \[REDACTED\]/);
	assert.match(redacted, /api_key=\[REDACTED\]/);

	const sample = buildRedacted429Sample({
		nowMs: Date.UTC(2026, 0, 1, 12, 0, 0),
		pool: "untrusted:min98",
		model: "qwen3-coder",
		retryAfter: "15",
		bodyText: JSON.stringify({
			error: {
				type: "rate_limit_error",
				code: "upstream_rate_limit",
				message: "Provider returned 429 for Bearer sample-token-value-1234567890",
			},
		}),
	});
	assert.deepEqual(sample, {
		at: "2026-01-01T12:00:00.000Z",
		pool: "untrusted:min98",
		model: "qwen3-coder",
		retryAfter: "15",
		errorType: "rate_limit_error",
		errorCode: "upstream_rate_limit",
		message: "Provider returned 429 for Bearer [REDACTED]",
	});
});

test("tracks rolling 10m upstream429ByPool across pools and caps recent429Samples to the last 5 redacted entries", async () => {
	let clock = 20_000_000;
	let seq = 0;

	const upstream = http.createServer((req, res) => {
		let raw = "";
		req.on("data", (chunk) => {
			raw += chunk;
		});
		req.on("end", () => {
			seq += 1;
			const parsed = raw ? JSON.parse(raw) : null;
			res.writeHead(429, {
				"content-type": "application/json",
				"retry-after": String(seq * 5),
			});
			res.end(
				JSON.stringify({
					error: {
						type: "rate_limit_error",
						code: `key_limit_${seq}`,
						message: `Rate limit #${seq} for Bearer fake-auth-value-${seq} api_key=fake-key-val-${seq} ${"detail ".repeat(40)}`,
						model: parsed?.model ?? null,
					},
				}),
			);
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"untrusted:min98": ["m1", "m2"],
			"trusted:min99": ["t1", "t2"],
		},
		maxFallbacks: 2,
		now: () => clock,
	});
	const gateUrl = await listen(server);

	const postTo = (path, model) =>
		fetch(`${gateUrl}${path}`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model, messages: [] }),
		});

	try {
		// 3 calls on untrusted:min98, 2 on trusted:min99, 1 unrouted GET, 1 more on untrusted:min98 (7 total).
		assert.equal((await postTo("/untrusted/min98/v1/chat/completions", "m1")).status, 429);
		clock += 1000;
		assert.equal((await postTo("/untrusted/min98/v1/chat/completions", "m1")).status, 429);
		clock += 1000;
		assert.equal((await postTo("/untrusted/min98/v1/chat/completions", "m2")).status, 429);
		clock += 1000;
		assert.equal((await postTo("/trusted/min99/v1/chat/completions", "t1")).status, 429);
		clock += 1000;
		assert.equal((await postTo("/trusted/min99/v1/chat/completions", "t2")).status, 429);
		clock += 1000;
		assert.equal((await fetch(`${gateUrl}/v1/models`)).status, 429);
		clock += 1000;
		assert.equal((await postTo("/untrusted/min98/v1/chat/completions", "m2")).status, 429);

		const h1 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h1.stats.totalUpstream429, 7);
		assert.equal(h1.recent10m.upstream429, 7);
		assert.deepEqual(h1.recent10m.upstream429ByPool, {
			"untrusted:min98": 4,
			"trusted:min99": 2,
			unknown: 1,
		});

		// Only the last 5 samples (#3..#7) are kept, all redacted and <= 160 chars.
		assert.equal(h1.recent429Samples.length, 5);
		assert.deepEqual(
			h1.recent429Samples.map((s) => s.errorCode),
			["key_limit_3", "key_limit_4", "key_limit_5", "key_limit_6", "key_limit_7"],
		);
		assert.deepEqual(
			h1.recent429Samples.map((s) => s.pool),
			["untrusted:min98", "trusted:min99", "trusted:min99", "unknown", "untrusted:min98"],
		);
		assert.deepEqual(
			h1.recent429Samples.map((s) => s.model),
			["m2", "t1", "t2", null, "m2"],
		);
		assert.deepEqual(
			h1.recent429Samples.map((s) => s.retryAfter),
			["15", "20", "25", "30", "35"],
		);
		for (const sample of h1.recent429Samples) {
			assert.equal(sample.errorType, "rate_limit_error");
			assert.ok(typeof sample.at === "string" && sample.at.endsWith("Z"));
			assert.ok(typeof sample.message === "string" && sample.message.length <= 160);
			assert.ok(!sample.message.includes("fake-auth-value"));
			assert.ok(!sample.message.includes("fake-key-val"));
			assert.match(sample.message, /Bearer \[REDACTED\]/);
			assert.match(sample.message, /api_key=\[REDACTED\]/);
		}

		// After 10 minutes, per-pool rolling counts expire cleanly.
		clock += 600_000;
		const h2 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h2.recent10m.upstream429, 0);
		assert.deepEqual(h2.recent10m.upstream429ByPool, {});
		assert.equal(h2.stats.totalUpstream429, 7);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("upstream provider/seller 429 cools model with flat cooldownMs and fails over; key RPM 429 does not retry or cool", async () => {
	let clock = 30_000_000;
	const seenModels = [];

	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			seenModels.push(parsed.model);
			if (parsed.model === "seller-429-model") {
				res.writeHead(429, {
					"content-type": "application/json",
					"retry-after": "12",
				});
				res.end(
					JSON.stringify({
						error: {
							type: "rate_limit_error",
							code: "upstream_rate_limit",
							message: "Upstream provider returned 429 for seller-429-model",
						},
					}),
				);
				return;
			}
			if (parsed.model === "key-rpm-429-model") {
				res.writeHead(429, {
					"content-type": "application/json",
					"retry-after": "30",
				});
				res.end(
					JSON.stringify({
						error: {
							type: "rate_limit_error",
							code: "rate_limit_exceeded",
							message: "API key RPM limit exceeded for your key",
						},
					}),
				);
				return;
			}
			res.writeHead(200, { "content-type": "application/json" });
			res.end(JSON.stringify({ model: parsed.model, ok: true }));
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server, store } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"untrusted:min98": ["seller-429-model", "healthy-model"],
			"trusted:min98": ["key-rpm-429-model", "trusted-healthy-model"],
		},
		maxFallbacks: 2,
		cooldownMs: 30000,
		maxCooldownMs: 300000,
		now: () => clock,
	});
	const gateUrl = await listen(server);

	const postModel = (path, model) =>
		fetch(`${gateUrl}${path}`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model, messages: [] }),
		});

	try {
		// 1. Upstream provider 429 fails over to healthy-model and cools seller-429-model flat at 30s.
		const r1 = await postModel("/untrusted/min98/v1/chat/completions", "seller-429-model");
		assert.equal(r1.status, 200);
		assert.equal(r1.headers.get("x-surplus-failover-from"), "seller-429-model");
		assert.equal(r1.headers.get("x-surplus-served-model"), "healthy-model");
		assert.equal(r1.headers.get("x-surplus-failover-attempts"), "1");
		assert.deepEqual(seenModels, ["seller-429-model", "healthy-model"]);
		assert.equal(store.isCooled("untrusted:min98", "seller-429-model"), true);

		const h1 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h1.cooled["untrusted:min98:seller-429-model"], 30000);
		assert.deepEqual(h1.cooldownStreaks, {});
		assert.equal(h1.stats.totalUpstream429, 1);
		assert.equal(h1.stats.totalFailoverSuccess, 1);
		assert.deepEqual(h1.recent10m.upstream429ByPool, { "untrusted:min98": 1 });
		assert.equal(h1.recent429Samples.length, 1);
		assert.equal(h1.recent429Samples[0].model, "seller-429-model");
		assert.equal(h1.recent429Samples[0].errorCode, "upstream_rate_limit");
		assert.equal(h1.recent429Samples[0].retryAfter, "12");

		// Confirm flat cooldown (not exponential): expire and hit again -> still 30s, streak stays 0.
		clock += 30000;
		assert.equal(store.isCooled("untrusted:min98", "seller-429-model"), false);
		const r1b = await postModel("/untrusted/min98/v1/chat/completions", "seller-429-model");
		assert.equal(r1b.status, 200);
		const h1b = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h1b.cooled["untrusted:min98:seller-429-model"], 30000);
		assert.deepEqual(h1b.cooldownStreaks, {});

		// 2. Key RPM 429 returns 429 directly without retrying or cooling the model.
		seenModels.length = 0;
		const r2 = await postModel("/trusted/min98/v1/chat/completions", "key-rpm-429-model");
		assert.equal(r2.status, 429);
		assert.equal(r2.headers.get("x-surplus-failover-from"), null);
		assert.equal(r2.headers.get("x-surplus-served-model"), "key-rpm-429-model");
		assert.deepEqual(seenModels, ["key-rpm-429-model"]);
		assert.equal(store.isCooled("trusted:min98", "key-rpm-429-model"), false);

		const h2 = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(h2.stats.totalUpstream429, 3);
		assert.deepEqual(h2.recent10m.upstream429ByPool, {
			"untrusted:min98": 2,
			"trusted:min98": 1,
		});
		assert.equal(h2.recent429Samples.at(-1).model, "key-rpm-429-model");
		assert.equal(h2.recent429Samples.at(-1).errorCode, "rate_limit_exceeded");
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("upstream provider 429 returns 429 with exhaustion headers when all candidates fail", async () => {
	const seenModels = [];
	const upstream = http.createServer((req, res) => {
		onJsonBody(req, (parsed) => {
			seenModels.push(parsed.model);
			res.writeHead(429, { "content-type": "application/json", "retry-after": "8" });
			res.end(
				JSON.stringify({
					error: {
						code: "seller_rate_limited",
						message: `Seller rate limited for ${parsed.model}`,
					},
				}),
			);
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({
		upstreamUrl,
		staticPools: {
			"trusted:min98": ["m1", "m2"],
		},
		maxFallbacks: 2,
		cooldownMs: 30000,
	});
	const gateUrl = await listen(server);

	try {
		const res = await fetch(`${gateUrl}/trusted/min98/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ model: "m1", messages: [] }),
		});
		assert.equal(res.status, 429);
		assert.equal(res.headers.get("x-surplus-failover-exhausted"), "true");
		assert.equal(res.headers.get("x-surplus-failover-attempts"), "1");
		assert.deepEqual(seenModels, ["m1", "m2"]);

		const health = await (await fetch(`${gateUrl}/healthz`)).json();
		assert.equal(health.stats.totalFailoverExhausted, 1);
		assert.equal(health.stats.totalUpstream429, 2);
		assert.deepEqual(health.recent10m.upstream429ByPool, { "trusted:min98": 2 });
		assert.equal(health.recent429Samples.length, 2);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("X-Exact-Model is answered by the named model or a neutral 503 and leaves other callers' failover alone", async () => {
	const seen = [];
	let dry = { status: 503, body: { error: { code: "minimum_discount_supply_cooldown" } } };
	const upstream = http.createServer((req, res) => {
		onJsonBody(req, ({ model }) => {
			seen.push({ model, exact: req.headers["x-exact-model"] });
			const reply = model === "m1" && dry ? dry : { status: 200, body: { model } };
			res.writeHead(reply.status, { "content-type": "application/json" });
			res.end(JSON.stringify(reply.body));
		});
	});
	const upstreamUrl = await listen(upstream);
	const { server, store } = createSurplusGateServer({
		upstreamUrl,
		staticPools: { "trusted:min99": ["m1", "m2"] },
		maxFallbacks: 5,
		cooldownMs: 30000,
	});
	const gateUrl = await listen(server);
	const ask = async (headers = {}) => {
		const res = await fetch(`${gateUrl}/trusted/min99/v1/chat/completions`, {
			method: "POST",
			headers: { "content-type": "application/json", ...headers },
			body: JSON.stringify({ model: "m1", messages: [] }),
		});
		return { status: res.status, body: await res.json() };
	};
	const exact = { "x-exact-model": "true" };
	const unavailable = {
		status: 503,
		body: {
			error: { code: "no_capacity", message: "No capacity for m1", type: "upstream_error" },
		},
	};

	try {
		const supply503 = dry;
		const provider429 = {
			status: 429,
			body: { error: { message: "Seller rate limit exceeded" } },
		};
		const missing404 = { status: 404, body: { error: { code: "minimum_discount_not_met" } } };

		for (const reply of [supply503, provider429]) {
			dry = reply;
			assert.equal(isRetryableCapacity503(503, JSON.stringify(supply503.body)), true);
			assert.deepEqual(await ask(exact), unavailable);
			assert.equal(store.isCooled("trusted:min99", "m1"), false);
		}
		dry = missing404;
		assert.equal((await ask(exact)).status, 404);
		assert.equal(store.isCooled("trusted:min99", "m1"), false);
		assert.deepEqual(new Set(seen.map(({ model }) => model)), new Set(["m1"]));

		// Another caller still fails over, and its cooldown does not swap the exact caller.
		dry = supply503;
		assert.deepEqual(await ask(), { status: 200, body: { model: "m2" } });
		assert.equal(store.isCooled("trusted:min99", "m1"), true);
		dry = null;
		assert.deepEqual(await ask(exact), { status: 200, body: { model: "m1" } });
		assert.ok(seen.every((request) => request.exact === undefined));
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("unfloored supply refusals become a retryable 503 and every other reply passes through", async () => {
	const replies = {
		"dry-404": [404, { error: { code: "minimum_discount_not_met", message: "No offers" } }],
		"dry-message": [404, { error: { message: "Model unavailable at the desired price." } }],
		"dry-503": [503, { error: { code: "minimum_discount_supply_cooldown" } }],
		missing: [404, { error: { code: "model_not_found", message: "unknown model" } }],
		maintenance: [503, { error: { code: "maintenance" } }],
		oversized: [404, { error: { code: "model_not_found", message: "x".repeat(70_000) } }],
		healthy: [200, { ok: true }],
	};
	const seen = [];
	const upstream = http.createServer((req, res) => {
		onJsonBody(req, ({ model }) => {
			seen.push({ url: req.url, model });
			const [status, body] = replies[model];
			const headers = { "content-type": "application/json", "retry-after": "60" };
			let payload = Buffer.from(JSON.stringify(body));
			if (/gzip/.test(req.headers["accept-encoding"] ?? "")) {
				headers["content-encoding"] = "gzip";
				payload = gzipSync(payload);
			}
			headers["content-length"] = payload.length;
			res.writeHead(status, headers);
			res.end(payload);
		});
	});
	const upstreamUrl = await listen(upstream);
	const { server, store, stats } = createSurplusGateServer({ upstreamUrl, staticPools: {} });
	const gateUrl = await listen(server);

	try {
		for (const model of Object.keys(replies)) {
			const res = await fetch(`${gateUrl}/v1/chat/completions`, {
				method: "POST",
				headers: { "content-type": "application/json", "accept-encoding": "gzip" },
				body: JSON.stringify({ model, messages: [] }),
			});
			const body = await res.json();
			if (model.startsWith("dry-")) {
				assert.equal(res.status, 503, model);
				assert.equal(res.headers.get("retry-after"), null);
				assert.deepEqual(body, {
					error: {
						code: "no_capacity",
						message: "Service Unavailable: Model unavailable at the desired price.",
						type: "upstream_error",
					},
				});
			} else {
				assert.equal(res.status, replies[model][0], model);
				assert.equal(res.headers.get("retry-after"), "60", model);
				assert.deepEqual(body, replies[model][1]);
			}
		}
		assert.deepEqual(
			seen,
			Object.keys(replies).map((model) => ({ url: "/v1/chat/completions", model })),
		);
		assert.equal(stats.totalUnflooredUnavailable, 3);
		assert.deepEqual(store.snapshot().cooled, {});
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("an oversized unfloored error that breaks midway fails the client instead of hanging it", async () => {
	const upstream = http.createServer((req, res) => {
		onJsonBody(req, () => {
			res.writeHead(404, { "content-length": 80_000 });
			res.write("x".repeat(70_000));
			setTimeout(() => res.destroy(), 50);
		});
	});
	const upstreamUrl = await listen(upstream);
	const { server } = createSurplusGateServer({ upstreamUrl, staticPools: {} });
	const gateUrl = await listen(server);

	try {
		const res = await fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: JSON.stringify({ model: "any", messages: [] }),
			signal: AbortSignal.timeout(3000),
		});
		await assert.rejects(res.text(), (err) => err.name !== "TimeoutError");
	} finally {
		server.closeAllConnections();
		await close(server);
		await close(upstream);
	}
});
