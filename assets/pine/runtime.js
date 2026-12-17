// AndroidX supplies a fresh, isolated V8 process. No named data or ports are provided.
Object.defineProperty(globalThis, 'android', {value: undefined, writable: false, configurable: false});

function validInput(input, value) {
  if (input.options?.length && !input.options.includes(value)) return false;
  if (input.type === 'bool') return typeof value === 'boolean';
  if (['int','float','time','price'].includes(input.type)) {
    return Number.isFinite(value) && (!['int','time'].includes(input.type) || Number.isSafeInteger(value)) &&
      !(value < input.minval || value > input.maxval);
  }
  if (typeof value !== 'string') return false;
  if (input.type === 'color') return /^#[\da-f]{6}([\da-f]{2})?$/i.test(value);
  if (input.type === 'session') return value === '24x7' || /^(?:[01]\d|2[0-3])[0-5]\d-(?:[01]\d|2[0-3])[0-5]\d(?:,(?:[01]\d|2[0-3])[0-5]\d-(?:[01]\d|2[0-3])[0-5]\d)*(?::[1-7]+)?$/.test(value);
  return true;
}

async function runIndicator({source, bars, action, inputs = {}, symbol = 'CHART', timeframe, decimals = 8}) {
  try {
    if (source.length > 128000) throw Error('Limit the script to 128,000 characters.');
    if (!/^\s*\/\/@version=[56]\s*$/m.test(source)) throw Error('Add a //@version=5 or //@version=6 header.');
    // Give actionable errors before the Pine compiler runs. Isolation is enforced by AndroidX.
    const code = source.replace(/\/\/[^\r\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'/g, ' ');
    if (/\bstrategy\b/.test(code)) throw Error('Strategies are disabled. Use indicator().');
    if (/\b(?:import|export)\b/.test(code)) throw Error('Library imports are disabled.');
    if (/\brequest\s*\./.test(code)) throw Error('request.* is unavailable. Use the supplied chart bars.');
    const host = code.match(/\b(?:android|globalThis|self|window|document|navigator|fetch|XMLHttpRequest|WebSocket|Worker|importScripts|eval|Function|require|process|postMessage|constructor|__proto__|prototype)\b/);
    if (host) throw Error(`Host access (${host[0]}) is disabled.`);
    if (!/\bindicator\s*\(/.test(code)) throw Error('Declare an indicator() script.');

    const indicator = new PineTSLib.Indicator(source);
    indicator.prepare();
    if (indicator.getDeclarationType() !== 'indicator') throw Error('Only indicators are supported.');

    const descriptors = indicator.getInputsMeta();
    if (action === 'compile') return JSON.stringify({inputs: descriptors});
    const overrides = Object.create(null);
    for (const input of descriptors) {
      const key = [input.id, input.varId, input.title].find(k => k != null && Object.hasOwn(inputs, k));
      if (key === undefined) continue;
      if (!validInput(input, inputs[key])) throw Error(`Invalid input: ${input.title || input.name}. Check the value or reset Inputs.`);
      overrides[input.id] = inputs[key];
    }
    indicator.inputs = overrides;
    if (!bars?.length || bars.length > 40000) throw Error('Supply 1 to 40,000 visible bars.');
    const durations = {'15s':15, '30s':30, '45s':45, '1m':60, '5m':300, '15m':900, '1h':3600,
      '4h':14400, '1D':86400, '1W':604800, '1M':2678400};
    let step = durations[timeframe];
    if (!Number.isFinite(step)) {
      step = bars.length === 1 ? 60 : Infinity;
      for (let i = 1; i < bars.length; i++) step = Math.min(step, bars[i][0] - bars[i - 1][0]);
    }
    const period = step >= 2419200 && step <= 2678400 ? 'M' : step === 604800 ? 'W' :
      step === 86400 ? 'D' : step % 60 === 0 ? String(step / 60) : `${step}S`;
    const data = bars.map(([time, open, high, low, close, volume]) => {
      const openTime = time * 1000;
      let end = openTime + step * 1000;
      if (period === 'M') {
        const date = new Date(openTime);
        end = date.setUTCMonth(date.getUTCMonth() + 1, 1);
      }
      return {openTime, closeTime:end - 1, open, high, low, close, volume};
    });
    const ticker = symbol.split(':').pop();
    const pricescale = 10 ** Math.max(0, Math.min(12, decimals));
    // Local provider only. No resolver, network or secondary series.
    const engine = new PineTSLib.PineTS({
      getMarketData: async () => data,
      getSymbolInfo: async () => ({ticker, tickerid:symbol, main_tickerid:symbol, root:ticker,
        prefix:symbol.includes(':') ? symbol.split(':')[0] : '', description:symbol,
        timezone:'Etc/UTC', session:'24x7', pricescale, mintick:1/pricescale, minmove:1, pointvalue:1}),
    }, symbol, period);
    engine.setImportResolver(null);
    engine.setMaxLoops(100000);
    const context = await engine.run(indicator);
    const indices = new Map(data.map((item, i) => [item.openTime, i]));
    const plots = Object.create(null);
    const styles = Object.create(null);
    const warnings = new Set((context.warnings ?? []).slice(0, 10).map(w => String(w.message).slice(0,300)));
    let count = 0;
    for (const [key, plot] of Object.entries(context.plots)) {
      const options = plot.options ?? {};
      const {display, offset} = options;
      const style = plot._callsiteId?.startsWith('plotarrow#') ? 'arrow' :
        String(options.style ?? 'line').replace(/^plot\./, '').replace(/^style_/, '');
      if (display === 'none' || display === 'display.none' ||
          (typeof display === 'number' && !(display & 1))) continue;
      if (!Array.isArray(plot.data) || !plot.data.length) continue;
      if (/^__(labels|lines|boxes|linefills|polylines|tables)(?:_overlay)?__$/.test(key) && Array.isArray(plot.data[0].value)) {
        if (plot.data[0].value.length) warnings.add(`Drawing ${style} is unavailable on mobile.`);
        continue;
      }
      if (!['line','linebr','stepline','steplinebr','histogram','columns','area','areabr','circles','cross','hline','shape','char','arrow'].includes(style)) {
        warnings.add(`${style === 'background' ? 'bgcolor' : style} is unavailable on mobile.`);
        continue;
      }
      if (++count > 32) throw Error('Limit the indicator to 32 visible plots.');
      const values = Array(bars.length).fill(null);
      const colors = Array(bars.length).fill(null);
      let color, dynamic = false;
      const marker = ['shape','char','arrow'].includes(style);
      const markers = style === 'arrow' ? Array(bars.length).fill(null) : undefined;
      for (const [i, point] of plot.data.entries()) {
        const index = point.time == null ? i : indices.get(point.time);
        if (index == null || index < bars.length - options.show_last) continue;
        const target = index + Math.trunc(point.options?.offset ?? offset ?? 0);
        if (!(target >= 0 && target < values.length)) continue;
        let value = point.value;
        if (marker) {
          const location = String(point.options?.location ?? options.location ?? 'abovebar').toLowerCase();
          if (location !== 'absolute') {
            if (!value) continue;
            value = ['belowbar','bottom'].includes(location) ? data[target].low : data[target].high;
          }
        }
        if (!Number.isFinite(value)) continue;
        values[target] = value;
        if (markers) markers[target] = point.options?.shape;
        const tint = point.options?.color ?? options.color;
        if (typeof tint === 'string') {
          color ??= tint;
          colors[target] = tint;
          if (tint !== color) dynamic = true;
        }
      }
      plots[key] = values;
      styles[key] = {style, color:color ?? options.color, colors:dynamic ? colors : undefined,
        overlay: !!(options.force_overlay || options.overlay || context.indicator?.overlay),
        marker:options.char ?? options.shape, markers, lineWidth:options.linewidth, histBase:options.histbase};
    }
    if (!count) throw Error(`Add a visible plot(), hline() or marker. ${[...warnings].join(' ')}`);
    const result = JSON.stringify({plots, styles, title:context.indicator?.title, warnings:[...warnings]});
    if (result.length > 4100000) throw Error('Plot data exceeds 4 MB. Reduce bars or plots.');
    return result;
  } catch (error) {
    return JSON.stringify({error: String(error?.message || error).slice(0, 500)});
  }
}
