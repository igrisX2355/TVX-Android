# TVX Android

<h1 align="center">⚡ Undefined Platform ⚡</h1>
<p align="center"><strong>A dashing alternative to TradingView.</strong><br>Charts, market history, paper trades, and replay in one focused Android terminal.</p>

<p align="center">
  <img alt="Android" src="https://img.shields.io/badge/Android-ARM64-3DDC84?logo=android&logoColor=white">
  <img alt="Flutter" src="https://img.shields.io/badge/Built%20with-Flutter-02569B?logo=flutter&logoColor=white">
  <img alt="Paper trading" src="https://img.shields.io/badge/Paper%20Trading-Simulated-8A5CF6">
  <img alt="Release build" src="https://img.shields.io/badge/Build-Release-FF6B35">
</p>

<p align="center">⚡ Faster and smoother than TradingView &nbsp; · &nbsp; 🧠 Built-in Pine script engine — run your Pine indicator scripts</p>
<p align="center">📊 Charting &nbsp; · &nbsp; 🧭 Watchlists &nbsp; · &nbsp; 🧪 Paper trading &nbsp; · &nbsp; ⏪ Backtest replay</p>

TVX is a mobile trading workspace for exploring markets, shaping a setup, and reviewing how it would have played out. Build your chart, study historical candles, then practice the idea in a paper account or replay it as a backtest.

## A terminal that keeps the workflow together

| **See the market** | **Practice and review** |
|---|---|
| Multi-pane charts, saved layouts, watchlists, live quotes, alerts, and a broad instrument catalogue. | Paper accounts, manual orders, positions, stop-loss and take-profit levels, fees, and trade history. |
| Indicators, Pine v5/v6 indicator scripts, drawing tools, and chart export. | Backtest sessions, candle-by-candle replay, performance dashboards, and CSV export. |
| Paged historical candles across supported markets and intervals, with up to 40,000 bars available to Pine studies. | Local workspace backup and restore, so your layouts and research stay close at hand. |

## Made for the full session

**A proper trading terminal.** Move between charts, symbols, studies, drawings, and watchlists without losing your place.

**A paper desk.** Practice entries and exits with simulated accounts, track open positions, and review equity and performance. Paper trades do not reach a broker.

**History with room to explore.** Load historical data in pages where the selected market provides it, then replay a backtest to inspect each step.

**Your own dashboard.** Keep paper results and backtests together with the stats and trade records that help you review them.

## Markets and data

TVX includes its own instrument catalogue and supports Binance spot pairs. TVX market data uses own runtime.

## Build

See [BUILDING.md](BUILDING.md) for Android setup and build instructions.

## TVX cloud account

Guest mode is the default. Under **Menu → TVX account & cloud**, sign in to the same account on each device. **Automatic workspace sync** merges watchlists, starred items, chart panes, drawings, layouts, preferences, scripts and saved backtests on login, reconnect and server notifications. Drawing tools remember their last settings without a template. Each backtest keeps its own drawings when you resume it, separate from the live chart. Live replay controls, ticks and candle caches stay on the device.

**Check cloud workspace** previews counts without importing. **Review and import → Apply synced items** fetches the latest revision and merges pending edits, even with automatic sync off. **Sync now** runs the same merge directly.

Paper trading sync runs independently on servers advertising `paperSync: 1`. One device controls execution; other devices mirror orders, positions and history until you select **Take control**. Guest paper trading stays local. Alerts use the alerts service.

The public source uses a placeholder API origin. For cloud features, build with `--dart-define=TVX_API_ORIGIN=https://your-api.example.com` pointing to your TVX REST and WebSocket server.

<p align="center"><strong>Manifested By Your Buddy 🤪</strong></p>
<p align="center"><a href="https://t.me/ecoute_prj">Join the TVX Telegram channel 📣</a></p>
