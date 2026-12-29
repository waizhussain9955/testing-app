// StreamMax backend Worker (Phase 3/4) — READY TO DEPLOY, not deployed.
//
// What it does once Abdul deploys it (see ../README.md) and pastes
// the Worker URL into servers.json `backend.workersUrl`:
//   GET  /config   -> servers.json, edge-cached, with the health
//                     fields merged from KV report aggregates when
//                     KV is bound. Falls back GitHub raw -> mirror
//                     -> last KV copy, so one dead source cannot
//                     freeze the app server list.
//   GET  /health   -> small JSON summary (source, cache age,
//                     report totals). No secrets, safe to open.
//   POST /report   -> anonymous phone reports (server/lang/region/
//                     device/event only, no title, no user id).
//                     Aggregated in KV by day+server+lang+region+
//                     device. Without KV bound it validates and
//                     accepts, storing nothing (still 200, so the
//                     app queue drains instead of retrying forever).
//   GET  /scores   -> aggregated report scores from KV (empty
//                     object when KV is not bound yet).
//
// Free-tier friendly: one Worker, Cache API, optional KV.
// No account data, no API keys in code. Optional env vars:
//   CONFIG_URL   primary servers.json URL (default GitHub raw)
//   MIRROR_URL   second source (default jsDelivr mirror)
//   REPORT_TOKEN optional shared token; when set, /report needs
//                header `x-report-token`. Leave unset for now:
//                reports are anonymous aggregates, rate-limited
//                by validation + batch cap below.

const DEFAULT_CONFIG_URL =
  'https://raw.githubusercontent.com/waizhussain9955/testing-app/main/servers.json';
const DEFAULT_MIRROR_URL =
  'https://cdn.jsdelivr.net/gh/waizhussain9955/testing-app@main/servers.json';
const CONFIG_CACHE_SECONDS = 300; // edge cache: 5 min
const MAX_REPORTS_PER_BATCH = 50;
const EVENTS = new Set(['success', 'fail', 'ads', 'slow']);

function json(body, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Access-Control-Allow-Origin': '*',
      ...extraHeaders,
    },
  });
}

function validConfig(text) {
  try {
    const parsed = JSON.parse(text);
    return (
      parsed &&
      typeof parsed === 'object' &&
      Array.isArray(parsed.servers) &&
      parsed.servers.length > 0 &&
      parsed.servers.some((s) => s && s.enabled !== false && s.status !== 'dead')
    );
  } catch {
    return false;
  }
}

async function fetchConfigText(env) {
  const sources = [
    env.CONFIG_URL || DEFAULT_CONFIG_URL,
    env.MIRROR_URL || DEFAULT_MIRROR_URL,
  ];
  for (const url of sources) {
    try {
      const res = await fetch(url, {
        headers: { 'User-Agent': 'StreamMax-Worker/1.0' },
        cf: { cacheTtl: CONFIG_CACHE_SECONDS, cacheEverything: true },
      });
      if (!res.ok) continue;
      const text = await res.text();
      if (validConfig(text)) return { text, source: url };
    } catch {
      // try next source
    }
  }
  return null;
}

// Merge KV report aggregates into each server as `reportScore`
// (extra field; old app versions ignore unknown fields). A server
// phones keep failing gets a visible penalty the app can use in
// a later ranking round; nothing is hidden from here alone.
async function mergeReportScores(env, config) {
  if (!env.SCORES) return config;
  try {
    const raw = await env.SCORES.get('aggregates');
    if (!raw) return config;
    const aggregates = JSON.parse(raw);
    for (const server of config.servers) {
      let success = 0, fail = 0, ads = 0, slow = 0;
      for (const [key, counts] of Object.entries(aggregates)) {
        const parts = key.split('|'); // day|server|lang|region|device
        if (parts[1] !== server.id) continue;
        success += counts.success || 0;
        fail += counts.fail || 0;
        ads += counts.ads || 0;
        slow += counts.slow || 0;
      }
      const total = success + fail + ads + slow;
      if (total >= 5) {
        server.reportScore = {
          total,
          successRate: Math.round((success / total) * 100) / 100,
          fail, ads, slow,
        };
      }
    }
  } catch {
    // KV trouble must never break /config.
  }
  return config;
}

async function handleConfig(request, env, ctx) {
  const cache = caches.default;
  const cacheKey = new Request(new URL('/config', request.url), request);
  const cached = await cache.match(cacheKey);
  if (cached) return cached;

  const fetched = await fetchConfigText(env);
  let text = fetched?.text;
  let source = fetched?.source;
  if (!text && env.SCORES) {
    // Last good copy in KV: GitHub + mirror both down.
    text = await env.SCORES.get('last-good-config');
    if (text && validConfig(text)) source = 'kv-last-good';
    else text = null;
  }
  if (!text) {
    return json({ error: 'config unavailable from all sources' }, 502);
  }
  if (env.SCORES && source !== 'kv-last-good') {
    ctx.waitUntil(env.SCORES.put('last-good-config', text));
  }
  const config = await mergeReportScores(env, JSON.parse(text));
  const response = json(config, 200, {
    'Cache-Control': `public, max-age=${CONFIG_CACHE_SECONDS}`,
    'X-Config-Source': source || 'unknown',
  });
  ctx.waitUntil(cache.put(cacheKey, response.clone()));
  return response;
}

function cleanField(value, maxLen, pattern) {
  if (typeof value !== 'string') return null;
  const t = value.trim();
  if (!t || t.length > maxLen || !pattern.test(t)) return null;
  return t;
}

function validateReport(r) {
  if (!r || typeof r !== 'object') return null;
  const server = cleanField(r.server, 40, /^[a-z0-9][a-z0-9-]*$/i);
  const lang = r.lang === 'hi' || r.lang === 'en' ? r.lang : null;
  const region = cleanField(r.region, 8, /^[A-Za-z]+$/) || 'UNKNOWN';
  const device =
    cleanField(r.device, 12, /^[a-z]+$/i)?.toLowerCase() || 'phone';
  const event = EVENTS.has(r.event) ? r.event : null;
  if (!server || !lang || !event) return null;
  return { server: server.toLowerCase(), lang, region: region.toUpperCase(), device, event };
}

async function handleReport(request, env) {
  if (env.REPORT_TOKEN) {
    if (request.headers.get('x-report-token') !== env.REPORT_TOKEN) {
      return json({ error: 'unauthorized' }, 401);
    }
  }
  let body;
  try {
    body = await request.json();
  } catch {
    return json({ error: 'invalid json' }, 400);
  }
  const reports = Array.isArray(body?.reports) ? body.reports : [body];
  if (reports.length > MAX_REPORTS_PER_BATCH) {
    return json({ error: 'batch too large' }, 413);
  }
  const valid = reports.map(validateReport).filter(Boolean);
  if (valid.length === 0) return json({ error: 'no valid reports' }, 400);

  if (env.SCORES) {
    const day = new Date().toISOString().slice(0, 10);
    const raw = await env.SCORES.get('aggregates');
    const aggregates = raw ? JSON.parse(raw) : {};
    for (const r of valid) {
      const key = `${day}|${r.server}|${r.lang}|${r.region}|${r.device}`;
      aggregates[key] = aggregates[key] || { success: 0, fail: 0, ads: 0, slow: 0 };
      aggregates[key][r.event]++;
    }
    // Keep 30 days of day-buckets, drop older keys.
    const cutoff = new Date(Date.now() - 30 * 864e5).toISOString().slice(0, 10);
    for (const key of Object.keys(aggregates)) {
      if (key.slice(0, 10) < cutoff) delete aggregates[key];
    }
    await env.SCORES.put('aggregates', JSON.stringify(aggregates));
  }
  return json({ accepted: valid.length, stored: Boolean(env.SCORES) });
}

async function handleScores(env) {
  if (!env.SCORES) return json({ aggregates: {}, note: 'KV not bound yet' });
  const raw = await env.SCORES.get('aggregates');
  return json({ aggregates: raw ? JSON.parse(raw) : {} });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (request.method === 'OPTIONS') {
      return new Response(null, {
        headers: {
          'Access-Control-Allow-Origin': '*',
          'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
          'Access-Control-Allow-Headers': 'Content-Type, x-report-token',
        },
      });
    }
    if (url.pathname === '/config' && request.method === 'GET') {
      return handleConfig(request, env, ctx);
    }
    if (url.pathname === '/report' && request.method === 'POST') {
      return handleReport(request, env);
    }
    if (url.pathname === '/scores' && request.method === 'GET') {
      return handleScores(env);
    }
    if (url.pathname === '/health' && request.method === 'GET') {
      return json({
        ok: true,
        service: 'streammax-backend',
        kvBound: Boolean(env.SCORES),
        configSources: [
          env.CONFIG_URL || DEFAULT_CONFIG_URL,
          env.MIRROR_URL || DEFAULT_MIRROR_URL,
        ],
        endpoints: ['/config', '/report', '/scores', '/health'],
      });
    }
    return json({ error: 'not found' }, 404);
  },
};

// Exported for node tests (workers/test/worker.test.mjs).
export { validConfig, validateReport, mergeReportScores };
