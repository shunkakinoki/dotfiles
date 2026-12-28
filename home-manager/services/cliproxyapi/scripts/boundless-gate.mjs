import { createHash } from "node:crypto";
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
const INTERACTIVE_RANK = 0;
const BACKGROUND_RANK = PRIORITIES.length;
// fx caps Retry-After at 30 s, and a longer wait can outlast a client's whole
// retry budget.
const BACKGROUND_RETRY_AFTER_SECONDS = 15;
// When no other provider takes a refused request, CLIProxyAPI sends the same
// bytes here again, as often as `request-retry` of the boundless provider says.
// Without this memory each repeat would wait again, at the end of its class.
const PROXY_REPEATS = 3;
const PROXY_REPEAT_WINDOW_MS = 60000;

function rankOf(priority) {
	const rank = PRIORITIES.indexOf(priority);
	return rank === -1 ? BACKGROUND_RANK : rank;
}

export class ConcurrencyGate {
	constructor({
		maxConcurrent,
		minConcurrent,
		initialConcurrent,
		maxInteractiveConcurrent = null,
		maxStartsPerSecond = Number.POSITIVE_INFINITY,
		queueTimeoutMs = 80000,
		maxQueue = 300,
		aimdIncreaseAfter = 20,
		aimdMaxIncreaseAfter = 160,
		aimdIncreaseStep = 2,
		aimdHighLimitThreshold = 18,
		aimdDecreaseFactor = 0.9,
		aimdCooldownMs = 15000,
		onLimitChange = null,
	} = {}) {
		const hasExplicitBounds =
			maxConcurrent !== undefined ||
			minConcurrent !== undefined ||
			initialConcurrent !== undefined;
		const resolvedMax = hasExplicitBounds ? (maxConcurrent ?? initialConcurrent ?? minConcurrent) : 64;
		const resolvedMin =
			minConcurrent ?? (hasExplicitBounds ? resolvedMax : 24);
		const resolvedInitial =
			initialConcurrent ?? (hasExplicitBounds ? resolvedMax : 24);
		const resolvedMaxInteractive =
			maxInteractiveConcurrent ??
			(resolvedMax >= 12 ? 6 : Math.max(1, Math.floor(resolvedMax / 4)));

		if (!Number.isInteger(resolvedMax) || resolvedMax < 1) {
			throw new RangeError("maxConcurrent must be a positive integer");
		}
		if (!Number.isInteger(resolvedMin) || resolvedMin < 1 || resolvedMin > resolvedMax) {
			throw new RangeError("minConcurrent must be an integer between 1 and maxConcurrent");
		}
		if (
			!Number.isInteger(resolvedInitial) ||
			resolvedInitial < resolvedMin ||
			resolvedInitial > resolvedMax
		) {
			throw new RangeError(
				"initialConcurrent must be an integer between minConcurrent and maxConcurrent",
			);
		}
		if (!Number.isInteger(resolvedMaxInteractive) || resolvedMaxInteractive < 1) {
			throw new RangeError("maxInteractiveConcurrent must be a positive integer");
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
		if (!Number.isInteger(aimdIncreaseAfter) || aimdIncreaseAfter < 1) {
			throw new RangeError("aimdIncreaseAfter must be a positive integer");
		}
		if (!Number.isInteger(aimdMaxIncreaseAfter) || aimdMaxIncreaseAfter < aimdIncreaseAfter) {
			throw new RangeError("aimdMaxIncreaseAfter must be an integer >= aimdIncreaseAfter");
		}
		if (!Number.isInteger(aimdIncreaseStep) || aimdIncreaseStep < 1) {
			throw new RangeError("aimdIncreaseStep must be a positive integer");
		}
		if (!Number.isInteger(aimdHighLimitThreshold) || aimdHighLimitThreshold < 1) {
			throw new RangeError("aimdHighLimitThreshold must be a positive integer");
		}
		if (!(aimdDecreaseFactor > 0 && aimdDecreaseFactor < 1)) {
			throw new RangeError("aimdDecreaseFactor must be between 0 and 1");
		}
		if (!Number.isFinite(aimdCooldownMs) || aimdCooldownMs < 0) {
			throw new RangeError("aimdCooldownMs must be a non-negative number");
		}

		this.minConcurrent = resolvedMin;
		this.maxConcurrent = resolvedMax;
		this.currentLimit = resolvedInitial;
		this.maxInteractiveConcurrent = resolvedMaxInteractive;
		this.maxStartsPerSecond = maxStartsPerSecond;
		this.queueTimeoutMs = queueTimeoutMs;
		this.maxQueue = maxQueue;
		this.aimdBaseIncreaseAfter = aimdIncreaseAfter;
		this.aimdMaxIncreaseAfter = aimdMaxIncreaseAfter;
		this.currentIncreaseAfter = aimdIncreaseAfter;
		this.aimdIncreaseStep = aimdIncreaseStep;
		this.aimdHighLimitThreshold = aimdHighLimitThreshold;
		this.aimdDecreaseFactor = aimdDecreaseFactor;
		this.aimdCooldownMs = aimdCooldownMs;
		this.onLimitChange = onLimitChange;
		this.inFlight = 0;
		this.interactiveInFlight = 0;
		this.queue = [];
		this.recentStarts = [];
		this.rateTimer = null;
		this.totalOk = 0;
		this.totalQueued = 0;
		this.total429 = 0;
		this.totalRepeat429 = 0;
		this.totalUpstream429 = 0;
		this.okSinceChange = 0;
		this.probePending = false;
		this.last429Limit = null;
		this.lastDecreaseAt = Number.NEGATIVE_INFINITY;
	}

	_makeRelease(isInteractive = false) {
		let released = false;
		return () => {
			if (released) {
				return;
			}
			released = true;

			this.inFlight -= 1;
			if (isInteractive) {
				this.interactiveInFlight -= 1;
			}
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

	_start(rank = BACKGROUND_RANK) {
		const isInteractive = rank === INTERACTIVE_RANK;
		this.inFlight += 1;
		if (isInteractive) {
			this.interactiveInFlight += 1;
		}
		if (this.maxStartsPerSecond !== Number.POSITIVE_INFINITY) {
			this.recentStarts.push(performance.now());
		}
		return this._makeRelease(isInteractive);
	}

	_dequeueNext() {
		if (this.interactiveInFlight >= this.maxInteractiveConcurrent) {
			const nonInteractiveIdx = this.queue.findIndex(
				(entry) => entry.rank > INTERACTIVE_RANK,
			);
			if (nonInteractiveIdx !== -1) {
				return this.queue.splice(nonInteractiveIdx, 1)[0];
			}
		}
		return this.queue.shift();
	}

	_drain() {
		while (this.queue.length > 0 && this.inFlight < this.currentLimit) {
			const waitMs = this._msUntilNextStart();
			if (waitMs > 0) {
				this.rateTimer ??= setTimeout(() => {
					this.rateTimer = null;
					this._drain();
				}, waitMs);
				return;
			}
			const next = this._dequeueNext();
			clearTimeout(next.timer);
			if (next.signal && next.onAbort) {
				next.signal.removeEventListener("abort", next.onAbort);
			}
			if (next.signal?.aborted) {
				next.reject(new ClientAbortedError());
				continue;
			}
			next.resolve(this._start(next.rank));
		}
	}

	_enqueue(entry) {
		const firstLower = this.queue.findIndex((queued) => queued.rank > entry.rank);
		this.queue.splice(firstLower === -1 ? this.queue.length : firstLower, 0, entry);
	}

	_queueFullError() {
		return new GateRejectedError(
			"queue_full",
			`Boundless concurrency gate queue is full (${this.maxQueue} queued, ${this.inFlight}/${this.currentLimit} in-flight)`,
		);
	}

	acquire(signal, { priority } = {}) {
		const rank = rankOf(priority);
		if (signal?.aborted) {
			return Promise.reject(new ClientAbortedError());
		}

		if (
			this.queue.length === 0 &&
			this.inFlight < this.currentLimit &&
			this._msUntilNextStart() === 0
		) {
			return Promise.resolve(this._start(rank));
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
						`Timed out after ${this.queueTimeoutMs}ms waiting for a Boundless concurrency slot (${this.inFlight}/${this.currentLimit} in-flight)`,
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

	recordOk({ hadPressure = false } = {}) {
		this.totalOk += 1;
		if (this.currentLimit >= this.maxConcurrent) {
			return;
		}
		const underPressure =
			hadPressure || this.queue.length > 0 || this.inFlight >= this.currentLimit;
		if (!underPressure) {
			return;
		}
		if (performance.now() - this.lastDecreaseAt < this.aimdCooldownMs) {
			return;
		}
		this.okSinceChange += 1;
		if (this.okSinceChange >= this.currentIncreaseAfter) {
			if (
				this.probePending &&
				(this.last429Limit === null || this.currentLimit >= this.last429Limit)
			) {
				this.currentIncreaseAfter = this.aimdBaseIncreaseAfter;
				this.last429Limit = null;
			}
			const prev = this.currentLimit;
			const step =
				this.currentLimit >= this.aimdHighLimitThreshold ? 1 : this.aimdIncreaseStep;
			this.currentLimit = Math.min(this.maxConcurrent, this.currentLimit + step);
			this.okSinceChange = 0;
			if (this.currentLimit !== prev) {
				this.probePending = true;
				this.onLimitChange?.("increase", prev, this.currentLimit);
				this._drain();
			}
		}
	}

	recordUpstream429() {
		this.totalUpstream429 += 1;
		this.okSinceChange = 0;
		if (this.probePending) {
			this.probePending = false;
			this.last429Limit = this.currentLimit;
			this.currentIncreaseAfter = Math.min(
				this.aimdMaxIncreaseAfter,
				this.currentIncreaseAfter * 2,
			);
		}
		const now = performance.now();
		if (
			this.currentLimit <= this.minConcurrent ||
			now - this.lastDecreaseAt < this.aimdCooldownMs
		) {
			return;
		}
		const prev = this.currentLimit;
		this.last429Limit = prev;
		const reduced = Math.min(
			this.currentLimit - 1,
			Math.round(this.currentLimit * this.aimdDecreaseFactor),
		);
		this.currentLimit = Math.max(this.minConcurrent, reduced);
		this.lastDecreaseAt = now;
		if (this.currentLimit !== prev) {
			this.onLimitChange?.("decrease", prev, this.currentLimit);
		}
	}

	stats() {
		return {
			ok: true,
			inFlight: this.inFlight,
			interactiveInFlight: this.interactiveInFlight,
			maxInteractiveConcurrent: this.maxInteractiveConcurrent,
			queued: this.queue.length,
			currentLimit: this.currentLimit,
			minConcurrent: this.minConcurrent,
			maxConcurrent: this.maxConcurrent,
			probeThreshold: this.currentIncreaseAfter,
			queuedInteractive: this.queue.filter((entry) => entry.rank === rankOf("interactive"))
				.length,
			queuedExecutor: this.queue.filter((entry) => entry.rank === rankOf("executor")).length,
			totalOk: this.totalOk,
			totalQueued: this.totalQueued,
			total429: this.total429,
			totalRepeat429: this.totalRepeat429,
			totalUpstream429: this.totalUpstream429,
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

function parseFloatEnv(name, fallback) {
	const raw = process.env[name];
	if (raw === undefined || raw === "") {
		return fallback;
	}
	const parsed = Number.parseFloat(raw);
	if (!Number.isFinite(parsed)) {
		throw new RangeError(`Invalid number for ${name}: ${raw}`);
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

async function readBody(req) {
	const chunks = [];
	for await (const chunk of req) {
		chunks.push(chunk);
	}
	return Buffer.concat(chunks);
}

export function createBoundlessGateServer({
	upstreamUrl = "https://api.inference.boundless.network",
	primaryUrl = null,
	primaryConnectTimeoutMs = 3000,
	primaryBreakerMs = 15000,
	maxConcurrent,
	minConcurrent,
	initialConcurrent,
	maxInteractiveConcurrent,
	maxStartsPerSecond,
	queueTimeoutMs = 80000,
	maxQueue = 300,
	upstreamTimeoutMs = 300000,
	aimdIncreaseAfter,
	aimdMaxIncreaseAfter,
	aimdIncreaseStep,
	aimdHighLimitThreshold,
	aimdDecreaseFactor,
	aimdCooldownMs,
	onLimitChange,
	onPrimaryStateChange,
} = {}) {
	if (!Number.isFinite(primaryConnectTimeoutMs) || primaryConnectTimeoutMs <= 0) {
		throw new RangeError("primaryConnectTimeoutMs must be a positive number");
	}
	if (!Number.isFinite(primaryBreakerMs) || primaryBreakerMs < 0) {
		throw new RangeError("primaryBreakerMs must be a non-negative number");
	}
	const upstreamOrigin = new URL(upstreamUrl);
	const isHttps = upstreamOrigin.protocol === "https:";
	const transport = isHttps ? https : http;
	const normalizedPrimaryUrl =
		typeof primaryUrl === "string" && primaryUrl.trim() !== "" ? primaryUrl.trim() : null;
	const primaryOrigin = normalizedPrimaryUrl ? new URL(normalizedPrimaryUrl) : null;
	const primaryIsHttps = primaryOrigin?.protocol === "https:";
	const primaryTransport = primaryIsHttps ? https : http;
	const gate = new ConcurrencyGate({
		maxConcurrent,
		minConcurrent,
		initialConcurrent,
		maxInteractiveConcurrent,
		maxStartsPerSecond,
		queueTimeoutMs,
		maxQueue,
		aimdIncreaseAfter,
		aimdMaxIncreaseAfter,
		aimdIncreaseStep,
		aimdHighLimitThreshold,
		aimdDecreaseFactor,
		aimdCooldownMs,
		onLimitChange,
	});
	const agent = new transport.Agent({
		keepAlive: true,
		maxSockets: Math.max(gate.maxConcurrent * 2, 128),
	});
	const primaryAgent = primaryOrigin
		? new primaryTransport.Agent({
				keepAlive: true,
				maxSockets: 128,
			})
		: null;

	let closed = false;
	let primaryHealthy = primaryOrigin ? true : null;
	let primaryOpenUntil = 0;
	let totalPrimaryFailovers = 0;
	let probePromise = null;
	let probeTimer = null;

	const clearProbeTimer = () => {
		if (probeTimer !== null) {
			clearTimeout(probeTimer);
			probeTimer = null;
		}
	};

	const schedulePrimaryProbe = (delayMs) => {
		if (!primaryOrigin || closed) {
			return;
		}
		clearProbeTimer();
		probeTimer = setTimeout(() => {
			probeTimer = null;
			if (!closed && primaryHealthy === false) {
				void probePrimaryHealth();
			}
		}, delayMs);
		probeTimer.unref();
	};

	const tripPrimaryBreaker = (reason) => {
		if (!primaryOrigin) {
			return;
		}
		const wasHealthy = primaryHealthy === true;
		primaryHealthy = false;
		primaryOpenUntil = performance.now() + primaryBreakerMs;
		schedulePrimaryProbe(primaryBreakerMs);
		if (wasHealthy) {
			onPrimaryStateChange?.("unhealthy", reason);
		}
	};

	const probePrimaryHealth = () => {
		if (!primaryOrigin || closed) {
			return Promise.resolve(false);
		}
		if (probePromise) {
			return probePromise;
		}
		probePromise = new Promise((resolve) => {
			let done = false;
			const finish = (healthy, reason) => {
				if (done) {
					return;
				}
				done = true;
				clearTimeout(timer);
				probePromise = null;
				if (closed) {
					resolve(false);
					return;
				}
				if (healthy) {
					const wasUnhealthy = primaryHealthy === false;
					primaryHealthy = true;
					primaryOpenUntil = 0;
					clearProbeTimer();
					if (wasUnhealthy) {
						onPrimaryStateChange?.("healthy", reason);
					}
					resolve(true);
				} else {
					primaryHealthy = false;
					primaryOpenUntil = performance.now() + primaryBreakerMs;
					schedulePrimaryProbe(primaryBreakerMs);
					resolve(false);
				}
			};

			const healthUrl = new URL("/healthz", primaryOrigin);
			const probeReq = primaryTransport.request(
				healthUrl,
				{
					method: "GET",
					headers: { host: healthUrl.host },
					agent: primaryAgent,
				},
				(probeRes) => {
					const status = probeRes.statusCode ?? 502;
					probeRes.resume();
					probeRes.once("end", () => {
						if (status === 200) {
							finish(true, "healthz_ok");
						} else {
							finish(false, `healthz HTTP ${status}`);
						}
					});
					probeRes.once("error", (err) => {
						finish(false, err.message);
					});
				},
			);

			const timer = setTimeout(() => {
				probeReq.destroy(new Error("Primary health probe timed out"));
				finish(false, "healthz_timeout");
			}, primaryConnectTimeoutMs);
			timer.unref();

			probeReq.once("error", (err) => {
				finish(false, err.message);
			});
			probeReq.end();
		});
		return probePromise;
	};

	const shouldUsePrimary = async (signal) => {
		if (!primaryOrigin) {
			return false;
		}
		if (primaryHealthy) {
			return true;
		}
		if (performance.now() < primaryOpenUntil) {
			return false;
		}
		if (signal.aborted) {
			return false;
		}
		return new Promise((resolve) => {
			const onAbort = () => resolve(false);
			signal.addEventListener("abort", onAbort, { once: true });
			probePrimaryHealth().then((healthy) => {
				signal.removeEventListener("abort", onAbort);
				resolve(healthy);
			});
		});
	};

	const relayToPrimary = (req, res, body, reqUrl, abortController) =>
		new Promise((resolve) => {
			let settled = false;
			let connectTimer = null;
			const clearConnectTimer = () => {
				if (connectTimer !== null) {
					clearTimeout(connectTimer);
					connectTimer = null;
				}
			};
			const finish = (handled) => {
				if (settled) {
					return;
				}
				settled = true;
				clearConnectTimer();
				abortController.signal.removeEventListener("abort", onAbort);
				resolve(handled);
			};
			const failover = (reason) => {
				if (settled) {
					return;
				}
				tripPrimaryBreaker(reason);
				finish(false);
			};

			const targetUrl = new URL(reqUrl, primaryOrigin);
			const headers = { ...req.headers };
			delete headers.connection;
			delete headers["keep-alive"];
			delete headers["proxy-connection"];
			headers.host = targetUrl.host;

			const primaryReq = primaryTransport.request(
				targetUrl,
				{
					method: req.method,
					headers,
					agent: primaryAgent,
				},
				(primaryRes) => {
					clearConnectTimer();
					const statusCode = primaryRes.statusCode ?? 502;
					if (
						!res.headersSent &&
						(statusCode === 502 || statusCode === 503 || statusCode === 504)
					) {
						primaryRes.resume();
						failover(`primary HTTP ${statusCode}`);
						return;
					}

					const resHeaders = { ...primaryRes.headers };
					delete resHeaders.connection;
					delete resHeaders["keep-alive"];
					res.writeHead(statusCode, resHeaders);
					res.flushHeaders();

					primaryRes.once("end", () => finish(true));
					primaryRes.once("close", () => finish(true));
					primaryRes.once("error", (err) => {
						if (!res.writableEnded) {
							res.destroy(err);
						}
						finish(true);
					});

					primaryRes.pipe(res);
				},
			);

			primaryReq.once("socket", (socket) => {
				if (!socket.connecting) {
					return;
				}
				const connectEvent = primaryIsHttps ? "secureConnect" : "connect";
				connectTimer = setTimeout(() => {
					primaryReq.destroy(new Error("Primary connect timed out"));
				}, primaryConnectTimeoutMs);
				connectTimer.unref();
				socket.once(connectEvent, clearConnectTimer);
				socket.once("close", clearConnectTimer);
			});

			primaryReq.setTimeout(upstreamTimeoutMs, () => {
				primaryReq.destroy(new Error("Primary request timed out"));
			});

			const onAbort = () => {
				primaryReq.destroy();
				finish(true);
			};
			if (abortController.signal.aborted) {
				onAbort();
				return;
			}
			abortController.signal.addEventListener("abort", onAbort, { once: true });

			primaryReq.once("error", (err) => {
				if (abortController.signal.aborted) {
					finish(true);
					return;
				}
				if (!res.headersSent) {
					failover(err.code || err.message || "primary_error");
					return;
				}
				if (!res.writableEnded) {
					res.destroy(err);
				}
				finish(true);
			});

			primaryReq.end(body);
		});

	const healthStats = () => ({
		...gate.stats(),
		primaryUrl: primaryOrigin ? primaryOrigin.origin : null,
		primaryHealthy,
		totalPrimaryFailovers,
	});

	const timedOut = new Map();
	const rememberTimeout = (key, error) => {
		clearTimeout(timedOut.get(key)?.timer);
		const timer = setTimeout(() => timedOut.delete(key), PROXY_REPEAT_WINDOW_MS);
		timer.unref();
		timedOut.set(key, { error, timer, repeatsLeft: PROXY_REPEATS });
	};
	const takeRepeat = (key) => {
		const entry = timedOut.get(key);
		if (!entry) {
			return null;
		}
		entry.repeatsLeft -= 1;
		if (entry.repeatsLeft === 0) {
			clearTimeout(entry.timer);
			timedOut.delete(key);
		}
		gate.total429 += 1;
		gate.totalRepeat429 += 1;
		return entry.error;
	};

	const server = http.createServer(async (req, res) => {
		const reqUrl = req.url || "/";

		if (req.method === "GET" && (reqUrl === "/healthz" || reqUrl.startsWith("/healthz?"))) {
			writeJson(res, 200, healthStats());
			return;
		}

		const abortController = new AbortController();
		const onClientAbort = () => {
			if (!abortController.signal.aborted) {
				abortController.abort();
			}
		};
		res.once("close", () => {
			if (!res.writableEnded) {
				onClientAbort();
			}
		});

		// Node does not notice a hang-up while a large body is still unread.
		let body;
		try {
			body = await readBody(req);
		} catch {
			return;
		}

		if (primaryOrigin) {
			const usePrimary = await shouldUsePrimary(abortController.signal);
			if (abortController.signal.aborted) {
				return;
			}
			if (usePrimary) {
				const handled = await relayToPrimary(req, res, body, reqUrl, abortController);
				if (handled || abortController.signal.aborted) {
					return;
				}
			}
			totalPrimaryFailovers += 1;
		}

		const priority = req.headers[PRIORITY_HEADER];
		const requestKey = createHash("sha256").update(reqUrl).update("\n").update(body).digest("hex");
		const repeat = takeRepeat(requestKey);
		let release;
		try {
			if (repeat) {
				throw repeat;
			}
			release = await gate.acquire(abortController.signal, { priority });
		} catch (err) {
			if (err instanceof ClientAbortedError) {
				return;
			}
			if (err instanceof GateRejectedError) {
				if (err.code === "queue_timeout" && !repeat) {
					rememberTimeout(requestKey, err);
				}
				writeJson(
					res,
					429,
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
				if (statusCode === 429) {
					gate.recordUpstream429();
				}
				let counted = false;
				const finishSuccess = () => {
					if (!counted && statusCode >= 200 && statusCode < 400) {
						counted = true;
						const hadPressure = gate.queue.length > 0 || gate.inFlight >= gate.currentLimit;
						gate.recordOk({ hadPressure });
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

		upstreamReq.end(body);
	});

	server.on("close", () => {
		closed = true;
		clearProbeTimer();
		agent.destroy();
		primaryAgent?.destroy();
	});

	return { server, gate };
}

function main() {
	const host = process.env.BOUNDLESS_GATE_HOST || "127.0.0.1";
	const port = parseIntEnv("BOUNDLESS_GATE_PORT", 8319);
	const upstreamUrl =
		process.env.BOUNDLESS_UPSTREAM_URL || "https://api.inference.boundless.network";
	const primaryUrl = process.env.BOUNDLESS_GATE_PRIMARY_URL || null;
	const primaryConnectTimeoutMs = parseIntEnv("BOUNDLESS_GATE_PRIMARY_CONNECT_TIMEOUT_MS", 3000);
	const primaryBreakerMs = parseIntEnv("BOUNDLESS_GATE_PRIMARY_BREAKER_MS", 15000);
	const minConcurrent = parseIntEnv("BOUNDLESS_MIN_CONCURRENT", 24);
	const initialConcurrent = parseIntEnv("BOUNDLESS_INITIAL_CONCURRENT", 24);
	const maxConcurrent = parseIntEnv("BOUNDLESS_MAX_CONCURRENT", 64);
	const maxInteractiveConcurrent = parseIntEnv(
		"BOUNDLESS_MAX_INTERACTIVE_CONCURRENT",
		maxConcurrent >= 12 ? 6 : Math.max(1, Math.floor(maxConcurrent / 4)),
	);
	const maxStartsPerSecond = parseIntEnv("BOUNDLESS_MAX_STARTS_PER_SECOND", 12);
	const queueTimeoutMs = parseIntEnv("BOUNDLESS_QUEUE_TIMEOUT_MS", 80000);
	const maxQueue = parseIntEnv("BOUNDLESS_MAX_QUEUE", 300);
	const upstreamTimeoutMs = parseIntEnv("BOUNDLESS_UPSTREAM_TIMEOUT_MS", 300000);
	const aimdMaxIncreaseAfter = parseIntEnv("BOUNDLESS_AIMD_MAX_INCREASE_AFTER", 160);
	const aimdDecreaseFactor = parseFloatEnv("BOUNDLESS_AIMD_DECREASE_FACTOR", 0.9);

	const { server } = createBoundlessGateServer({
		upstreamUrl,
		primaryUrl,
		primaryConnectTimeoutMs,
		primaryBreakerMs,
		minConcurrent,
		initialConcurrent,
		maxConcurrent,
		maxInteractiveConcurrent,
		maxStartsPerSecond,
		queueTimeoutMs,
		maxQueue,
		upstreamTimeoutMs,
		aimdMaxIncreaseAfter,
		aimdDecreaseFactor,
		onLimitChange: (direction, prev, next) => {
			process.stderr.write(
				`boundless-gate AIMD ${direction}: currentLimit ${prev} -> ${next} (min=${minConcurrent}, max=${maxConcurrent})\n`,
			);
		},
		onPrimaryStateChange: (state, reason) => {
			process.stderr.write(
				`boundless-gate primary ${state} (${reason}): primaryUrl=${primaryUrl}\n`,
			);
		},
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
		const primarySummary = primaryUrl
			? ` primary=${primaryUrl} (connectTimeoutMs=${primaryConnectTimeoutMs}, breakerMs=${primaryBreakerMs}) fallback->`
			: " ->";
		process.stderr.write(
			`boundless-gate listening on http://${host}:${port}${primarySummary} ${upstreamUrl} (minConcurrent=${minConcurrent}, initialConcurrent=${initialConcurrent}, maxConcurrent=${maxConcurrent}, maxInteractiveConcurrent=${maxInteractiveConcurrent}, maxStartsPerSecond=${maxStartsPerSecond}, queueTimeoutMs=${queueTimeoutMs}, maxQueue=${maxQueue}, aimdMaxIncreaseAfter=${aimdMaxIncreaseAfter}, aimdDecreaseFactor=${aimdDecreaseFactor})\n`,
		);
	});
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
	main();
}
