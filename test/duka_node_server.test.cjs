'use strict';

const assert = require('node:assert/strict');
const { test, after } = require('node:test');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');
const { EventEmitter } = require('node:events');
const { execFileSync } = require('node:child_process');

const project = path.resolve(__dirname, '..');
const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'tvx-duka-test-'));
after(() => fs.rmSync(fixture, { recursive: true, force: true }));
// Test the exact package and metadata shipped in the APK.
execFileSync('unzip', ['-q', path.join(project, 'assets/dukascopy/node_modules.zip'), '-d', fixture]);
const provider = require(path.join(fixture, 'node_modules/dukascopy-node'));
const catalog = JSON.parse(fs.readFileSync(path.join(project, 'assets/catalog.json'), 'utf8'));

function runtime() {
  let handler;
  const calls = [];
  vm.runInNewContext(fs.readFileSync(path.join(project, 'assets/dukascopy/server.cjs'), 'utf8'), {
    Buffer, Date,
    process: { env: { TVX_NODE_DIR: fixture, TVX_NODE_TOKEN: 'test-token' } },
    require(name) {
      if (name === 'node:http') return { createServer(callback) { handler = callback; return { listen() {} }; } };
      if (name === 'dukascopy-node') return {
        instrumentMetaData: provider.instrumentMetaData,
        async getHistoricalRates(config) {
          calls.push(config);
          const timestamp = config.dates.from.getTime();
          return config.timeframe === 'tick'
            ? [{ timestamp, bidPrice: 100, bidVolume: 2 }]
            : [{ timestamp, open: 100, high: 102, low: 99, close: 101, volume: 2 }];
        },
      };
      return require(name);
    },
  });
  return {
    calls,
    async post(url, body) {
      const req = new EventEmitter();
      Object.assign(req, { method: 'POST', url, headers: { authorization: 'Bearer test-token' }, setEncoding() {} });
      let status, value;
      const pending = handler(req, {
        writeHead(code) { status = code; },
        end(raw) { value = JSON.parse(raw); },
      });
      req.emit('data', JSON.stringify(body));
      req.emit('end');
      await pending;
      return { status, value };
    },
  };
}

test('every shipped catalog code resolves for history and live tick requests', async () => {
  const server = runtime();
  const now = Date.now();
  for (const [id, , code] of catalog) {
    const history = await server.post('/history', { instrument: code, kind: 'minute', from: now - 60000, to: now });
    assert.equal(history.status, 200, `${id}: ${code}: ${JSON.stringify(history.value)}`);
    assert.equal(server.calls.at(-1).instrument, id, `${code} must map to the provider ID`);
    assert.equal(history.value.rows.length, 1);
    const ticks = await server.post('/ticks', { instrument: code, from: now - 60000, to: now });
    assert.equal(ticks.status, 200, `${id}: ${code}: ${JSON.stringify(ticks.value)}`);
    assert.equal(server.calls.at(-1).instrument, id);
    assert.equal(ticks.value.length, 1);
  }
  assert.equal(server.calls.length, catalog.length * 2);
});

test('provider IDs remain supported and malformed instruments never reach the provider', async () => {
  const server = runtime();
  const body = { instrument: 'xauusd', kind: 'day', from: 1735689600000, to: 1735776000000 };
  assert.equal((await server.post('/history', body)).status, 200);
  assert.equal(server.calls.at(-1).instrument, 'xauusd');
  for (const instrument of ['', '../XAU-USD', 'XAU/USD', 'XAU USD', 'x'.repeat(65), null]) {
    const response = await server.post('/history', { ...body, instrument });
    assert.equal(response.status, 502);
    assert.match(response.value.error, /Invalid Dukascopy instrument/);
  }
  assert.equal(server.calls.length, 1);
});
