import assert from "node:assert/strict";
import http from "node:http";
import net from "node:net";
import test from "node:test";
import { ConcurrencyGate, createBoundlessGateServer } from "./boundless-gate.mjs";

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

test("ConcurrencyGate defaults to AIMD bounds (24/24/64) and enforces fixed cap with strict FIFO wakeup", async () => {
	const defaults = new ConcurrencyGate();
	assert.equal(defaults.minConcurrent, 24);
	assert.equal(defaults.currentLimit, 24);
	assert.equal(defaults.maxConcurrent, 64);
	assert.equal(defaults.stats().probeThreshold, 20);
	assert.equal(defaults.queueTimeoutMs, 80000);
	assert.equal(defaults.maxQueue, 300);

	const gate = new ConcurrencyGate({ maxConcurrent: 24, queueTimeoutMs: 5000 });
	const releases = [];

	for (let i = 0; i < 24; i += 1) {
		releases.push(await gate.acquire());
	}
	assert.equal(gate.stats().inFlight, 24);
	assert.equal(gate.stats().queued, 0);

	const order = [];
	const waiters = [1, 2, 3, 4].map((id) =>
		gate.acquire().then((rel) => {
			order.push(id);
			return rel;
		}),
	);
	assert.equal(gate.stats().queued, 4);
	assert.equal(gate.stats().totalQueued, 4);

	for (let i = 0; i < 4; i += 1) {
		releases[i]();
	}
	const acquiredWaiters = await Promise.all(waiters);
	assert.deepEqual(order, [1, 2, 3, 4]);
	assert.equal(gate.stats().inFlight, 24);
	assert.equal(gate.stats().queued, 0);

	for (let i = 4; i < releases.length; i += 1) {
		releases[i]();
	}
	for (const rel of acquiredWaiters) {
		rel();
		rel(); // idempotent double-release must not decrement below 0
	}
	assert.equal(gate.stats().inFlight, 0);
});

test("HTTP proxy caps upstream concurrency at 24, preserves headers/SSE streaming, and exposes /healthz", async () => {
	let active = 0;
	let peak = 0;
	const seenAuth = [];
	const releaseQueue = [];

	const upstream = http.createServer((req, res) => {
		active += 1;
		peak = Math.max(peak, active);
		seenAuth.push(req.headers.authorization || "");

		let body = "";
		req.on("data", (chunk) => {
			body += chunk;
		});
		req.on("end", () => {
			res.writeHead(200, {
				"content-type": "text/event-stream",
				"cache-control": "no-cache",
			});
			res.write(`data: ${JSON.stringify({ url: req.url, body })}\n\n`);
			const done = () => {
				res.write("data: [DONE]\n\n");
				res.end();
				active -= 1;
			};
			releaseQueue.push(done);
		});
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createBoundlessGateServer({
		upstreamUrl,
		maxConcurrent: 24,
		queueTimeoutMs: 5000,
	});
	const gateUrl = await listen(server);

	try {
		const requests = Array.from({ length: 30 }, (_, i) =>
			fetch(`${gateUrl}/v1/chat/completions?req=${i}`, {
				method: "POST",
				headers: {
					authorization: `Bearer tok-${i}`,
					"content-type": "application/json",
				},
				body: JSON.stringify({ id: i }),
			}).then(async (r) => ({ status: r.status, text: await r.text() })),
		);

		// Wait until all 24 slots are held and 6 are queued.
		for (let i = 0; i < 100; i += 1) {
			const h = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
			if (h.inFlight === 24 && h.queued === 6 && releaseQueue.length === 24) {
				break;
			}
			await new Promise((r) => setTimeout(r, 10));
		}

		const midHealth = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(midHealth.ok, true);
		assert.equal(midHealth.inFlight, 24);
		assert.equal(midHealth.queued, 6);
		assert.equal(midHealth.maxConcurrent, 24);
		assert.equal(peak, 24);

		// Drain responses in batches so queued requests wake up.
		while (seenAuth.length < 30 || active > 0) {
			const batch = releaseQueue.splice(0, releaseQueue.length);
			for (const fn of batch) {
				fn();
			}
			await new Promise((r) => setTimeout(r, 15));
		}

		const results = await Promise.all(requests);
		assert.equal(peak, 24);
		assert.equal(results.length, 30);
		for (const r of results) {
			assert.equal(r.status, 200);
			assert.match(r.text, /data: \[DONE\]/);
		}
		assert.equal(seenAuth.length, 30);
		assert.ok(seenAuth.includes("Bearer tok-0"));
		assert.ok(seenAuth.includes("Bearer tok-29"));

		const endHealth = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(endHealth.inFlight, 0);
		assert.equal(endHealth.queued, 0);
		assert.equal(endHealth.totalOk, 30);
		assert.equal(endHealth.totalQueued, 6);
		assert.equal(endHealth.total429, 0);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("HTTP proxy returns 429 with Retry-After: 15 for unmarked requests on queue timeout and queue overflow", async () => {
	const openResponses = [];
	const upstream = http.createServer((_req, res) => {
		res.writeHead(200, { "content-type": "text/event-stream" });
		res.write("data: hold\n\n");
		openResponses.push(res);
	});

	const upstreamUrl = await listen(upstream);
	const { server, gate } = createBoundlessGateServer({
		upstreamUrl,
		maxConcurrent: 1,
		queueTimeoutMs: 1000,
		maxQueue: 1,
	});
	const gateUrl = await listen(server);

	try {
		const holderController = new AbortController();
		const holder = fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
			signal: holderController.signal,
		}).catch(() => null);

		for (let i = 0; i < 50 && openResponses.length < 1; i += 1) {
			await new Promise((r) => setTimeout(r, 10));
		}
		assert.equal(openResponses.length, 1);

		// 1st waiter fills the queue (maxQueue=1) and times out;
		// 2nd waiter immediately gets 429 queue_full.
		const queuedPromise = fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
		});
		for (let i = 0; i < 50 && gate.stats().queued < 1; i += 1) {
			await new Promise((r) => setTimeout(r, 10));
		}
		const overflowRes = await fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
		});
		assert.equal(overflowRes.status, 429);
		assert.equal(overflowRes.headers.get("retry-after"), "15");
		const overflowBody = await overflowRes.json();
		assert.equal(overflowBody.error.code, "queue_full");

		const timedOutRes = await queuedPromise;
		assert.equal(timedOutRes.status, 429);
		assert.equal(timedOutRes.headers.get("retry-after"), "15");
		const timedOutBody = await timedOutRes.json();
		assert.equal(timedOutBody.error.code, "queue_timeout");
		assert.match(timedOutBody.error.message, /timed out/i);

		holderController.abort();
		await holder;
		for (const res of openResponses) {
			res.end();
		}

		for (let i = 0; i < 50; i += 1) {
			const h = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
			if (h.inFlight === 0 && h.queued === 0) {
				break;
			}
			await new Promise((r) => setTimeout(r, 10));
		}

		const h = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(h.inFlight, 0);
		assert.equal(h.queued, 0);
		assert.equal(h.total429, 2);
	} finally {
		server.closeAllConnections();
		upstream.closeAllConnections();
		await close(server);
		await close(upstream);
	}
});

test("HTTP proxy releases slot on client abort and upstream error without leaking", async () => {
	let mode = "hang";
	const upstream = http.createServer((req, res) => {
		if (mode === "reset") {
			req.socket.destroy();
			return;
		}
		if (mode === "hang") {
			res.writeHead(200, { "content-type": "text/event-stream" });
			res.write("data: first-chunk\n\n");
			return;
		}
		res.writeHead(200, { "content-type": "application/json" });
		res.end(JSON.stringify({ ok: true }));
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createBoundlessGateServer({
		upstreamUrl,
		maxConcurrent: 1,
		queueTimeoutMs: 2000,
	});
	const gateUrl = await listen(server);

	try {
		// 1) Client aborts mid-stream -> slot must be released.
		const ac = new AbortController();
		const res = await fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
			signal: ac.signal,
		});
		const reader = res.body.getReader();
		const first = await reader.read();
		assert.match(new TextDecoder().decode(first.value), /first-chunk/);
		ac.abort();
		await reader.cancel().catch(() => {});

		for (let i = 0; i < 50; i += 1) {
			const h = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
			if (h.inFlight === 0) {
				break;
			}
			await new Promise((r) => setTimeout(r, 10));
		}
		assert.equal((await fetch(`${gateUrl}/healthz`).then((r) => r.json())).inFlight, 0);

		// 2) Upstream resets socket -> 502 and slot released.
		mode = "reset";
		const errRes = await fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
		});
		assert.equal(errRes.status, 502);
		assert.equal((await fetch(`${gateUrl}/healthz`).then((r) => r.json())).inFlight, 0);

		// 3) Subsequent normal request succeeds cleanly.
		mode = "ok";
		const okRes = await fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
		});
		assert.equal(okRes.status, 200);
		assert.deepEqual(await okRes.json(), { ok: true });
		assert.equal((await fetch(`${gateUrl}/healthz`).then((r) => r.json())).inFlight, 0);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("waiters start by class, first come first served inside each", async () => {
	const gate = new ConcurrencyGate({ maxConcurrent: 1, queueTimeoutMs: 5000 });
	let release = await gate.acquire();
	const order = [];
	const wait = (id, priority) =>
		gate.acquire(undefined, { priority }).then((rel) => {
			order.push(id);
			release = rel;
		});
	const waiters = [
		wait("unmarked-1"),
		wait("executor-1", "executor"),
		wait("chat-1", "interactive"),
		wait("unknown-1", "planner"),
		wait("executor-2", "executor"),
		wait("empty-1", ""),
		wait("chat-2", "interactive"),
	];
	assert.equal(gate.stats().queuedInteractive, 2);
	assert.equal(gate.stats().queuedExecutor, 2);

	for (let i = 0; i < waiters.length; i += 1) {
		release();
		await new Promise((resolve) => setImmediate(resolve));
	}
	await Promise.all(waiters);
	release();
	assert.deepEqual(order, [
		"chat-1",
		"chat-2",
		"executor-1",
		"executor-2",
		"unmarked-1",
		"unknown-1",
		"empty-1",
	]);
	assert.equal(gate.stats().inFlight, 0);
});

test("a request that waited 25 s keeps its place, behind executors only", async (t) => {
	t.mock.timers.enable({ apis: ["setTimeout"] });
	const gate = new ConcurrencyGate({ maxConcurrent: 1 });
	let release = await gate.acquire();
	const order = [];
	const wait = (id, priority) =>
		gate.acquire(undefined, { priority }).then(
			(rel) => {
				order.push(id);
				release = rel;
			},
			(err) => order.push(`${id}: ${err.code}`),
		);
	const waiters = [wait("old")];
	t.mock.timers.tick(25_000);
	waiters.push(wait("new"), wait("executor", "executor"));
	for (let i = 0; i < waiters.length; i += 1) {
		await new Promise((resolve) => setImmediate(resolve));
		release();
	}
	await Promise.all(waiters);
	release();
	assert.deepEqual(order, ["executor", "old", "new"]);
	assert.equal(gate.stats().inFlight, 0);
});

test("a request is refused once, after 80 s", async (t) => {
	t.mock.timers.enable({ apis: ["setTimeout"] });
	const gate = new ConcurrencyGate({ maxConcurrent: 1 });
	const release = await gate.acquire();
	let refused = null;
	const waiter = gate.acquire().catch((err) => {
		refused = err.code;
	});
	t.mock.timers.tick(79_999);
	await new Promise((resolve) => setImmediate(resolve));
	assert.equal(refused, null);
	assert.equal(gate.stats().queued, 1);
	t.mock.timers.tick(1);
	await waiter;
	assert.equal(refused, "queue_timeout");
	assert.equal(gate.stats().queued, 0);
	release();
});

test("queue timeout with no other provider left: the repeats are refused at once and end in a 429", async () => {
	const seen = [];
	const held = [];
	const upstream = http.createServer((req, res) => {
		let body = "";
		req.on("data", (chunk) => {
			body += chunk;
		});
		req.on("end", () => {
			seen.push(body);
			held.push(() => res.end("{}"));
		});
	});
	const upstreamUrl = await listen(upstream);
	const { server, gate } = createBoundlessGateServer({
		upstreamUrl,
		maxConcurrent: 1,
		queueTimeoutMs: 500,
	});
	const gateUrl = await listen(server);
	const until = async (ready) => {
		for (let i = 0; i < 200 && !ready(); i += 1) {
			await new Promise((resolve) => setTimeout(resolve, 5));
		}
		assert.ok(ready());
	};
	const send = (body) => fetch(`${gateUrl}/v1/chat/completions`, { method: "POST", body });

	try {
		const holder = send("holder");
		await until(() => held.length === 1);

		// CLIProxyAPI with request-retry: 3 and no other provider for the model.
		for (let attempt = 0; attempt < 4; attempt += 1) {
			const res = await send("turn");
			assert.equal(res.status, 429);
			assert.equal((await res.json()).error.code, "queue_timeout");
			assert.equal(gate.stats().totalQueued, 1);
		}

		const other = send("other turn");
		await until(() => gate.stats().queued === 1);
		const clientRetry = send("turn");
		await until(() => gate.stats().queued === 2);
		held[0]();
		await until(() => held.length === 2);
		held[1]();
		await until(() => held.length === 3);
		held[2]();
		const answers = await Promise.all([holder, other, clientRetry]);
		assert.deepEqual(
			answers.map((res) => res.status),
			[200, 200, 200],
		);
		assert.deepEqual(seen, ["holder", "other turn", "turn"]);
	} finally {
		server.closeAllConnections();
		upstream.closeAllConnections();
		await close(server);
		await close(upstream);
	}
});

test("a client that hangs up while queued leaves at once and never reaches the upstream", async () => {
	const seen = [];
	const held = [];
	const upstream = http.createServer((req, res) => {
		seen.push(req.url);
		req.resume();
		held.push(() => res.end("{}"));
	});
	const upstreamUrl = await listen(upstream);
	const { server, gate } = createBoundlessGateServer({ upstreamUrl, maxConcurrent: 1 });
	const gateUrl = await listen(server);
	const until = async (ready) => {
		for (let i = 0; i < 200 && !ready(); i += 1) {
			await new Promise((resolve) => setTimeout(resolve, 5));
		}
		assert.ok(ready());
	};
	const send = (path, signal, body = "{}") =>
		fetch(`${gateUrl}${path}`, { method: "POST", body, signal }).then((r) => r.text());

	try {
		const holder = send("/holder");
		await until(() => held.length === 1);
		const hangUp = new AbortController();
		const largeBody = "a".repeat(1_000_000);
		const gone = send("/gone", hangUp.signal, largeBody).catch((err) => err.name);
		await until(() => gate.stats().queued === 1);
		const next = send("/next");
		await until(() => gate.stats().queued === 2);

		hangUp.abort();
		assert.equal(await gone, "AbortError");
		await until(() => gate.stats().queued === 1);
		assert.equal(gate.stats().inFlight, 1);

		held[0]();
		await until(() => held.length === 2);
		held[1]();
		await Promise.all([holder, next]);
		assert.deepEqual(seen, ["/holder", "/next"]);
		assert.equal(gate.stats().inFlight, 0);
	} finally {
		server.closeAllConnections();
		await close(server);
		await close(upstream);
	}
});

test("unmarked requests get every slot the other classes leave free", async () => {
	const gate = new ConcurrencyGate({ maxConcurrent: 24, queueTimeoutMs: 5000 });
	const releases = await Promise.all(Array.from({ length: 24 }, () => gate.acquire()));
	assert.equal(gate.stats().inFlight, 24);
	assert.equal(gate.stats().totalQueued, 0);
	for (const release of releases) {
		release();
	}
});

test("a full queue gives up its newest lowest-class waiter to a higher class", async () => {
	const gate = new ConcurrencyGate({ maxConcurrent: 1, queueTimeoutMs: 5000, maxQueue: 2 });
	let release = await gate.acquire();
	const order = [];
	const wait = (id, priority) =>
		gate.acquire(undefined, { priority }).then(
			(rel) => {
				order.push(id);
				release = rel;
			},
			(err) => order.push(`${id}: ${err.code}`),
		);
	const waiters = [wait("unmarked-1"), wait("unmarked-2")];
	waiters.push(wait("executor-1", "executor"));
	waiters.push(wait("unmarked-3"));
	waiters.push(wait("chat-1", "interactive"));
	waiters.push(wait("executor-2", "executor"));
	await new Promise((resolve) => setImmediate(resolve));
	assert.deepEqual(order.sort(), [
		"executor-2: queue_full",
		"unmarked-1: queue_full",
		"unmarked-2: queue_full",
		"unmarked-3: queue_full",
	]);
	assert.equal(gate.stats().queued, 2);
	assert.equal(gate.stats().total429, 4);

	order.length = 0;
	for (let i = 0; i < 2; i += 1) {
		release();
		await new Promise((resolve) => setImmediate(resolve));
	}
	await Promise.all(waiters);
	release();
	assert.deepEqual(order, ["chat-1", "executor-1"]);
	assert.equal(gate.stats().inFlight, 0);
});

test("starts stay within maxStartsPerSecond while slots are free", async () => {
	const gate = new ConcurrencyGate({ maxConcurrent: 24, maxStartsPerSecond: 5 });
	const startedAt = performance.now();
	const starts = await Promise.all(
		Array.from({ length: 7 }, () =>
			gate.acquire().then((release) => {
				release();
				return performance.now() - startedAt;
			}),
		),
	);
	assert.ok(starts[4] < 500, `fifth start waited ${starts[4]}ms`);
	assert.ok(starts[5] >= 990, `sixth start waited only ${starts[5]}ms`);
	assert.equal(gate.stats().total429, 0);
});

test("HTTP proxy reads the priority header and keeps it from the upstream", async () => {
	const seen = [];
	const held = [];
	const upstream = http.createServer((req, res) => {
		seen.push({ priority: req.headers["x-request-priority"], url: req.url });
		req.resume();
		held.push(() => res.end("{}"));
	});
	const upstreamUrl = await listen(upstream);
	const { server, gate } = createBoundlessGateServer({ upstreamUrl, maxConcurrent: 1 });
	const gateUrl = await listen(server);
	const until = async (ready) => {
		for (let i = 0; i < 200 && !ready(); i += 1) {
			await new Promise((resolve) => setTimeout(resolve, 5));
		}
		assert.ok(ready());
	};
	const send = (path, headers = {}) =>
		fetch(`${gateUrl}${path}`, { method: "POST", body: "{}", headers }).then((r) => r.text());

	try {
		const requests = [send("/holder")];
		await until(() => held.length === 1);
		requests.push(send("/background"));
		await until(() => gate.stats().queued === 1);
		requests.push(send("/chat", { "x-request-priority": "interactive" }));
		await until(() => gate.stats().queued === 2);
		for (let i = 0; i < 3; i += 1) {
			await until(() => held.length === i + 1);
			held[i]();
		}
		await Promise.all(requests);
		assert.deepEqual(seen, [
			{ priority: undefined, url: "/holder" },
			{ priority: undefined, url: "/chat" },
			{ priority: undefined, url: "/background" },
		]);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("with every slot taken, an executor gets the next free slot before planners queued first", async () => {
	const seen = [];
	const held = [];
	const upstream = http.createServer((req, res) => {
		seen.push(req.url);
		req.resume();
		held.push(() => res.end("{}"));
	});
	const upstreamUrl = await listen(upstream);
	const { server, gate } = createBoundlessGateServer({ upstreamUrl, maxConcurrent: 24 });
	const gateUrl = await listen(server);
	const until = async (ready) => {
		for (let i = 0; i < 200 && !ready(); i += 1) {
			await new Promise((resolve) => setTimeout(resolve, 5));
		}
		assert.ok(ready());
	};
	const send = (path, headers = {}) =>
		fetch(`${gateUrl}${path}`, { method: "POST", body: "{}", headers }).then((r) => r.text());

	try {
		const requests = Array.from({ length: 24 }, () => send("/holder"));
		await until(() => held.length === 24);
		for (let i = 1; i <= 3; i += 1) {
			requests.push(send(`/planner-${i}`));
			await until(() => gate.stats().queued === i);
		}
		requests.push(send("/executor", { "x-request-priority": "executor" }));
		await until(() => gate.stats().queued === 4);

		held[0]();
		await until(() => held.length === 25);
		const nextStarted = seen[24];

		for (let i = 1; i < 28; i += 1) {
			await until(() => held.length > i);
			held[i]();
		}
		await Promise.all(requests);
		assert.equal(nextStarted, "/executor");
		assert.deepEqual(seen.slice(25), ["/planner-1", "/planner-2", "/planner-3"]);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("a refused executor or chat request may retry after 1 second", async () => {
	const held = [];
	const upstream = http.createServer((req, res) => {
		req.resume();
		held.push(() => res.end("{}"));
	});
	const upstreamUrl = await listen(upstream);
	const { server } = createBoundlessGateServer({ upstreamUrl, maxConcurrent: 1, maxQueue: 0 });
	const gateUrl = await listen(server);
	const send = (headers = {}) => fetch(gateUrl, { method: "POST", body: "{}", headers });

	try {
		const holder = send();
		for (let i = 0; i < 200 && held.length < 1; i += 1) {
			await new Promise((resolve) => setTimeout(resolve, 5));
		}
		for (const priority of ["interactive", "executor"]) {
			const refused = await send({ "x-request-priority": priority });
			assert.equal(refused.status, 429);
			assert.equal(refused.headers.get("retry-after"), "1");
			await refused.text();
		}
		held[0]();
		await (await holder).text();
	} finally {
		server.closeAllConnections();
		await close(server);
		await close(upstream);
	}
});

test("AIMD reduces active limit by 10% on upstream 429 down to minConcurrent with cooldown", async () => {
	const events = [];
	const gate = new ConcurrencyGate({
		minConcurrent: 18,
		initialConcurrent: 24,
		maxConcurrent: 24,
		aimdCooldownMs: 50,
		onLimitChange: (dir, prev, next) => events.push([dir, prev, next]),
	});

	// First 429 drops 24 -> 22; immediate second 429 inside cooldown is ignored.
	gate.recordUpstream429();
	assert.equal(gate.currentLimit, 22);
	assert.equal(gate.stats().totalUpstream429, 1);
	gate.recordUpstream429();
	assert.equal(gate.currentLimit, 22);
	assert.equal(gate.stats().totalUpstream429, 2);

	// After cooldown, 22 -> 20 -> 18 (clamped at minConcurrent).
	await new Promise((r) => setTimeout(r, 60));
	gate.recordUpstream429();
	assert.equal(gate.currentLimit, 20);
	await new Promise((r) => setTimeout(r, 60));
	gate.recordUpstream429();
	assert.equal(gate.currentLimit, 18);
	await new Promise((r) => setTimeout(r, 60));
	gate.recordUpstream429();
	assert.equal(gate.currentLimit, 18);
	assert.deepEqual(events, [
		["decrease", 24, 22],
		["decrease", 22, 20],
		["decrease", 20, 18],
	]);
});

test("AIMD additively increases active limit under pressure up to maxConcurrent and wakes queued waiters", async () => {
	const gate = new ConcurrencyGate({
		minConcurrent: 2,
		initialConcurrent: 2,
		maxConcurrent: 4,
		aimdIncreaseAfter: 3,
		aimdIncreaseStep: 2,
		aimdCooldownMs: 0,
	});

	const r1 = await gate.acquire();
	const r2 = await gate.acquire();
	let woken = false;
	const waiter = gate.acquire().then((rel) => {
		woken = true;
		return rel;
	});
	assert.equal(gate.stats().queued, 1);

	// 2 clean okays under pressure -> still at 2; 3rd triggers +2 -> 4 and wakes waiter immediately.
	gate.recordOk({ hadPressure: true });
	gate.recordOk({ hadPressure: true });
	assert.equal(gate.currentLimit, 2);
	assert.equal(woken, false);

	gate.recordOk({ hadPressure: true });
	assert.equal(gate.currentLimit, 4);
	const r3 = await waiter;
	assert.equal(woken, true);
	assert.equal(gate.stats().inFlight, 3);

	// Further okays do not exceed maxConcurrent.
	for (let i = 0; i < 6; i += 1) {
		gate.recordOk({ hadPressure: true });
	}
	assert.equal(gate.currentLimit, 4);
	r1();
	r2();
	r3();
	assert.equal(gate.stats().inFlight, 0);
});

test("HTTP proxy feeds upstream 429 and 200 responses into AIMD concurrency limit", async () => {
	let statusToReturn = 429;
	const upstream = http.createServer((req, res) => {
		req.resume();
		res.writeHead(statusToReturn, { "content-type": "application/json" });
		res.end(JSON.stringify({ status: statusToReturn }));
	});
	const upstreamUrl = await listen(upstream);
	const { server } = createBoundlessGateServer({
		upstreamUrl,
		minConcurrent: 2,
		initialConcurrent: 4,
		maxConcurrent: 6,
		aimdIncreaseAfter: 2,
		aimdIncreaseStep: 2,
		aimdCooldownMs: 0,
	});
	const gateUrl = await listen(server);

	try {
		const r429 = await fetch(`${gateUrl}/v1/chat/completions`, { method: "POST", body: "{}" });
		assert.equal(r429.status, 429);
		await r429.text();

		const h1 = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(h1.currentLimit, 3);
		assert.equal(h1.totalUpstream429, 1);
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("AIMD backs off probe threshold exponentially on consecutive failed probes and resets when a probe holds clean", () => {
	const gate = new ConcurrencyGate({
		minConcurrent: 24,
		initialConcurrent: 24,
		maxConcurrent: 64,
		aimdIncreaseAfter: 20,
		aimdMaxIncreaseAfter: 640,
		aimdIncreaseStep: 2,
		aimdCooldownMs: 0,
	});

	// Consecutive failed probes at 24 -> 25 (+1 above high-limit threshold) double threshold: 20 -> 40 -> 80 -> 160 -> 320 -> 640 (capped).
	for (const expectedThreshold of [20, 40, 80, 160, 320, 640]) {
		assert.equal(gate.stats().probeThreshold, expectedThreshold);
		for (let i = 0; i < expectedThreshold - 1; i += 1) {
			gate.recordOk({ hadPressure: true });
		}
		assert.equal(gate.currentLimit, 24);
		gate.recordOk({ hadPressure: true });
		assert.equal(gate.currentLimit, 25);

		// Burst of 3 upstream 429s from the failed probe only doubles threshold once.
		gate.recordUpstream429();
		gate.recordUpstream429();
		gate.recordUpstream429();
		assert.equal(gate.currentLimit, 24);
	}
	assert.equal(gate.stats().probeThreshold, 640);

	// Now a probe at 640 holds clean for another 640 okays -> threshold resets to 20 and advances 25 -> 26.
	for (let i = 0; i < 640; i += 1) {
		gate.recordOk({ hadPressure: true });
	}
	assert.equal(gate.currentLimit, 25);
	for (let i = 0; i < 640; i += 1) {
		gate.recordOk({ hadPressure: true });
	}
	assert.equal(gate.currentLimit, 26);
	assert.equal(gate.stats().probeThreshold, 20);
});

test("AIMD uses +2 below 18, +1 at 18+, and keeps probe backoff across 24 -> 22 -> 23 -> 24 ceiling cycles", () => {
	const gate = new ConcurrencyGate({
		minConcurrent: 3,
		initialConcurrent: 14,
		maxConcurrent: 24,
		aimdIncreaseAfter: 20,
		aimdMaxIncreaseAfter: 640,
		aimdCooldownMs: 0,
	});

	// Below 18: ramps by +2 (14 -> 16 -> 18).
	for (const expected of [16, 18]) {
		for (let i = 0; i < 20; i += 1) {
			gate.recordOk({ hadPressure: true });
		}
		assert.equal(gate.currentLimit, expected);
	}

	// At and above 18: ramps by +1 (18 -> 19 -> 20 -> 21 -> 22 -> 23 -> 24).
	for (const expected of [19, 20, 21, 22, 23, 24]) {
		for (let i = 0; i < 20; i += 1) {
			gate.recordOk({ hadPressure: true });
		}
		assert.equal(gate.currentLimit, expected);
	}

	// Repeated 429s at 24 drop gently to 22 and exponentially back off probe threshold
	// without resetting at intermediate 22 -> 23 -> 24 recovery steps.
	for (const expectedThreshold of [40, 80, 160, 320, 640]) {
		gate.recordUpstream429();
		assert.equal(gate.currentLimit, 22);
		assert.equal(gate.stats().probeThreshold, expectedThreshold);

		for (let i = 0; i < expectedThreshold; i += 1) {
			gate.recordOk({ hadPressure: true });
		}
		assert.equal(gate.currentLimit, 23);
		assert.equal(gate.stats().probeThreshold, expectedThreshold);

		for (let i = 0; i < expectedThreshold; i += 1) {
			gate.recordOk({ hadPressure: true });
		}
		assert.equal(gate.currentLimit, 24);
		assert.equal(gate.stats().probeThreshold, expectedThreshold);
	}
});

test("interactive traffic is capped at maxInteractiveConcurrent when non-interactive requests are queued", async () => {
	const gate = new ConcurrencyGate({
		maxConcurrent: 4,
		maxInteractiveConcurrent: 2,
		queueTimeoutMs: 5000,
	});
	assert.equal(gate.stats().maxInteractiveConcurrent, 2);

	// Fill all 4 slots: 2 interactive + 2 background.
	const rInt1 = await gate.acquire(undefined, { priority: "interactive" });
	const rInt2 = await gate.acquire(undefined, { priority: "interactive" });
	const rBg1 = await gate.acquire();
	const rBg2 = await gate.acquire();
	assert.equal(gate.stats().inFlight, 4);
	assert.equal(gate.stats().interactiveInFlight, 2);

	// Queue interactive, background, and executor requests while full.
	const order = [];
	const releases = [];
	const wait = (id, priority) =>
		gate.acquire(undefined, { priority }).then((rel) => {
			order.push(id);
			releases.push(rel);
		});

	const waiters = [
		wait("chat-3", "interactive"),
		wait("bg-3"),
		wait("exec-1", "executor"),
		wait("chat-4", "interactive"),
	];
	assert.equal(gate.stats().queuedInteractive, 2);
	assert.equal(gate.stats().queuedExecutor, 1);

	// Releasing a background slot leaves interactiveInFlight == 2 (at cap), so executor runs before chat-3.
	rBg1();
	await new Promise((resolve) => setImmediate(resolve));
	assert.deepEqual(order, ["exec-1"]);
	assert.equal(gate.stats().interactiveInFlight, 2);

	// Releasing the second background slot still has interactiveInFlight == 2, so bg-3 runs before chat-3.
	rBg2();
	await new Promise((resolve) => setImmediate(resolve));
	assert.deepEqual(order, ["exec-1", "bg-3"]);
	assert.equal(gate.stats().interactiveInFlight, 2);

	// Releasing an interactive slot drops interactiveInFlight to 1 (< 2), so chat-3 runs.
	rInt1();
	await new Promise((resolve) => setImmediate(resolve));
	assert.deepEqual(order, ["exec-1", "bg-3", "chat-3"]);
	assert.equal(gate.stats().interactiveInFlight, 2);

	// Releasing the executor slot while only interactive remains queued lets chat-4 run (work-conserving).
	releases[0]();
	await new Promise((resolve) => setImmediate(resolve));
	assert.deepEqual(order, ["exec-1", "bg-3", "chat-3", "chat-4"]);
	assert.equal(gate.stats().interactiveInFlight, 3);

	await Promise.all(waiters);
	rInt2();
	for (const rel of releases.slice(1)) {
		rel();
	}
	assert.equal(gate.stats().inFlight, 0);
	assert.equal(gate.stats().interactiveInFlight, 0);
});

test("interactive traffic bursts above maxInteractiveConcurrent up to currentLimit when no non-interactive work is queued", async () => {
	const gate = new ConcurrencyGate({
		maxConcurrent: 24,
		maxInteractiveConcurrent: 6,
		queueTimeoutMs: 5000,
	});
	const releases = [];
	for (let i = 0; i < 24; i += 1) {
		releases.push(await gate.acquire(undefined, { priority: "interactive" }));
	}
	assert.equal(gate.stats().inFlight, 24);
	assert.equal(gate.stats().interactiveInFlight, 24);
	assert.equal(gate.stats().maxInteractiveConcurrent, 6);
	assert.equal(gate.stats().queued, 0);

	// Queue 2 more interactive requests; releasing slots lets them proceed even though interactiveInFlight > 6.
	const woken = [];
	const w1 = gate.acquire(undefined, { priority: "interactive" }).then((rel) => {
		woken.push(1);
		return rel;
	});
	const w2 = gate.acquire(undefined, { priority: "interactive" }).then((rel) => {
		woken.push(2);
		return rel;
	});
	releases[0]();
	releases[1]();
	const extra = await Promise.all([w1, w2]);
	assert.deepEqual(woken, [1, 2]);
	assert.equal(gate.stats().interactiveInFlight, 24);

	for (const rel of releases.slice(2)) {
		rel();
	}
	for (const rel of extra) {
		rel();
	}
	assert.equal(gate.stats().inFlight, 0);
	assert.equal(gate.stats().interactiveInFlight, 0);
});

test("default aimdMaxIncreaseAfter caps probe threshold backoff at 160", () => {
	const gate = new ConcurrencyGate({
		minConcurrent: 24,
		initialConcurrent: 24,
		maxConcurrent: 64,
		aimdCooldownMs: 0,
	});
	assert.equal(gate.aimdMaxIncreaseAfter, 160);

	for (const expectedThreshold of [20, 40, 80, 160, 160]) {
		assert.equal(gate.stats().probeThreshold, expectedThreshold);
		for (let i = 0; i < expectedThreshold; i += 1) {
			gate.recordOk({ hadPressure: true });
		}
		assert.equal(gate.currentLimit, 25);
		gate.recordUpstream429();
		assert.equal(gate.currentLimit, 24);
	}
	assert.equal(gate.stats().probeThreshold, 160);
});

test("AIMD supports custom decrease factor and max increase threshold and tracks repeat 429s separately", async () => {
	const gate = new ConcurrencyGate({
		minConcurrent: 12,
		initialConcurrent: 24,
		maxConcurrent: 24,
		aimdMaxIncreaseAfter: 40,
		aimdDecreaseFactor: 0.96,
		aimdCooldownMs: 0,
	});
	gate.recordUpstream429();
	assert.equal(gate.currentLimit, 23);
	gate.recordOk({ hadPressure: true });
	assert.equal(gate.stats().totalRepeat429, 0);

	const upstream = http.createServer((_req, res) => {
		res.writeHead(200, { "content-type": "application/json" });
		setTimeout(() => res.end("{}"), 250);
	});
	const upstreamUrl = await listen(upstream);
	const { server } = createBoundlessGateServer({
		upstreamUrl,
		maxConcurrent: 1,
		queueTimeoutMs: 40,
		maxQueue: 1,
	});
	const gateUrl = await listen(server);
	try {
		const holder = fetch(`${gateUrl}/v1/chat/completions`, { method: "POST", body: "a" });
		await new Promise((r) => setTimeout(r, 10));
		const first = await fetch(`${gateUrl}/v1/chat/completions`, { method: "POST", body: "b" });
		assert.equal(first.status, 429);
		const repeat = await fetch(`${gateUrl}/v1/chat/completions`, { method: "POST", body: "b" });
		assert.equal(repeat.status, 429);
		const health = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(health.total429, 2);
		assert.equal(health.totalRepeat429, 1);
		await holder;
	} finally {
		await close(server);
		await close(upstream);
	}
});

test("relay mode forwards cleanly to primaryUrl preserving headers, priority, SSE, and 429 pass-through", async () => {
	const primarySeen = [];
	let fallbackCalls = 0;
	let primaryMode = "sse";

	const primary = http.createServer((req, res) => {
		if (req.url === "/healthz") {
			res.writeHead(200, { "content-type": "application/json" });
			res.end(JSON.stringify({ ok: true }));
			return;
		}
		let body = "";
		req.on("data", (chunk) => {
			body += chunk;
		});
		req.on("end", () => {
			primarySeen.push({
				url: req.url,
				auth: req.headers.authorization,
				priority: req.headers["x-request-priority"],
				body,
			});
			if (primaryMode === "429") {
				res.writeHead(429, {
					"content-type": "application/json",
					"retry-after": "15",
				});
				res.end(JSON.stringify({ error: { code: "queue_full" } }));
				return;
			}
			res.writeHead(200, {
				"content-type": "text/event-stream",
				"cache-control": "no-cache",
				"x-upstream-tag": "central-primary",
			});
			res.write(`data: ${JSON.stringify({ via: "primary", body })}\n\n`);
			res.end("data: [DONE]\n\n");
		});
	});

	const fallbackUpstream = http.createServer((req, res) => {
		fallbackCalls += 1;
		req.resume();
		res.writeHead(200, { "content-type": "application/json" });
		res.end(JSON.stringify({ via: "fallback" }));
	});

	const primaryUrl = await listen(primary);
	const upstreamUrl = await listen(fallbackUpstream);
	const { server } = createBoundlessGateServer({
		upstreamUrl,
		primaryUrl: `${primaryUrl}/v1`,
		primaryConnectTimeoutMs: 500,
		primaryBreakerMs: 500,
		minConcurrent: 2,
		initialConcurrent: 4,
		maxConcurrent: 8,
	});
	const gateUrl = await listen(server);

	try {
		const res = await fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			headers: {
				authorization: "Bearer test-key",
				"x-request-priority": "interactive",
				"content-type": "application/json",
			},
			body: JSON.stringify({ prompt: "hello" }),
		});
		assert.equal(res.status, 200);
		assert.equal(res.headers.get("x-upstream-tag"), "central-primary");
		const text = await res.text();
		assert.match(text, /"via":"primary"/);
		assert.match(text, /data: \[DONE\]/);

		// Central 429 must pass straight through without failing over to local upstream.
		primaryMode = "429";
		const res429 = await fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
		});
		assert.equal(res429.status, 429);
		assert.equal(res429.headers.get("retry-after"), "15");
		await res429.text();

		assert.equal(fallbackCalls, 0);
		assert.equal(primarySeen.length, 2);
		assert.equal(primarySeen[0].auth, "Bearer test-key");
		assert.equal(primarySeen[0].priority, "interactive");

		const health = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(health.ok, true);
		assert.equal(health.primaryUrl, primaryUrl);
		assert.equal(health.primaryHealthy, true);
		assert.equal(health.totalPrimaryFailovers, 0);
	} finally {
		await close(server);
		await close(primary);
		await close(fallbackUpstream);
	}
});

test("relay mode trips circuit breaker on ECONNREFUSED and 502 and fails over with zero dropped requests", async () => {
	const stateEvents = [];
	const fallbackSeen = [];

	const fallbackUpstream = http.createServer((req, res) => {
		fallbackSeen.push({
			url: req.url,
			priority: req.headers["x-request-priority"],
		});
		req.resume();
		res.writeHead(200, { "content-type": "application/json" });
		res.end(JSON.stringify({ via: "local-fallback" }));
	});
	const upstreamUrl = await listen(fallbackUpstream);

	// 1) Primary port refuses connections (ECONNREFUSED).
	const closedPrimary = http.createServer();
	const deadPrimaryUrl = await listen(closedPrimary);
	await close(closedPrimary);

	const { server: serverRefused } = createBoundlessGateServer({
		upstreamUrl,
		primaryUrl: deadPrimaryUrl,
		primaryConnectTimeoutMs: 500,
		primaryBreakerMs: 5000,
		minConcurrent: 2,
		initialConcurrent: 4,
		maxConcurrent: 8,
		onPrimaryStateChange: (state, reason) => stateEvents.push({ state, reason }),
	});
	const refusedGateUrl = await listen(serverRefused);

	try {
		const r1 = await fetch(`${refusedGateUrl}/v1/chat/completions`, {
			method: "POST",
			headers: { "x-request-priority": "executor" },
			body: "{}",
		});
		assert.equal(r1.status, 200);
		assert.deepEqual(await r1.json(), { via: "local-fallback" });

		// Second request inside breaker window goes directly to local fallback.
		const r2 = await fetch(`${refusedGateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
		});
		assert.equal(r2.status, 200);
		assert.deepEqual(await r2.json(), { via: "local-fallback" });

		const h = await fetch(`${refusedGateUrl}/healthz`).then((r) => r.json());
		assert.equal(h.primaryUrl, deadPrimaryUrl);
		assert.equal(h.primaryHealthy, false);
		assert.equal(h.totalPrimaryFailovers, 2);
		assert.equal(h.totalOk, 2);
		assert.equal(fallbackSeen.length, 2);
		// Priority header must still be stripped when talking to local upstream.
		assert.equal(fallbackSeen[0].priority, undefined);
		assert.equal(stateEvents.length, 1);
		assert.equal(stateEvents[0].state, "unhealthy");
	} finally {
		await close(serverRefused);
	}

	// 2) Primary returns 502 Bad Gateway (e.g. reverse proxy when central gate dies).
	let primaryAttempts = 0;
	const badGatewayPrimary = http.createServer((req, res) => {
		primaryAttempts += 1;
		req.resume();
		res.writeHead(502, { "content-type": "text/plain" });
		res.end("bad gateway");
	});
	const badGatewayUrl = await listen(badGatewayPrimary);
	const { server: server502 } = createBoundlessGateServer({
		upstreamUrl,
		primaryUrl: badGatewayUrl,
		primaryConnectTimeoutMs: 500,
		primaryBreakerMs: 5000,
		minConcurrent: 2,
		initialConcurrent: 4,
		maxConcurrent: 8,
	});
	const gate502Url = await listen(server502);

	try {
		const r1 = await fetch(`${gate502Url}/v1/chat/completions`, { method: "POST", body: "{}" });
		assert.equal(r1.status, 200);
		assert.deepEqual(await r1.json(), { via: "local-fallback" });

		const r2 = await fetch(`${gate502Url}/v1/chat/completions`, { method: "POST", body: "{}" });
		assert.equal(r2.status, 200);
		assert.deepEqual(await r2.json(), { via: "local-fallback" });

		// Only the first request hit primary; the second bypassed it while breaker was open.
		assert.equal(primaryAttempts, 1);
		const h = await fetch(`${gate502Url}/healthz`).then((r) => r.json());
		assert.equal(h.primaryHealthy, false);
		assert.equal(h.totalPrimaryFailovers, 2);
	} finally {
		await close(server502);
		await close(badGatewayPrimary);
		await close(fallbackUpstream);
	}
});

test("relay mode trips circuit breaker on primary connect timeout and fails over cleanly", async () => {
	const fallbackUpstream = http.createServer((req, res) => {
		req.resume();
		res.writeHead(200, { "content-type": "application/json" });
		res.end(JSON.stringify({ via: "local-after-timeout" }));
	});
	const upstreamUrl = await listen(fallbackUpstream);

	// Accept TCP sockets but never answer TLS ClientHello so secureConnect times out.
	const sockets = new Set();
	const hangingTlsServer = net.createServer((socket) => {
		sockets.add(socket);
		socket.once("close", () => sockets.delete(socket));
	});
	const hangingPort = await new Promise((resolve, reject) => {
		hangingTlsServer.once("error", reject);
		hangingTlsServer.listen(0, "127.0.0.1", () => resolve(hangingTlsServer.address().port));
	});

	const { server } = createBoundlessGateServer({
		upstreamUrl,
		primaryUrl: `https://127.0.0.1:${hangingPort}`,
		primaryConnectTimeoutMs: 120,
		primaryBreakerMs: 5000,
		minConcurrent: 2,
		initialConcurrent: 4,
		maxConcurrent: 8,
	});
	const gateUrl = await listen(server);

	try {
		const startedAt = performance.now();
		const res = await fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
		});
		const elapsedMs = performance.now() - startedAt;
		assert.equal(res.status, 200);
		assert.deepEqual(await res.json(), { via: "local-after-timeout" });
		assert.ok(elapsedMs < 2000, `failover took too long: ${elapsedMs}ms`);

		const h = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(h.primaryHealthy, false);
		assert.equal(h.totalPrimaryFailovers, 1);
	} finally {
		for (const socket of sockets) {
			socket.destroy();
		}
		await close(server);
		await new Promise((resolve) => hangingTlsServer.close(() => resolve()));
		await close(fallbackUpstream);
	}
});

test("relay mode automatically probes primary /healthz after breaker window and returns to primary", async () => {
	let primaryHealthyFlag = false;
	let primaryReqCount = 0;
	let primaryHealthChecks = 0;
	let fallbackReqCount = 0;
	const stateEvents = [];

	const primary = http.createServer((req, res) => {
		if (req.url === "/healthz") {
			primaryHealthChecks += 1;
			res.writeHead(primaryHealthyFlag ? 200 : 503, { "content-type": "application/json" });
			res.end(JSON.stringify({ ok: primaryHealthyFlag }));
			return;
		}
		req.resume();
		if (!primaryHealthyFlag) {
			res.writeHead(503, { "content-type": "text/plain" });
			res.end("service unavailable");
			return;
		}
		primaryReqCount += 1;
		res.writeHead(200, { "content-type": "application/json" });
		res.end(JSON.stringify({ via: "primary-recovered" }));
	});

	const fallbackUpstream = http.createServer((req, res) => {
		fallbackReqCount += 1;
		req.resume();
		res.writeHead(200, { "content-type": "application/json" });
		res.end(JSON.stringify({ via: "fallback" }));
	});

	const primaryUrl = await listen(primary);
	const upstreamUrl = await listen(fallbackUpstream);
	const { server } = createBoundlessGateServer({
		upstreamUrl,
		primaryUrl,
		primaryConnectTimeoutMs: 500,
		primaryBreakerMs: 120,
		minConcurrent: 2,
		initialConcurrent: 4,
		maxConcurrent: 8,
		onPrimaryStateChange: (state, reason) => stateEvents.push({ state, reason }),
	});
	const gateUrl = await listen(server);

	try {
		// 1) Primary returns 503 -> trips breaker, fails over to local upstream.
		const r1 = await fetch(`${gateUrl}/v1/chat/completions`, { method: "POST", body: "{}" });
		assert.equal(r1.status, 200);
		assert.deepEqual(await r1.json(), { via: "fallback" });
		assert.equal(fallbackReqCount, 1);

		const hDown = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(hDown.primaryHealthy, false);
		assert.equal(hDown.totalPrimaryFailovers, 1);

		// 2) Bring primary back online and wait for breaker window + probe recovery.
		primaryHealthyFlag = true;
		for (let i = 0; i < 60; i += 1) {
			const h = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
			if (h.primaryHealthy === true) {
				break;
			}
			await new Promise((r) => setTimeout(r, 20));
		}

		const hUp = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(hUp.primaryHealthy, true);
		assert.ok(primaryHealthChecks >= 1);

		// 3) Next request routes back to primary seamlessly.
		const r2 = await fetch(`${gateUrl}/v1/chat/completions`, { method: "POST", body: "{}" });
		assert.equal(r2.status, 200);
		assert.deepEqual(await r2.json(), { via: "primary-recovered" });
		assert.equal(primaryReqCount, 1);
		assert.equal(fallbackReqCount, 1);

		const hFinal = await fetch(`${gateUrl}/healthz`).then((r) => r.json());
		assert.equal(hFinal.totalPrimaryFailovers, 1);
		assert.deepEqual(
			stateEvents.map((e) => e.state),
			["unhealthy", "healthy"],
		);
	} finally {
		await close(server);
		await close(primary);
		await close(fallbackUpstream);
	}
});
