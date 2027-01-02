import { readFileSync, statSync } from "node:fs";
import http from "node:http";
import https from "node:https";
import { homedir } from "node:os";
import { join } from "node:path";
import { Transform } from "node:stream";
import { StringDecoder } from "node:string_decoder";
import { pathToFileURL } from "node:url";

const ROUTE_RE =
	/^\/(?:(trusted)\/(min99|min98|min97)|(untrusted)\/(min99|min98|min97|min96))(\/.*)?$/;
const MAX_ERROR_BODY_BYTES = 65536;
const RECENT_WINDOW_SECONDS = 600;
const MAX_429_SAMPLES = 5;
const MAX_429_SAMPLE_MESSAGE_CHARS = 160;

// Exact Surplus bulk provider names in CLIProxyAPI config.yaml mapped to their
// strict (trustTier:discountTier) pool key. Trusted and untrusted pools never
// share keys or candidates.
const PROVIDER_TO_POOL_KEY = {
	"surplus-bulk": "trusted:min99",
	"surplus-bulk-cooled": "trusted:min99",
	"surplus-bulk-min98": "trusted:min98",
	"surplus-bulk-min97": "trusted:min97",
	"surplus-bulk-untrusted": "untrusted:min99",
	"surplus-bulk-untrusted-min98": "untrusted:min98",
	"surplus-bulk-untrusted-min97": "untrusted:min97",
	"surplus-bulk-untrusted-min96": "untrusted:min96",
};

// Exclude non-coding media/audio/vision/embedding models from failover pools.
const NON_CODING_MODEL_RE =
	/^(?:voxtral|whisper|tts|embed|flux|palmyra-vision)-|(?:image|video|t2v|i2v|vision|\bvl\b|uncensored|embed|tts|asr|audio|speech|whisper|realtime|e2ee|thinking-only|flux|dall-e|sora|veo|midjourney|moderation|rerank|transcribe)/i;

// Pre-stream 503 capacity/supply patterns from Surplus upstream that warrant
// trying another healthy model in the same trust tier.
const RETRYABLE_CAPACITY_503_RE =
	/\b(?:no_capacity|no_offers|no_healthy_sellers|no_healthy_trusted_sellers|minimum_discount_not_met|minimum_discount_supply_cooldown|insufficient_capacity|at_capacity|capacity|overloaded)\b/i;

const UNFLOORED_PATH_RE = /^\/v1\//;
const SUPPLY_REFUSAL_RE =
	/\b(?:no_healthy_sellers|no_healthy_trusted_sellers|minimum_discount_not_met|minimum_discount_supply_cooldown|unavailable at the desired price)\b/i;

const NON_RETRYABLE_503_RE = /\b(?:secret_masking_failed|maintenance|shutting_down)\b/i;

// 429 bodies that explicitly point to our own Surplus API key / account / org
// rate limit must never trigger failover retries.
const KEY_OR_ACCOUNT_RATE_LIMIT_429_RE =
	/\b(?:api[_ -]?key|key[_ -]?rate[_ -]?limit|account[_ -]?rate[_ -]?limit|org(?:anization)?[_ -]?rate[_ -]?limit|workspace[_ -]?rate[_ -]?limit|user[_ -]?rate[_ -]?limit|tenant[_ -]?rate[_ -]?limit|client[_ -]?rate[_ -]?limit|your\s+(?:api\s+)?key|rpm\s+limit\s+(?:for|on)\s+(?:this\s+)?(?:key|account)|quota\s+exceeded\s+for\s+(?:this\s+)?(?:key|account))\b/i;

// 429 bodies that unambiguously indicate an upstream provider/seller/model
// rate limit rather than our own Surplus key RPM limit.
const RETRYABLE_UPSTREAM_PROVIDER_429_RE =
	/\b(?:upstream[_ -]?(?:rate[_ -]?limit(?:ed|ing|s)?|429|throttl\w*|overloaded|provider|capacity)|provider[_ -]?(?:rate[_ -]?limit(?:ed|ing|s)?|429|throttl\w*|overloaded|capacity|busy)|seller[_ -]?(?:rate[_ -]?limit(?:ed|ing|s)?|429|throttl\w*|overloaded|capacity|busy)|model[_ -]?(?:rate[_ -]?limit(?:ed|ing|s)?|overloaded|capacity|busy|throttl\w*)|rate[_ -]?limit(?:ed)?\s+(?:by|at|from)\s+(?:the\s+)?(?:upstream|provider|seller|backend|model)|all\s+(?:upstream\s+)?(?:sellers|providers)\s+(?:are\s+)?(?:rate[_ -]?limited|busy|throttled)|no[_ -]?(?:available|healthy)[_ -]?(?:sellers|providers))\b/i;

const CHAT_COMPLETIONS_PATH_RE = /\/chat\/completions(?:\?|$)/;

const isEmptyDelta = (delta) =>
	Object.values(delta ?? {}).every(
		(value) => value == null || value === "" || (Array.isArray(value) && value.length === 0),
	);

/**
 * Rewrites a chat-completion SSE stream so usage and each finish reason appear
 * once, after the last delta. Some Surplus sellers repeat a differing usage on
 * every chunk and send empty chunks after the finish reason; fx rejects both
 * ("conflicting identity", "inconsistent finish reason").
 */
export function createChatStreamNormalizer() {
	const decoder = new StringDecoder("utf8");
	const finishReasons = new Map();
	let buffered = "";
	let envelope = null;
	let usage = null;

	const finalEvents = () => {
		if (envelope === null) return "";
		const events = [];
		if (finishReasons.size > 0) {
			const choices = [...finishReasons].map(([index, finish_reason]) => ({
				index,
				delta: {},
				finish_reason,
			}));
			events.push({ ...envelope, choices });
		}
		if (usage !== null) events.push({ ...envelope, choices: [], usage });
		finishReasons.clear();
		usage = null;
		return events.map((event) => `data: ${JSON.stringify(event)}\n\n`).join("");
	};

	const rewriteEvent = (event) => {
		const data = /^data:[ \t]*(.*)$/s.exec(event)?.[1].trim();
		if (data === undefined) return `${event}\n\n`;
		if (data === "[DONE]") return `${finalEvents()}data: [DONE]\n\n`;
		let chunk;
		try {
			chunk = JSON.parse(data);
		} catch {
			return `${event}\n\n`;
		}
		if (!Array.isArray(chunk?.choices)) return `${event}\n\n`;
		const { choices, usage: chunkUsage, ...rest } = chunk;
		envelope = rest;
		if (chunkUsage) usage = chunkUsage;
		else if (choices.length === 0) return `${event}\n\n`;
		const kept = [];
		for (const choice of choices) {
			if (choice.finish_reason) finishReasons.set(choice.index ?? 0, choice.finish_reason);
			if (!isEmptyDelta(choice.delta)) kept.push({ ...choice, finish_reason: null });
		}
		if (kept.length === 0) return "";
		return `data: ${JSON.stringify({ ...rest, choices: kept })}\n\n`;
	};

	const drain = () => {
		const events = buffered.split(/\r?\n\r?\n/);
		buffered = events.pop();
		return events.map(rewriteEvent).join("");
	};

	return new Transform({
		transform(bytes, _encoding, callback) {
			buffered += decoder.write(bytes);
			callback(null, drain());
		},
		flush(callback) {
			buffered += decoder.end();
			const tail = buffered.trim() === "" ? "" : rewriteEvent(buffered);
			callback(null, tail + finalEvents());
		},
	});
}

const SECRET_PATTERNS = [
	[/\bBearer\s+[A-Za-z0-9._~+/=-]+/gi, "Bearer [REDACTED]"],
	[/\bBasic\s+[A-Za-z0-9+/=]+/gi, "Basic [REDACTED]"],
	[/\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b/g, "[REDACTED]"],
	[/\b(?:sk|pk|rk|sp|surplus)[-_][A-Za-z0-9_-]{8,}\b/gi, "[REDACTED]"],
	[/\bAIza[0-9A-Za-z_-]{20,}\b/g, "[REDACTED]"],
	[/\bgh[pousr]_[A-Za-z0-9_]{16,}\b/g, "[REDACTED]"],
	[/\bxox[baprs]-[A-Za-z0-9-]{10,}\b/gi, "[REDACTED]"],
	[
		/\b(api[_-]?key|access[_-]?token|auth[_-]?token|token|secret|password|authorization)\s*([:=])\s*["']?[^\s"',;}\]]+["']?/gi,
		"$1$2[REDACTED]",
	],
];

function unquoteYamlScalar(raw) {
	let value = raw.trim();
	if (value.startsWith('"') && value.endsWith('"') && value.length >= 2) {
		return value.slice(1, -1);
	}
	if (value.startsWith("'") && value.endsWith("'") && value.length >= 2) {
		return value.slice(1, -1);
	}
	const commentIdx = value.indexOf(" #");
	if (commentIdx !== -1) {
		value = value.slice(0, commentIdx).trim();
	}
	return value;
}

export function isEligibleCodingModel(model) {
	return typeof model === "string" && model.length > 0 && !NON_CODING_MODEL_RE.test(model);
}

export function parseSurplusPoolsFromConfigYaml(yamlText) {
	const pools = new Map();
	const lines = yamlText.split(/\r?\n/);
	let inCompat = false;
	let currentProvider = null;
	let currentDisabled = false;
	let inModels = false;
	let currentModels = [];

	const flushProvider = () => {
		if (!currentProvider || currentDisabled) {
			return;
		}
		const poolKey = PROVIDER_TO_POOL_KEY[currentProvider];
		if (!poolKey) {
			return;
		}
		let list = pools.get(poolKey);
		if (!list) {
			list = [];
			pools.set(poolKey, list);
		}
		for (const model of currentModels) {
			if (isEligibleCodingModel(model) && !list.includes(model)) {
				list.push(model);
			}
		}
	};

	for (const line of lines) {
		if (/^[^\s#]/.test(line)) {
			flushProvider();
			inCompat = /^openai-compatibility\s*:/.test(line);
			currentProvider = null;
			currentDisabled = false;
			inModels = false;
			currentModels = [];
			continue;
		}
		if (!inCompat) {
			continue;
		}

		const providerMatch = line.match(/^  - name:\s*(.+)$/);
		if (providerMatch) {
			flushProvider();
			currentProvider = unquoteYamlScalar(providerMatch[1]);
			currentDisabled = false;
			inModels = false;
			currentModels = [];
			continue;
		}
		if (!currentProvider) {
			continue;
		}

		if (/^    disabled:\s*true(?:\s|$|#)/.test(line)) {
			currentDisabled = true;
			continue;
		}
		if (/^    models:\s*(?:\[\])?(?:\s|#|$)/.test(line)) {
			inModels = !/^    models:\s*\[\]/.test(line);
			continue;
		}
		if (/^    [^\s#]/.test(line)) {
			inModels = false;
			continue;
		}
		if (inModels) {
			const modelMatch = line.match(/^      - name:\s*(.+)$/);
			if (modelMatch) {
				const model = unquoteYamlScalar(modelMatch[1]);
				if (model) {
					currentModels.push(model);
				}
			}
		}
	}

	flushProvider();

	return pools;
}

export function parseSurplusRoute(reqUrl) {
	const raw = reqUrl || "/";
	const queryIdx = raw.indexOf("?");
	const pathname = queryIdx === -1 ? raw : raw.slice(0, queryIdx);
	const search = queryIdx === -1 ? "" : raw.slice(queryIdx);
	const match = pathname.match(ROUTE_RE);
	if (!match) {
		return null;
	}
	const trustTier = match[1] || match[3];
	const discountTier = match[2] || match[4];
	const rest = match[5] || "/";
	return {
		trustTier,
		discountTier,
		poolKey: `${trustTier}:${discountTier}`,
		upstreamPath: `/${discountTier}${rest}${search}`,
	};
}

export function isRetryableCapacity503(statusCode, bodyText) {
	if (statusCode !== 503) {
		return false;
	}
	const text = typeof bodyText === "string" ? bodyText : "";
	if (NON_RETRYABLE_503_RE.test(text)) {
		return false;
	}
	return RETRYABLE_CAPACITY_503_RE.test(text);
}

export function isUnflooredSupplyRefusal(statusCode, bodyText) {
	return (
		(statusCode === 404 || statusCode === 503) &&
		!NON_RETRYABLE_503_RE.test(bodyText) &&
		SUPPLY_REFUSAL_RE.test(bodyText)
	);
}

export function isRetryableUpstreamProvider429(statusCode, bodyText) {
	if (statusCode !== 429) {
		return false;
	}
	const text = typeof bodyText === "string" ? bodyText : "";
	if (text.length === 0 || KEY_OR_ACCOUNT_RATE_LIMIT_429_RE.test(text)) {
		return false;
	}
	return RETRYABLE_UPSTREAM_PROVIDER_429_RE.test(text);
}

export function redactSampleText(value, maxChars = MAX_429_SAMPLE_MESSAGE_CHARS) {
	if (typeof value !== "string") {
		return null;
	}
	let cleaned = value;
	for (const [pattern, replacement] of SECRET_PATTERNS) {
		cleaned = cleaned.replace(pattern, replacement);
	}
	cleaned = cleaned.replace(/\s+/g, " ").trim();
	if (cleaned.length === 0) {
		return null;
	}
	if (cleaned.length <= maxChars) {
		return cleaned;
	}
	if (maxChars <= 3) {
		return cleaned.slice(0, maxChars);
	}
	return `${cleaned.slice(0, maxChars - 3)}...`;
}

export function buildRedacted429Sample({
	nowMs,
	pool = "unknown",
	model = null,
	retryAfter = null,
	bodyText = "",
}) {
	const normalizedRetryAfter = Array.isArray(retryAfter)
		? retryAfter.join(", ")
		: typeof retryAfter === "string"
			? retryAfter
			: null;

	let errorType = null;
	let errorCode = null;
	let rawMessage = typeof bodyText === "string" ? bodyText : "";

	if (rawMessage.trim().length > 0) {
		try {
			const parsed = JSON.parse(rawMessage);
			if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
				const errObj =
					parsed.error && typeof parsed.error === "object" && !Array.isArray(parsed.error)
						? parsed.error
						: null;
				const rawType = errObj?.type ?? parsed.type ?? null;
				const rawCode = errObj?.code ?? parsed.code ?? null;
				if (typeof rawType === "string") {
					errorType = redactSampleText(rawType, 80);
				}
				if (typeof rawCode === "string" || typeof rawCode === "number") {
					errorCode = redactSampleText(String(rawCode), 80);
				}
				const candidateMsg =
					errObj?.message ??
					(typeof parsed.error === "string" ? parsed.error : null) ??
					parsed.message ??
					parsed.detail ??
					null;
				if (typeof candidateMsg === "string") {
					rawMessage = candidateMsg;
				}
			}
		} catch {
			// Keep raw text for non-JSON 429 bodies.
		}
	}

	return {
		at: new Date(nowMs).toISOString(),
		pool: pool || "unknown",
		model: typeof model === "string" && model.length > 0 ? model : null,
		retryAfter: redactSampleText(normalizedRetryAfter, 64),
		errorType,
		errorCode,
		message: redactSampleText(rawMessage, MAX_429_SAMPLE_MESSAGE_CHARS),
	};
}

export class SurplusPoolStore {
	constructor({
		configPath = join(homedir(), ".cli-proxy-api", "config.yaml"),
		staticPools = null,
		reloadIntervalMs = 5000,
		cooldownMs = 30000,
		maxCooldownMs = Math.max(cooldownMs, 300000),
		now = () => Date.now(),
	} = {}) {
		if (!Number.isFinite(reloadIntervalMs) || reloadIntervalMs < 0) {
			throw new RangeError("reloadIntervalMs must be a non-negative number");
		}
		if (!Number.isFinite(cooldownMs) || cooldownMs < 0) {
			throw new RangeError("cooldownMs must be a non-negative number");
		}
		if (!Number.isFinite(maxCooldownMs) || maxCooldownMs < 0) {
			throw new RangeError("maxCooldownMs must be a non-negative number");
		}
		this.configPath = configPath;
		this.reloadIntervalMs = reloadIntervalMs;
		this.cooldownMs = cooldownMs;
		this.maxCooldownMs = Math.max(cooldownMs, maxCooldownMs);
		this.now = now;
		this.staticMode = staticPools !== null;
		this.pools = new Map();
		this.cooldowns = new Map();
		this.cooldownStreaks = new Map();
		this.cursors = new Map();
		this.lastStatCheckAt = Number.NEGATIVE_INFINITY;
		this.lastMtimeMs = null;
		this.lastSize = null;

		if (staticPools !== null) {
			for (const [poolKey, models] of Object.entries(staticPools)) {
				const clean = [];
				for (const model of models) {
					if (isEligibleCodingModel(model) && !clean.includes(model)) {
						clean.push(model);
					}
				}
				this.pools.set(poolKey, clean);
			}
		} else {
			this.reload(true);
		}
	}

	reload(force = false) {
		if (this.staticMode || !this.configPath) {
			return;
		}
		const currentNow = this.now();
		if (!force && currentNow - this.lastStatCheckAt < this.reloadIntervalMs) {
			return;
		}
		this.lastStatCheckAt = currentNow;
		try {
			const st = statSync(this.configPath);
			if (!force && st.mtimeMs === this.lastMtimeMs && st.size === this.lastSize) {
				return;
			}
			const content = readFileSync(this.configPath, "utf8");
			const parsed = parseSurplusPoolsFromConfigYaml(content);
			this.pools = parsed;
			this.lastMtimeMs = st.mtimeMs;
			this.lastSize = st.size;
		} catch {
			// Keep the last-known-good pool if config.yaml is absent or mid-write.
		}
	}

	_cooldownKey(poolKey, model) {
		return `${poolKey}:${model}`;
	}

	_pruneExpired(currentNow) {
		for (const [key, expiresAt] of this.cooldowns.entries()) {
			if (expiresAt <= currentNow) {
				this.cooldowns.delete(key);
			}
		}
	}

	markCooled(poolKey, model, { exponential = true } = {}) {
		if (this.cooldownMs <= 0 || !poolKey || !model) {
			return 0;
		}
		const currentNow = this.now();
		this._pruneExpired(currentNow);
		const key = this._cooldownKey(poolKey, model);
		if (!exponential) {
			const durationMs = this.cooldownMs;
			this.cooldowns.set(key, currentNow + durationMs);
			return durationMs;
		}
		const nextStreak = (this.cooldownStreaks.get(key) ?? 0) + 1;
		const exponent = Math.min(nextStreak - 1, 30);
		const durationMs = Math.min(this.maxCooldownMs, this.cooldownMs * 2 ** exponent);
		this.cooldownStreaks.set(key, nextStreak);
		this.cooldowns.set(key, currentNow + durationMs);
		return durationMs;
	}

	markHealthy(poolKey, model) {
		const key = this._cooldownKey(poolKey, model);
		this.cooldownStreaks.delete(key);
		this.cooldowns.delete(key);
	}

	isCooled(poolKey, model) {
		if (this.cooldownMs <= 0 || !poolKey || !model) {
			return false;
		}
		const currentNow = this.now();
		const expiresAt = this.cooldowns.get(this._cooldownKey(poolKey, model));
		if (expiresAt === undefined) {
			return false;
		}
		if (expiresAt <= currentNow) {
			this.cooldowns.delete(this._cooldownKey(poolKey, model));
			return false;
		}
		return true;
	}

	getPool(poolKey) {
		this.reload(false);
		return this.pools.get(poolKey) ?? [];
	}

	// Select up to `limit` distinct healthy fallback models strictly from the
	// same `(trustTier:discountTier)` pool, rotating with a per-pool cursor so
	// concurrent 503s distribute across healthy models instead of stampeding one.
	selectFallbacks(poolKey, excludeModel, limit) {
		if (limit <= 0) {
			return [];
		}
		const pool = this.getPool(poolKey);
		const currentNow = this.now();
		this._pruneExpired(currentNow);

		const healthy = [];
		for (const model of pool) {
			if (model === excludeModel) {
				continue;
			}
			if (!this.isCooled(poolKey, model)) {
				healthy.push(model);
			}
		}
		if (healthy.length === 0) {
			return [];
		}

		const cursor = this.cursors.get(poolKey) ?? 0;
		const start = cursor % healthy.length;
		this.cursors.set(poolKey, (start + 1) % healthy.length);

		const count = Math.min(limit, healthy.length);
		const selected = [];
		for (let i = 0; i < count; i += 1) {
			selected.push(healthy[(start + i) % healthy.length]);
		}
		return selected;
	}

	snapshot() {
		this.reload(false);
		const currentNow = this.now();
		this._pruneExpired(currentNow);
		const pools = {};
		for (const [poolKey, models] of this.pools.entries()) {
			pools[poolKey] = models.length;
		}
		const cooled = {};
		for (const [key, expiresAt] of this.cooldowns.entries()) {
			cooled[key] = Math.max(0, expiresAt - currentNow);
		}
		const cooldownStreaks = {};
		let maxCooldownStreak = 0;
		for (const [key, streak] of this.cooldownStreaks.entries()) {
			cooldownStreaks[key] = streak;
			if (streak > maxCooldownStreak) {
				maxCooldownStreak = streak;
			}
		}
		return {
			pools,
			cooled,
			cooldownStreaks,
			cooldownStreakCount: Object.keys(cooldownStreaks).length,
			maxCooldownStreak,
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

async function readBody(req) {
	const chunks = [];
	for await (const chunk of req) {
		chunks.push(chunk);
	}
	return Buffer.concat(chunks);
}

function readBoundedResponse(upstreamRes, maxBytes) {
	return new Promise((resolve, reject) => {
		const chunks = [];
		let total = 0;
		const onData = (chunk) => {
			total += chunk.length;
			chunks.push(chunk);
			if (total > maxBytes) {
				upstreamRes.pause();
				upstreamRes.removeListener("data", onData);
				upstreamRes.removeListener("end", onEnd);
				upstreamRes.removeListener("error", onError);
				resolve({ exceeded: true, buffer: Buffer.concat(chunks) });
			}
		};
		const onEnd = () => {
			resolve({ exceeded: false, buffer: Buffer.concat(chunks) });
		};
		const onError = (err) => {
			reject(err);
		};
		upstreamRes.on("data", onData);
		upstreamRes.once("end", onEnd);
		upstreamRes.once("error", onError);
	});
}

// A caller that may only be answered by the model it named sends this header.
const EXACT_MODEL_HEADER = "x-exact-model";

function stripHopByHopHeaders(headers) {
	const clean = { ...headers };
	delete clean.connection;
	delete clean["keep-alive"];
	delete clean["proxy-connection"];
	delete clean["transfer-encoding"];
	return clean;
}

function writeUpstreamError(res, prefix, err) {
	writeJson(res, 502, {
		error: {
			message: `${prefix}: ${err instanceof Error ? err.message : String(err)}`,
			type: "upstream_error",
		},
	});
}

function parseJsonRequestModel(method, body) {
	if (method !== "POST" || body.length === 0) {
		return null;
	}
	try {
		const parsed = JSON.parse(body.toString("utf8"));
		if (
			parsed &&
			typeof parsed === "object" &&
			!Array.isArray(parsed) &&
			typeof parsed.model === "string" &&
			parsed.model.length > 0
		) {
			return parsed;
		}
	} catch {
		return null;
	}
	return null;
}

export function createSurplusGateServer({
	upstreamUrl = "https://api.surplusintelligence.ai",
	configPath = join(homedir(), ".cli-proxy-api", "config.yaml"),
	staticPools = null,
	maxFallbacks = 5,
	cooldownMs = 30000,
	maxCooldownMs = Math.max(cooldownMs, 300000),
	reloadIntervalMs = 5000,
	upstreamTimeoutMs = 300000,
	now = () => Date.now(),
} = {}) {
	if (!Number.isInteger(maxFallbacks) || maxFallbacks < 0) {
		throw new RangeError("maxFallbacks must be a non-negative integer");
	}

	const upstreamOrigin = new URL(upstreamUrl);
	const isHttps = upstreamOrigin.protocol === "https:";
	const transport = isHttps ? https : http;
	const agent = new transport.Agent({
		keepAlive: true,
		maxSockets: 256,
	});
	const store = new SurplusPoolStore({
		configPath,
		staticPools,
		reloadIntervalMs,
		cooldownMs,
		maxCooldownMs,
		now,
	});

	const stats = {
		totalRequests: 0,
		totalDirectOk: 0,
		totalRetryable503: 0,
		totalFailoverSuccess: 0,
		totalFailoverExhausted: 0,
		totalExactModelUnavailable: 0,
		totalUnflooredUnavailable: 0,
		totalSkippedCooledPrimary: 0,
		totalUpstream429: 0,
		totalUpstream402: 0,
		totalUpstream404MinDiscount: 0,
	};

	const recentBuckets = new Map();
	const recent429Samples = [];

	const pruneRecentBuckets = (currentSec) => {
		const minSec = currentSec - RECENT_WINDOW_SECONDS + 1;
		for (const sec of recentBuckets.keys()) {
			if (sec < minSec) {
				recentBuckets.delete(sec);
			}
		}
	};

	const recordRecent = (field, poolKey = null) => {
		const bucketSec = Math.floor(now() / 1000);
		pruneRecentBuckets(bucketSec);
		let bucket = recentBuckets.get(bucketSec);
		if (!bucket) {
			bucket = {
				upstream429: 0,
				upstream429ByPool: {},
				upstream402: 0,
				upstream404MinDiscount: 0,
				retryable503: 0,
			};
			recentBuckets.set(bucketSec, bucket);
		}
		bucket[field] += 1;
		if (field === "upstream429") {
			const pool = poolKey || "unknown";
			bucket.upstream429ByPool[pool] = (bucket.upstream429ByPool[pool] ?? 0) + 1;
		}
	};

	const record429Sample = ({ pool, model, retryAfter, bodyText }) => {
		recent429Samples.push(
			buildRedacted429Sample({
				nowMs: now(),
				pool,
				model,
				retryAfter,
				bodyText,
			}),
		);
		if (recent429Samples.length > MAX_429_SAMPLES) {
			recent429Samples.shift();
		}
	};

	const snapshotRecent10m = () => {
		const bucketSec = Math.floor(now() / 1000);
		pruneRecentBuckets(bucketSec);
		const totals = {
			upstream429: 0,
			upstream429ByPool: {},
			upstream402: 0,
			upstream404MinDiscount: 0,
			retryable503: 0,
		};
		for (const bucket of recentBuckets.values()) {
			totals.upstream429 += bucket.upstream429;
			totals.upstream402 += bucket.upstream402;
			totals.upstream404MinDiscount += bucket.upstream404MinDiscount;
			totals.retryable503 += bucket.retryable503;
			for (const [pool, count] of Object.entries(bucket.upstream429ByPool)) {
				totals.upstream429ByPool[pool] = (totals.upstream429ByPool[pool] ?? 0) + count;
			}
		}
		return totals;
	};

	const recordUpstreamStatus = (statusCode, poolKey = null) => {
		if (statusCode === 429) {
			stats.totalUpstream429 += 1;
			recordRecent("upstream429", poolKey);
		} else if (statusCode === 402) {
			stats.totalUpstream402 += 1;
			recordRecent("upstream402");
		} else if (statusCode === 404) {
			stats.totalUpstream404MinDiscount += 1;
			recordRecent("upstream404MinDiscount");
		}
	};

	const sendUpstreamAttempt = ({
		method,
		targetUrl,
		reqHeaders,
		payload,
		signal,
	}) =>
		new Promise((resolve, reject) => {
			if (signal.aborted) {
				reject(new Error("Client aborted"));
				return;
			}
			const headers = stripHopByHopHeaders(reqHeaders);
			delete headers[EXACT_MODEL_HEADER];
			headers.host = targetUrl.host;
			if (payload.length > 0 || method === "POST" || method === "PUT" || method === "PATCH") {
				headers["content-length"] = String(payload.length);
			} else {
				delete headers["content-length"];
			}

			let settled = false;
			const upstreamReq = transport.request(
				targetUrl,
				{
					method,
					headers,
					agent,
				},
				(upstreamRes) => {
					if (settled) {
						upstreamRes.resume();
						return;
					}
					settled = true;
					signal.removeEventListener("abort", onAbort);
					resolve({ upstreamReq, upstreamRes });
				},
			);

			upstreamReq.setTimeout(upstreamTimeoutMs, () => {
				upstreamReq.destroy(new Error("Upstream request timed out"));
			});

			const onAbort = () => {
				upstreamReq.destroy();
				if (!settled) {
					settled = true;
					reject(new Error("Client aborted"));
				}
			};
			signal.addEventListener("abort", onAbort, { once: true });

			upstreamReq.once("error", (err) => {
				signal.removeEventListener("abort", onAbort);
				if (!settled) {
					settled = true;
					reject(err);
				}
			});

			upstreamReq.end(payload);
		});

	const pipeUpstreamToClient = (
		upstreamRes,
		res,
		signal,
		extraHeaders = {},
		upstreamPath = "",
	) => {
		const statusCode = upstreamRes.statusCode ?? 502;
		const resHeaders = {
			...stripHopByHopHeaders(upstreamRes.headers),
			...extraHeaders,
		};
		const normalizesChatStream =
			statusCode === 200 &&
			CHAT_COMPLETIONS_PATH_RE.test(upstreamPath) &&
			/^text\/event-stream\b/i.test(upstreamRes.headers["content-type"] ?? "") &&
			/^(?:identity)?$/i.test(upstreamRes.headers["content-encoding"] ?? "");
		if (normalizesChatStream) delete resHeaders["content-length"];
		res.writeHead(statusCode, resHeaders);
		res.flushHeaders();

		const onAbort = () => {
			upstreamRes.destroy();
		};
		if (signal.aborted) {
			upstreamRes.destroy();
			return;
		}
		signal.addEventListener("abort", onAbort, { once: true });
		upstreamRes.once("close", () => {
			signal.removeEventListener("abort", onAbort);
		});
		upstreamRes.once("error", (err) => {
			signal.removeEventListener("abort", onAbort);
			if (!res.writableEnded) {
				res.destroy(err);
			}
		});

		if (normalizesChatStream) {
			upstreamRes.pipe(createChatStreamNormalizer()).pipe(res);
			return;
		}
		upstreamRes.pipe(res);
	};

	// CLIProxyAPI cools the model for every client when it reads a Surplus supply
	// code, so an exact-model caller gets a 503 without one.
	const writeExactModelUnavailable = (res, model) => {
		stats.totalExactModelUnavailable += 1;
		writeJson(res, 503, {
			error: {
				code: "no_capacity",
				message: `No capacity for ${model}`,
				type: "upstream_error",
			},
		});
	};

	// Clients give up on a 404 but keep retrying a 503, and lane monitors look for
	// "Service Unavailable" in the retry notice. A Retry-After would make
	// CLIProxyAPI cool the model for every client.
	const writeUnflooredUnavailable = (res) => {
		stats.totalUnflooredUnavailable += 1;
		writeJson(res, 503, {
			error: {
				code: "no_capacity",
				message: "Service Unavailable: Model unavailable at the desired price.",
				type: "upstream_error",
			},
		});
	};

	const server = http.createServer(async (req, res) => {
		const reqUrl = req.url || "/";
		if (req.method === "GET" && (reqUrl === "/healthz" || reqUrl.startsWith("/healthz?"))) {
			const snap = store.snapshot();
			writeJson(res, 200, {
				ok: true,
				maxFallbacks,
				cooldownMs,
				maxCooldownMs: store.maxCooldownMs,
				...snap,
				stats: { ...stats },
				recent10m: snapshotRecent10m(),
				recent429Samples: recent429Samples.map((sample) => ({ ...sample })),
			});
			return;
		}

		stats.totalRequests += 1;

		const abortController = new AbortController();
		res.once("close", () => {
			if (!res.writableEnded && !abortController.signal.aborted) {
				abortController.abort();
			}
		});

		let body;
		try {
			body = await readBody(req);
		} catch {
			return;
		}
		if (abortController.signal.aborted) {
			return;
		}

		const route = parseSurplusRoute(reqUrl);
		const targetUrl = new URL(route ? route.upstreamPath : reqUrl, upstreamOrigin);
		const parsedBody = route ? parseJsonRequestModel(req.method, body) : null;

		if (!route || !parsedBody) {
			const isUnfloored = req.method === "POST" && UNFLOORED_PATH_RE.test(reqUrl);
			try {
				const { upstreamRes } = await sendUpstreamAttempt({
					method: req.method,
					targetUrl,
					// A compressed refusal could not be matched below.
					reqHeaders: isUnfloored
						? { ...req.headers, "accept-encoding": "identity" }
						: req.headers,
					payload: body,
					signal: abortController.signal,
				});
				const statusCode = upstreamRes.statusCode ?? 502;
				const poolKey = route ? route.poolKey : "unknown";
				const mayRefuseSupply = isUnfloored && (statusCode === 404 || statusCode === 503);
				if (statusCode === 429 || mayRefuseSupply) {
					let buffered;
					try {
						buffered = await readBoundedResponse(upstreamRes, MAX_ERROR_BODY_BYTES);
					} catch (err) {
						if (abortController.signal.aborted) {
							return;
						}
						writeUpstreamError(res, "Upstream response failed", err);
						return;
					}
					const bodyText = buffered.buffer.toString("utf8");
					recordUpstreamStatus(statusCode, poolKey);
					if (statusCode === 429) {
						record429Sample({
							pool: poolKey,
							model: null,
							retryAfter: upstreamRes.headers["retry-after"],
							bodyText,
						});
					} else if (!buffered.exceeded && isUnflooredSupplyRefusal(statusCode, bodyText)) {
						writeUnflooredUnavailable(res);
						return;
					}
					if (buffered.exceeded) {
						upstreamRes.unshift(buffered.buffer);
						pipeUpstreamToClient(upstreamRes, res, abortController.signal);
						return;
					}
					res.writeHead(statusCode, {
						...stripHopByHopHeaders(upstreamRes.headers),
						"content-length": String(buffered.buffer.length),
					});
					res.end(buffered.buffer);
					return;
				}
				recordUpstreamStatus(statusCode, poolKey);
				pipeUpstreamToClient(upstreamRes, res, abortController.signal);
			} catch (err) {
				if (abortController.signal.aborted) {
					return;
				}
				writeUpstreamError(res, "Upstream request failed", err);
			}
			return;
		}

		const requestedModel = parsedBody.model;
		const exactModel = req.headers[EXACT_MODEL_HEADER] === "true";
		const fallbacks = exactModel
			? []
			: store.selectFallbacks(route.poolKey, requestedModel, maxFallbacks);
		const primaryCooled = store.isCooled(route.poolKey, requestedModel);
		let attemptModels;
		let skippedCooledPrimary = false;
		if (primaryCooled && fallbacks.length > 0) {
			attemptModels = fallbacks;
			skippedCooledPrimary = true;
			stats.totalSkippedCooledPrimary += 1;
		} else {
			attemptModels = [requestedModel, ...fallbacks];
		}

		let lastFailure = null;

		for (let i = 0; i < attemptModels.length; i += 1) {
			if (abortController.signal.aborted) {
				return;
			}
			const attemptModel = attemptModels[i];
			const isFallback = attemptModel !== requestedModel;
			const hasMoreAttempts = i + 1 < attemptModels.length;
			// A skipped cooled primary counts as one failover.
			const failoverAttempts = String(skippedCooledPrimary ? i + 1 : i);
			const payload = isFallback
				? Buffer.from(JSON.stringify({ ...parsedBody, model: attemptModel }), "utf8")
				: body;

			let upstreamRes;
			try {
				({ upstreamRes } = await sendUpstreamAttempt({
					method: req.method,
					targetUrl,
					reqHeaders: req.headers,
					payload,
					signal: abortController.signal,
				}));
			} catch (err) {
				if (abortController.signal.aborted) {
					return;
				}
				writeUpstreamError(res, "Upstream request failed", err);
				return;
			}

			const statusCode = upstreamRes.statusCode ?? 502;
			if (statusCode === 503) {
				let buffered;
				try {
					buffered = await readBoundedResponse(upstreamRes, MAX_ERROR_BODY_BYTES);
				} catch (err) {
					if (abortController.signal.aborted) {
						return;
					}
					writeUpstreamError(res, "Upstream response failed", err);
					return;
				}

				if (buffered.exceeded) {
					const resHeaders = stripHopByHopHeaders(upstreamRes.headers);
					res.writeHead(statusCode, resHeaders);
					res.write(buffered.buffer);
					upstreamRes.resume();
					upstreamRes.pipe(res);
					return;
				}

				const bodyText = buffered.buffer.toString("utf8");
				if (isRetryableCapacity503(statusCode, bodyText)) {
					stats.totalRetryable503 += 1;
					recordRecent("retryable503");
					if (exactModel) {
						writeExactModelUnavailable(res, requestedModel);
						return;
					}
					store.markCooled(route.poolKey, attemptModel, { exponential: false });
					lastFailure = {
						statusCode,
						headers: upstreamRes.headers,
						buffer: buffered.buffer,
					};
					if (hasMoreAttempts) {
						continue;
					}
					// Exhausted all fallback candidates.
					stats.totalFailoverExhausted += 1;
					const exhaustedHeaders = {
						...stripHopByHopHeaders(lastFailure.headers),
						"content-length": String(lastFailure.buffer.length),
						"x-surplus-requested-model": requestedModel,
						"x-surplus-failover-attempts": failoverAttempts,
						"x-surplus-failover-exhausted": "true",
					};
					res.writeHead(lastFailure.statusCode, exhaustedHeaders);
					res.end(lastFailure.buffer);
					return;
				}

				// Non-capacity 503: return directly without failing over.
				const passthroughHeaders = {
					...stripHopByHopHeaders(upstreamRes.headers),
					"content-length": String(buffered.buffer.length),
					"x-surplus-served-model": attemptModel,
				};
				if (isFallback) {
					passthroughHeaders["x-surplus-failover-from"] = requestedModel;
					passthroughHeaders["x-surplus-failover-attempts"] = failoverAttempts;
				}
				res.writeHead(statusCode, passthroughHeaders);
				res.end(buffered.buffer);
				return;
			}

			if (statusCode === 429) {
				let buffered;
				try {
					buffered = await readBoundedResponse(upstreamRes, MAX_ERROR_BODY_BYTES);
				} catch (err) {
					if (abortController.signal.aborted) {
						return;
					}
					writeUpstreamError(res, "Upstream response failed", err);
					return;
				}

				const bodyText = buffered.buffer.toString("utf8");
				recordUpstreamStatus(429, route.poolKey);
				record429Sample({
					pool: route.poolKey,
					model: attemptModel,
					retryAfter: upstreamRes.headers["retry-after"],
					bodyText,
				});

				if (buffered.exceeded) {
					const resHeaders = stripHopByHopHeaders(upstreamRes.headers);
					res.writeHead(statusCode, resHeaders);
					res.write(buffered.buffer);
					upstreamRes.resume();
					upstreamRes.pipe(res);
					return;
				}

				if (isRetryableUpstreamProvider429(statusCode, bodyText)) {
					if (exactModel) {
						writeExactModelUnavailable(res, requestedModel);
						return;
					}
					store.markCooled(route.poolKey, attemptModel, { exponential: false });
					lastFailure = {
						statusCode,
						headers: upstreamRes.headers,
						buffer: buffered.buffer,
					};
					if (hasMoreAttempts) {
						continue;
					}
					stats.totalFailoverExhausted += 1;
					const exhaustedHeaders = {
						...stripHopByHopHeaders(lastFailure.headers),
						"content-length": String(lastFailure.buffer.length),
						"x-surplus-requested-model": requestedModel,
						"x-surplus-failover-attempts": failoverAttempts,
						"x-surplus-failover-exhausted": "true",
					};
					res.writeHead(lastFailure.statusCode, exhaustedHeaders);
					res.end(lastFailure.buffer);
					return;
				}

				// Key/account rate limit or ambiguous 429: return directly without retrying.
				const passthroughHeaders = {
					...stripHopByHopHeaders(upstreamRes.headers),
					"content-length": String(buffered.buffer.length),
					"x-surplus-served-model": attemptModel,
				};
				if (isFallback) {
					passthroughHeaders["x-surplus-failover-from"] = requestedModel;
					passthroughHeaders["x-surplus-failover-attempts"] = failoverAttempts;
				}
				res.writeHead(statusCode, passthroughHeaders);
				res.end(buffered.buffer);
				return;
			}

			// Non-503/429 response (2xx stream, 4xx, etc.): stream immediately without
			// buffering the body.
			recordUpstreamStatus(statusCode, route.poolKey);
			if (statusCode >= 200 && statusCode < 300) {
				store.markHealthy(route.poolKey, attemptModel);
			} else if (statusCode === 404 && !exactModel) {
				store.markCooled(route.poolKey, attemptModel, { exponential: true });
			}
			const extraHeaders = {
				"x-surplus-served-model": attemptModel,
			};
			if (isFallback) {
				extraHeaders["x-surplus-failover-from"] = requestedModel;
				extraHeaders["x-surplus-failover-attempts"] = failoverAttempts;
				if (statusCode >= 200 && statusCode < 400) {
					stats.totalFailoverSuccess += 1;
				}
			} else if (statusCode >= 200 && statusCode < 400) {
				stats.totalDirectOk += 1;
			}
			pipeUpstreamToClient(
				upstreamRes,
				res,
				abortController.signal,
				extraHeaders,
				route.upstreamPath,
			);
			return;
		}
	});

	server.on("close", () => {
		agent.destroy();
	});

	return { server, store, stats };
}

function main() {
	const host = process.env.SURPLUS_GATE_HOST || "127.0.0.1";
	const port = parseIntEnv("SURPLUS_GATE_PORT", 8320);
	const upstreamUrl =
		process.env.SURPLUS_UPSTREAM_URL || "https://api.surplusintelligence.ai";
	const configPath =
		process.env.SURPLUS_GATE_CONFIG_PATH ||
		join(homedir(), ".cli-proxy-api", "config.yaml");
	const maxFallbacks = parseIntEnv("SURPLUS_GATE_MAX_FALLBACKS", 5);
	const cooldownMs = parseIntEnv("SURPLUS_GATE_COOLDOWN_MS", 30000);
	const maxCooldownMs = parseIntEnv(
		"SURPLUS_GATE_MAX_COOLDOWN_MS",
		Math.max(cooldownMs, 300000),
	);
	const reloadIntervalMs = parseIntEnv("SURPLUS_GATE_RELOAD_INTERVAL_MS", 5000);
	const upstreamTimeoutMs = parseIntEnv("SURPLUS_GATE_UPSTREAM_TIMEOUT_MS", 300000);

	const { server } = createSurplusGateServer({
		upstreamUrl,
		configPath,
		maxFallbacks,
		cooldownMs,
		maxCooldownMs,
		reloadIntervalMs,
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
			`surplus-gate listening on http://${host}:${port} -> ${upstreamUrl} (maxFallbacks=${maxFallbacks}, cooldownMs=${cooldownMs}, maxCooldownMs=${maxCooldownMs}, reloadIntervalMs=${reloadIntervalMs}, configPath=${configPath})\n`,
		);
	});
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
	main();
}
