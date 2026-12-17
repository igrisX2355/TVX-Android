'use strict';

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { getHistoricalRates, instrumentMetaData } = require('dukascopy-node');
const instrumentByCode = new Map(Object.entries(instrumentMetaData).map(([id, metadata]) => [metadata.code.toUpperCase(), id]));

const root = process.env.TVX_NODE_DIR;
const token = process.env.TVX_NODE_TOKEN;
const readyPath = path.join(root, 'dukascopy-ready.json');

function json(res, status, value) {
  const body = JSON.stringify(value);
  res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
  res.end(body);
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let body = '';
    req.setEncoding('utf8');
    req.on('data', chunk => {
      body += chunk;
      if (Buffer.byteLength(body) > 32768) {
        reject(new Error('Request is too large'));
        req.destroy();
      }
    });
    req.on('end', () => {
      try { resolve(JSON.parse(body)); } catch { reject(new Error('Invalid JSON request')); }
    });
    req.on('error', reject);
  });
}

function assertRange(body) {
  // Dukascopy catalog codes contain hyphens and, for equities/indices, dots
  // (for example XAU-USD and AAPL.US-USD). Keep the allowlist narrow while
  // accepting the provider's actual code format.
  if (typeof body.instrument !== 'string' || !/^[A-Za-z0-9_.-]{3,64}$/.test(body.instrument)) throw new Error('Invalid Dukascopy instrument');
  if (!Number.isSafeInteger(body.from) || !Number.isSafeInteger(body.to) || body.from < 0 || body.to <= body.from) throw new Error('Invalid Dukascopy time range');
}

async function fetchRates(body, timeframe) {
  assertRange(body);
  return getHistoricalRates({
    instrument: instrumentByCode.get(body.instrument.toUpperCase()) || body.instrument.toLowerCase(),
    dates: { from: new Date(body.from), to: new Date(body.to) },
    timeframe,
    format: 'json',
    priceType: 'bid',
    volumes: true,
    volumeUnits: 'units',
    ignoreFlats: false,
    batchSize: 5,
    requestIntervalMs: 50,
    retryCount: 2,
    rateLimitRetryCount: 2,
    useCache: false,
    wafMode: 'off',
  });
}

const server = http.createServer(async (req, res) => {
  if (req.method === 'GET' && req.url === '/health') return json(res, 200, { ready: true });
  if (req.method !== 'POST' || !['/history', '/ticks'].includes(req.url)) return json(res, 404, { error: 'Not found' });
  if (req.headers.authorization !== 'Bearer ' + token) return json(res, 401, { error: 'Unauthorized' });
  try {
    const body = await readBody(req);
    if (req.url === '/history') {
      const timeframe = ({ minute: 'm1', hour: 'h1', day: 'd1', tick: 'tick' })[body.kind];
      if (!timeframe) throw new Error('Invalid Dukascopy history kind');
      const rates = await fetchRates(body, timeframe);
      const rows = timeframe === 'tick'
        ? rates.map(t => [Number(t.timestamp), Number(t.bidPrice), Number(t.bidVolume || 0)])
            .filter(t => t[0] >= body.from && t[0] < body.to && Number.isFinite(t[1]) && t[1] > 0 && Number.isFinite(t[2]) && t[2] >= 0)
            .map(([ms, bid, volume]) => [ms, bid, bid, bid, bid, volume])
        : rates.map(b => [Number(b.timestamp), Number(b.open), Number(b.high), Number(b.low), Number(b.close), Number(b.volume || 0)])
            .filter(r => r.every(Number.isFinite) && r[0] >= body.from && r[0] < body.to);
      return json(res, 200, { rows });
    }
    const now = Date.now();
    assertRange(body);
    const from = Math.max(body.from + 1, now - 300000);
    if (from >= now) return json(res, 200, []);
    const rates = await fetchRates({ ...body, from, to: now + 1 }, 'tick');
    const ticks = rates.map(t => [Number(t.timestamp), Number(t.bidPrice), Number(t.bidVolume || 0)])
      .filter(t => Number.isFinite(t[0]) && t[0] > body.from && t[0] <= now && Number.isFinite(t[1]) && t[1] > 0 && Number.isFinite(t[2]) && t[2] >= 0)
      .sort((a, b) => a[0] - b[0]);
    return json(res, 200, ticks);
  } catch (error) {
    return json(res, 502, { error: String(error && error.message || error).slice(0, 1000) });
  }
});

server.listen(0, '127.0.0.1', () => {
  const address = server.address();
  const temporary = readyPath + '.tmp';
  fs.writeFileSync(temporary, JSON.stringify({ port: address.port }));
  fs.renameSync(temporary, readyPath);
});
