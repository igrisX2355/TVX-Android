const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const bars = [10, 12, 14, 16].map((price, i) =>
  [1704067200 + i * 60, price - 1, price + 2, price - 2, price, i + 100]);
const prefix = '//@version=6\nindicator("Example")\n';

// V8 fixture for the packaged scripts, using only trusted test cases.
async function evaluate(source, data = bars, options = {}) {
  const context = vm.createContext({ android: {} });
  const code = ['pinets.min.browser.js', 'runtime.js']
    .map(file => readFileSync(join(__dirname, '../assets/pine', file), 'utf8')).join('\n');
  const input = JSON.stringify({source, bars: data, ...options});
  const result = await vm.runInContext(`"use strict";\n${code}\nrunIndicator(JSON.parse(${JSON.stringify(input)}))`, context, { timeout: 5000 });
  assert.equal(vm.runInContext('typeof android', context), 'undefined');
  return JSON.parse(result);
}

async function run(...args) {
  const result = await evaluate(...args);
  return result.error ? result : { plots: result.plots };
}

test('compile discovers input descriptors without running a bar', async () => {
  const result = await evaluate(prefix + `n = input.int(2, "Length", minval=1, group="MA")
src = input.source(close, "Price")
runtime.error("Do not execute")`, [], {action: 'compile'});
  assert.equal(result.inputs[0].minval, 1);
  assert.equal(result.inputs[0].group, 'MA');
  assert.equal(result.inputs[1].defval, 'close');
  assert.ok(result.inputs[1].options.includes('high'));
  assert.match((await evaluate(prefix + 'plot(', [], {action: 'compile'})).error, /3:6/);
  assert.match((await evaluate('//@version=6\nstrategy("x")', [], {action:'compile'})).error, /strateg/i);
});

test('typed overrides use native source series and validate numeric ranges and options', async () => {
  const source = prefix + `n = input.int(2, "Length", minval=1)
src = input.source(close, "Source")
show = input.bool(false, "Show")
plot(show ? ta.sma(src, n) : na, "MA")`;
  const inputs = {n: 3, Source: 'high', in_2: true};
  assert.deepEqual((await evaluate(source, bars, {inputs})).plots.MA, [null,null,14,16]);
  for (const bad of [{n:0}, {n:1.2}, {Source:'invalid'}, {show:1}]) {
    assert.match((await evaluate(source, bars, {inputs:bad})).error, /input/i);
  }
});

test('TVX symbol metadata keeps the ticker unqualified', async () => {
  const result = await evaluate(prefix + `plot(syminfo.ticker == "XAGUSD" and syminfo.prefix == "TVX" and syminfo.tickerid == "TVX:XAGUSD" ? 1 : 0, "Brand")`, bars, {symbol:'TVX:XAGUSD'});
  assert.deepEqual(result.plots.Brand, [1,1,1,1]);
});

test('local symbol, period, and close times do not use the next bar across gaps', async () => {
  const result = await evaluate(prefix + `plot(time_close, "End")
plot(syminfo.ticker == "XYZ" ? timeframe.multiplier : 0, "Context")
plot(syminfo.mintick, "Tick")`, [bars[0], bars[3]], {symbol:'TEST:XYZ', timeframe:'1m', decimals:2});
  assert.deepEqual(result.plots, {End:[1704067259999,1704067439999], Context:[1,1], Tick:[0.01,0.01]});
});

test('plot metadata, markers, levels, show_last, colors and warnings survive normalization', async () => {
  const result = await evaluate(prefix + `plot(close, "Bars", color=close>13 ? color.red : color.green, linewidth=3, style=plot.style_columns, show_last=3)
hline(12, "Ref")
plotshape(close>13, "Up", shape.triangleup, location.belowbar, force_overlay=true)
plotchar(close==12, "Text", "Z", location.abovebar, offset=1)
bgcolor(color.blue)`);
  assert.deepEqual(result.plots, {Bars:[null,12,14,16], Ref:[12,12,12,12], Up:[null,null,12,14], Text:[null,null,16,null]});
  assert.equal(result.styles.Bars.style, 'columns');
  assert.equal(result.styles.Bars.lineWidth, 3);
  assert.notEqual(result.styles.Bars.colors[1],result.styles.Bars.colors[2]);
  assert.equal(result.styles.Bars.overlay, false);
  assert.equal(result.styles.Up.overlay, true);
  assert.equal(result.styles.Text.marker, 'Z');
  assert.match(result.warnings.join(' '), /bgcolor/);
});

test('the shipped default indicator returns SMA after twenty visible bars', async () => {
  const dart = readFileSync(join(__dirname, '../lib/pine.dart'), 'utf8');
  const source = dart.match(/defaultPine = '''([\s\S]*?)'''/)[1];
  const data = Array.from({length: 21}, (_, i) => [1704067200 + i * 60, i, i, i, i, 1]);
  assert.deepEqual(await run(source, data), { plots: { SMA: [...Array(19).fill(null), 9.5, 10.5] } });
});

test('a user plot title containing underscores is preserved', async () => {
  assert.deepEqual(await run(prefix + 'plot(close, "__value__")'), {
    plots: {__value__: [10, 12, 14, 16]},
  });
});

test('PineTS evaluates input defaults, warmup and history on the replay prefix', async () => {
  const source = prefix + `n = input.int(2, "Period")
plot(ta.sma(close, n), "Average")
plot(high[1], "Previous high")`;
  assert.deepEqual(await run(source, bars.slice(0, 3)), {
    plots: {Average: [null, 11, 13], 'Previous high': [null, 12, 14]},
  });
});

test('UTC seconds become milliseconds and gaps do not shift plotted bars', async () => {
  const source = `//@version=5
indicator('Time')
plot(time, 'UTC')
plot(volume, 'Volume', offset=-1)
plot(close, 'Future', offset=1)
plot(open, 'Hidden', display=display.none)`;
  assert.deepEqual(await run(source, [bars[0], bars[1], bars[3]]), {
    plots: {UTC: [1704067200000, 1704067260000, 1704067380000],
      Volume: [101, 103, null], Future: [null, 10, 12]},
  });
});

test('strategy and request names inside strings and comments are harmless', async () => {
  assert.deepEqual(await run(prefix + `// strategy.entry('a')
plot(close, 'request.security()')`), {plots: {'request.security()': [10, 12, 14, 16]}});
});

test('only self-contained Pine indicators are accepted', async () => {
  for (const [source, message] of [
    ['indicator("no header")', /version/i],
    ['//@version=5\nstrategy("no")', /strateg/i],
    [prefix + 'strategy.entry("no", strategy.long)', /strateg/i],
    [prefix + 'plot(request.security("X", "D", close))', /request/i],
    [prefix + 'import foo/bar/1', /import/i],
    [prefix + 'plot(fetch("url"))', /fetch/i],
    [prefix + 'plot(', /.+/],
    [prefix + 'bgcolor(color.blue)', /plot/i],
  ]) assert.match((await run(source)).error, message);
});

test('oversized plot sets and excessive loops fail with diagnostics', async () => {
  const plots = Array.from({length: 33}, (_, i) => `plot(close, "P${i}")`).join('\n');
  assert.match((await run(prefix + plots)).error, /32/);
  assert.match((await run(prefix + `int n = 0
while n < 200000
    n += 1
plot(n)`)).error, /loop|iterations/i);
});
