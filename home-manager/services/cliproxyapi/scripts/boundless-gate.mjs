import http from "node:http";
import https from "node:https";
import { pathToFileURL } from "node:url";

class GateRejectedError extends Error {
	constructor(code, message) {
		super(message);
		this.name = "GateRejectedError";
		this.code = code;
	}
}

class ClientAbortedError extends Error {
	constructor() {
		super("Client aborted while waiting for concurrency slot");
		this.name = "ClientAbortedError";
		this.code = "client_aborted";
	}
}

const RATE_WINDOW_MS = 1000;
const PRIORITY_HEADER = "x-request-priority";
const PRIORITIES = ["interactive", "executor"];
const BACKGROUND_RANK = PRIORITIES.length;
// fx caps Retry-After at 30 s, and a longer wait can outlast a client's whole
// retry budget.
const BACKGROUND_RETRY_AFTER_SECONDS = 15;
// 402 is the only status after which CLIProxyAPI leaves a provider out for the
// rest of the request. After a 429 it can send the request back here, to wait
// again at the end of its class.
const QUEUE_TIMEOUT_STATUS = 402;

function rankOf(priority) {
	const rank = PRIORITIES.indexOf(priority);
	return rank === -1 ? BACKGROUND_RANK : rank;
}

export class ConcurrencyGate {
	constructor({
		maxConcurrent = 24,
		maxStartsPerSecond = Number.POSITIVE_INFINITY,
		queueTimeoutMs = 80000,
		maxQueue = 300,
	} = {}) {
		if (!Number.isInteger(maxConcurrent) || maxConcurrent < 1) {
			throw new RangeError("maxConcurrent must be a positive integer");
		}
		if (!(maxStartsPerSecond >= 1)) {
			throw new RangeError("maxStartsPerSecond must be at least 1");
		}
		if (!Number.isFinite(queueTimeoutMs) || queueTimeoutMs < 0) {
			throw new RangeError("queueTimeoutMs must be a non-negative number");
		}
		if (!Number.isInteger(maxQueue) || maxQueue < 0) {
			throw new RangeError("maxQueue must be a non-negative integer");
		}

		this.maxConcurrent = maxConcurrent;
		this.maxStartsPerSecond = maxStartsPerSecond;
		this.queueTimeoutMs = queueTimeoutMs;
		this.maxQueue = maxQueue;
		this.inFlight = 0;
		this.queue = [];
		this.recentStarts = [];
		this.rateTimer = null;
		this.totalOk = 0;
		this.totalQueued = 0;
		this.total429 = 0;
	}

	_makeRelease() {
		let released = false;
		return () => {
			if (released) {
				return;
			}
			released = true;

			this.inFlight -= 1;
			this._drain();
		};
	}

	_msUntilNextStart() {
		if (this.maxStartsPerSecond === Number.POSITIVE_INFINITY) {
			return 0;
		}
		const now = performance.now();
		while (
			this.recentStarts.length > 0 &&
			now - this.recentStarts[0] >= RATE_WINDOW_MS
		) {
			this.recentStarts.shift();
		}
		if (this.recentStarts.length < this.maxStartsPerSecond) {
			return 0;
		}
		return Math.ceil(this.recentStarts[0] + RATE_WINDOW_MS - now);
	}

	_start() {
		this.inFlight += 1;
		if (this.maxStartsPerSecond !== Number.POSITIVE_INFINITY) {
			this.recentStarts.push(performance.now());
		}
		return this._makeRelease();
	}

	_drain() {
		while (this.queue.length > 0 && this.inFlight < this.maxConcurrent) {
			const waitMs = this._msUntilNextStart();
			if (waitMs > 0) {
				this.rateTimer ??= setTimeout(() => {
					this.rateTimer = null;
					this._drain();
				}, waitMs);
				return;
			}
			const next = this.queue.shift();
			clearTimeout(next.timer);
			if (next.signal && next.onAbort) {
				next.signal.removeEventListener("abort", next.onAbort);
			}
			if (next.signal?.aborted) {
				next.reject(new ClientAbortedError());
				continue;
			}
			next.resolve(this._start());
		}
	}

	_enqueue(entry) {
		const firstLower = this.queue.findIndex((queued) => queued.rank > entry.rank);
		this.queue.splice(firstLower === -1 ? this.queue.length : firstLower, 0, entry);
	}

	_queueFullError() {
		return new GateRejectedError(
			"queue_full",
			`Boundless concurrency gate queue is full (${this.maxQueue} queued, ${this.maxConcurrent} in-flight)`,
		);
	}

	acquire(signal, { priority } = {}) {
		const rank = rankOf(priority);
		if (signal?.aborted) {
			return Promise.reject(new ClientAbortedError());
		}

		if (
			this.queue.length === 0 &&
			this.inFlight < this.maxConcurrent &&
			this._msUntilNextStart() === 0
		) {
			return Promise.resolve(this._start());
		}

		if (this.queue.length >= this.maxQueue) {
			const last = this.queue.at(-1);
			if (!last || last.rank <= rank) {
				this.total429 += 1;
				return Promise.reject(this._queueFullError());
			}
			last.refuse(this._queueFullError());
		}

		this.totalQueued += 1;

		return new Promise((resolve, reject) => {
			const entry = {
				rank,
				resolve,
				reject,
				refuse: null,
				signal,
				timer: null,
				onAbort: null,
			};

			const removeEntry = () => {
				const idx = this.queue.indexOf(entry);
				if (idx !== -1) {
					this.queue.splice(idx, 1);
				}
			};

			entry.refuse = (error) => {
				clearTimeout(entry.timer);
				removeEntry();
				if (signal && entry.onAbort) {
					signal.removeEventListener("abort", entry.onAbort);
				}
				this.total429 += 1;
				reject(error);
			};

			entry.timer = setTimeout(() => {
				entry.refuse(
					new GateRejectedError(
						"queue_timeout",
						`Timed out after ${this.queueTimeoutMs}ms waiting for a Boundless concurrency slot (${this.maxConcurrent} in-flight)`,
					),
				);
			}, this.queueTimeoutMs);

			if (signal) {
				entry.onAbort = () => {
					clearTimeout(entry.timer);
					removeEntry();
					reject(new ClientAbortedError());
				};
				signal.addEventListener("abort", entry.onAbort, { once: true });
			}

			this._enqueue(entry);
			this._drain();
		});
	}

	recordOk() {
		this.totalOk += 1;
	}

	stats() {
		return {
			ok: true,
			inFlight: this.inFlight,
			queued: this.queue.length,
			maxConcurrent: this.maxConcurrent,
			queuedInteractive: this.queue.filter((entry) => entry.rank === rankOf("interactive"))
				.length,
			queuedExecutor: this.queue.filter((entry) => entry.rank === rankOf("executor")).length,
			totalOk: this.totalOk,
			totalQueued: this.totalQueued,
			total429: this.total429,
		};
	}
}

function parseIntEnv(name, fallback) {
	const raw = process.env[name];
	if (raw === undefined || raw === "") {
		return fallback;
	}
	const parsed = Number.parseInt(raw, 10);
	if (!Number.isFinite(parsed)) {
		throw new RangeError(`Invalid integer for ${name}: ${raw}`);
	}
	return parsed;
}

function writeJson(res, statusCode, body, extraHeaders = {}) {
	if (res.headersSent || res.writableEnded) {
		return;
	}
	const payload = JSON.stringify(body);
	res.writeHead(statusCode, {
		"content-type": "application/json",
		"content-length": Buffer.byteLength(payload),
		...extraHeaders,
	});
	res.end(payload);
}

export function createBoundlessGateServer({
	upstreamUrl = "https://api.inference.boundless.network",
	maxConcurrent = 24,
	maxStartsPerSecond,
	queueTimeoutMs = 80000,
	maxQueue = 300,
	upstreamTimeoutMs = 300000,
} = {}) {
	const upstreamOrigin = new URL(upstreamUrl);
	const isHttps = upstreamOrigin.protocol === "https:";
	const transport = isHttps ? https : http;
	const agent = new transport.Agent({
		keepAlive: true,
		maxSockets: Math.max(maxConcurrent * 2, 64),
	});
	const gate = new ConcurrencyGate({
		maxConcurrent,
		maxStartsPerSecond,
		queueTimeoutMs,
		maxQueue,
	});

	const server = http.createServer(async (req, res) => {
		const reqUrl = req.url || "/";

		if (req.method === "GET" && (reqUrl === "/healthz" || reqUrl.startsWith("/healthz?"))) {
			writeJson(res, 200, gate.stats());
			return;
		}

		const abortController = new AbortController();
		const onClientAbort = () => {
			if (!abortController.signal.aborted) {
				abortController.abort();
			}
		};
		req.once("aborted", onClientAbort);
		res.once("close", () => {
			if (!res.writableEnded) {
				onClientAbort();
			}
		});

		const priority = req.headers[PRIORITY_HEADER];
		let release;
		try {
			release = await gate.acquire(abortController.signal, { priority });
		} catch (err) {
			if (err instanceof ClientAbortedError) {
				return;
			}
			if (err instanceof GateRejectedError) {
				writeJson(
					res,
					err.code === "queue_timeout" ? QUEUE_TIMEOUT_STATUS : 429,
					{
						error: {
							message: err.message,
							type: "rate_limit_error",
							code: err.code,
						},
					},
					{
						"retry-after": String(
							rankOf(priority) === BACKGROUND_RANK ? BACKGROUND_RETRY_AFTER_SECONDS : 1,
						),
					},
				);
				return;
			}
			writeJson(res, 500, {
				error: {
					message: err instanceof Error ? err.message : "Internal gate error",
					type: "server_error",
				},
			});
			return;
		}

		const targetUrl = new URL(reqUrl, upstreamOrigin);
		const headers = { ...req.headers };
		delete headers.connection;
		delete headers["keep-alive"];
		delete headers["proxy-connection"];
		delete headers[PRIORITY_HEADER];
		headers.host = targetUrl.host;

		const upstreamReq = transport.request(
			targetUrl,
			{
				method: req.method,
				headers,
				agent,
			},
			(upstreamRes) => {
				const statusCode = upstreamRes.statusCode ?? 502;
				let counted = false;
				const finishSuccess = () => {
					if (!counted && statusCode >= 200 && statusCode < 400) {
						counted = true;
						gate.recordOk();
					}
					release();
				};

				const resHeaders = { ...upstreamRes.headers };
				delete resHeaders.connection;
				delete resHeaders["keep-alive"];
				res.writeHead(statusCode, resHeaders);
				res.flushHeaders();

				upstreamRes.once("end", finishSuccess);
				upstreamRes.once("close", release);
				upstreamRes.once("error", (err) => {
					release();
					if (!res.writableEnded) {
						res.destroy(err);
					}
				});

				upstreamRes.pipe(res);
			},
		);

		upstreamReq.setTimeout(upstreamTimeoutMs, () => {
			upstreamReq.destroy(new Error("Upstream request timed out"));
		});

		const onAbortAfterAcquire = () => {
			upstreamReq.destroy();
			release();
		};

		if (abortController.signal.aborted) {
			onAbortAfterAcquire();
			return;
		}
		abortController.signal.addEventListener("abort", onAbortAfterAcquire, {
			once: true,
		});

		upstreamReq.once("error", (err) => {
			release();
			if (abortController.signal.aborted) {
				return;
			}
			if (!res.headersSent) {
				writeJson(res, 502, {
					error: {
						message: `Upstream request failed: ${err.message}`,
						type: "upstream_error",
					},
				});
			} else if (!res.writableEnded) {
				res.destroy(err);
			}
		});

		req.once("error", () => {
			upstreamReq.destroy();
			release();
		});

		req.pipe(upstreamReq);
	});

	server.on("close", () => {
		agent.destroy();
	});

	return { server, gate };
}

function main() {
	const host = process.env.BOUNDLESS_GATE_HOST || "127.0.0.1";
	const port = parseIntEnv("BOUNDLESS_GATE_PORT", 8319);
	const upstreamUrl =
		process.env.BOUNDLESS_UPSTREAM_URL || "https://api.inference.boundless.network";
	const maxConcurrent = parseIntEnv("BOUNDLESS_MAX_CONCURRENT", 24);
	const maxStartsPerSecond = parseIntEnv("BOUNDLESS_MAX_STARTS_PER_SECOND", 5);
	const queueTimeoutMs = parseIntEnv("BOUNDLESS_QUEUE_TIMEOUT_MS", 80000);
	const maxQueue = parseIntEnv("BOUNDLESS_MAX_QUEUE", 300);
	const upstreamTimeoutMs = parseIntEnv("BOUNDLESS_UPSTREAM_TIMEOUT_MS", 300000);

	const { server } = createBoundlessGateServer({
		upstreamUrl,
		maxConcurrent,
		maxStartsPerSecond,
		queueTimeoutMs,
		maxQueue,
		upstreamTimeoutMs,
	});

	const shutdown = () => {
		server.close(() => {
			process.exit(0);
		});
		setTimeout(() => process.exit(0), 5000).unref();
	};
	process.on("SIGINT", shutdown);
	process.on("SIGTERM", shutdown);

	server.listen(port, host, () => {
		process.stderr.write(
			`boundless-gate listening on http://${host}:${port} -> ${upstreamUrl} (maxConcurrent=${maxConcurrent}, maxStartsPerSecond=${maxStartsPerSecond}, queueTimeoutMs=${queueTimeoutMs}, maxQueue=${maxQueue})\n`,
		);
	});
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
	main();
}
