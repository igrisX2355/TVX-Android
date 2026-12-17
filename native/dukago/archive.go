package main

import (
	"context"
	"encoding/json"
	d "github.com/Nosvemos/dukascopy-go/pkg/dukascopy"
	"time"
)

// Archive downloads use Dukascopy's public BI5 datafeed through the SDK.
// Flutter validates and buckets the returned rows.
func archive(c *d.Client, root, code, kind string, start, end int64) string {
	granularity, ok := map[string]d.Granularity{"minute": d.GranularityM1, "hour": d.GranularityH1, "day": d.GranularityD1, "tick": d.GranularityTick}[kind]
	if !ok || code == "" {
		return "Invalid Dukascopy archive"
	}
	if end == 0 {
		end = time.Now().UnixMilli() + 1
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	// SDK daily downloads include the year of To. No candle begins in the final ms.
	if kind == "day" {
		end--
	}
	result, err := c.Download(ctx, d.DownloadRequest{Symbol: code, Granularity: granularity, Side: d.PriceSideBid, From: time.UnixMilli(start).UTC(), To: time.UnixMilli(end).UTC()})
	if err != nil {
		return err.Error()
	}
	if result.Instrument.Code != code {
		return "Unexpected Dukascopy instrument"
	}
	rows := make([][6]any, 0, len(result.Bars)+len(result.Ticks))
	for _, b := range result.Bars {
		rows = append(rows, [6]any{b.Time.UnixMilli(), b.Open, b.High, b.Low, b.Close, b.Volume})
	}
	for _, t := range result.Ticks {
		rows = append(rows, [6]any{t.Time.UnixMilli(), t.Bid, t.Bid, t.Bid, t.Bid, t.BidVolume})
	}
	data, err := json.Marshal(map[string]any{"rows": rows})
	if err != nil {
		return err.Error()
	}
	return string(data)
}
