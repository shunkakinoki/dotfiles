import assert from "node:assert/strict";
import http from "node:http";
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

test("ConcurrencyGate enforces exact cap of 24 and strict FIFO wakeup", async () => {
	const defaults = new ConcurrencyGate();
	assert.equal(defaults.maxConcurrent, 24);
	assert.equal(defaults.queueTimeoutMs, 20000);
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
		while (releaseQueue.length > 0) {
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

test("HTTP proxy returns 429 with Retry-After: 1 on queue timeout and queue overflow", async () => {
	const openResponses = [];
	const upstream = http.createServer((_req, res) => {
		res.writeHead(200, { "content-type": "text/event-stream" });
		res.write("data: hold\n\n");
		openResponses.push(res);
	});

	const upstreamUrl = await listen(upstream);
	const { server } = createBoundlessGateServer({
		upstreamUrl,
		maxConcurrent: 1,
		queueTimeoutMs: 80,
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

		// 1st waiter fills the queue (maxQueue=1) and times out at 80ms;
		// 2nd waiter immediately gets 429 queue_full.
		const queuedPromise = fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
		});
		await new Promise((r) => setTimeout(r, 10));
		const overflowRes = await fetch(`${gateUrl}/v1/chat/completions`, {
			method: "POST",
			body: "{}",
		});
		assert.equal(overflowRes.status, 429);
		assert.equal(overflowRes.headers.get("retry-after"), "1");
		const overflowBody = await overflowRes.json();
		assert.equal(overflowBody.error.code, "queue_full");

		const timedOutRes = await queuedPromise;
		assert.equal(timedOutRes.status, 429);
		assert.equal(timedOutRes.headers.get("retry-after"), "1");
		const timedOutBody = await timedOutRes.json();
		assert.equal(timedOutBody.error.code, "queue_timeout");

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

test("interactive waiters start before background waiters, in order", async () => {
	const gate = new ConcurrencyGate({ maxConcurrent: 1, queueTimeoutMs: 5000 });
	let release = await gate.acquire();
	const order = [];
	const wait = (id, interactive) =>
		gate.acquire(undefined, { interactive }).then((rel) => {
			order.push(id);
			release = rel;
		});
	const waiters = [
		wait("background-1", false),
		wait("chat-1", true),
		wait("background-2", false),
		wait("chat-2", true),
	];
	assert.equal(gate.stats().queuedInteractive, 2);

	for (let i = 0; i < waiters.length; i += 1) {
		release();
		await new Promise((resolve) => setImmediate(resolve));
	}
	await Promise.all(waiters);
	release();
	assert.deepEqual(order, ["chat-1", "chat-2", "background-1", "background-2"]);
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
