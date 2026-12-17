package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	d "github.com/Nosvemos/dukascopy-go/pkg/dukascopy"
	"io"
	"math"
	"net/http"
	"net/url"
	"strings"
	"time"
)

func newClient(url string) *d.Client {
	c, err := d.NewClient(url, 30*time.Second)
	if err != nil {
		panic(err)
	}
	return c.WithEngine(d.EngineDatafeed).WithRetries(3).WithForceUpdate(true).WithRateLimit(500 * time.Millisecond)
}

const endpoint = "https://jetta.dukascopy.com"

var client = newClient(endpoint)
var liveHTTP = &http.Client{Timeout: 12 * time.Second}

// The current hour uses a cursor, while Download addresses completed hourly files.
func tail(root, code string, since, now int64) ([]d.Tick, error) {
	uri := fmt.Sprintf("%s/v1/ticks/%s?from=%d", root, url.PathEscape(code), since+1)
	res, err := liveHTTP.Get(uri)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 || res.Header.Get("x-amzn-waf-action") != "" {
		return nil, fmt.Errorf("Dukascopy HTTP %d, live ticks unavailable", res.StatusCode)
	}
	var data struct {
		Timestamp, Multiplier, Bid, Ask float64
		Times, Bids, Asks, BidVolumes   []float64
	}
	if err = json.NewDecoder(io.LimitReader(res.Body, 16000000)).Decode(&data); err != nil {
		return nil, err
	}
	n := len(data.Times)
	if data.Times == nil || n != len(data.Bids) || n != len(data.Asks) || n != len(data.BidVolumes) || n > 0 && data.Multiplier <= 0 {
		return nil, errors.New("Invalid Dukascopy columns")
	}
	ticks := make([]d.Tick, 0, n)
	bid, ask := math.Round(data.Bid/data.Multiplier), math.Round(data.Ask/data.Multiplier)
	for i, delta := range data.Times {
		data.Timestamp += delta
		bid += data.Bids[i]
		ask += data.Asks[i]
		if delta < 0 || bid <= 0 || ask < bid || data.BidVolumes[i] < 0 {
			return nil, errors.New("Invalid Dukascopy tick")
		}
		ms := int64(data.Timestamp)
		if ms > since && ms <= now {
			ticks = append(ticks, d.Tick{Time: time.UnixMilli(ms), Bid: bid * data.Multiplier, Ask: ask * data.Multiplier, BidVolume: data.BidVolumes[i]})
		}
	}
	return ticks, nil
}

func live(code string, since, now int64) string {
	return fetch(client, code, since, now)
}

func fetch(c *d.Client, code string, since, now int64) string {
	if since >= now {
		return "[]"
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	result, err := c.Download(ctx, d.DownloadRequest{Symbol: code, Granularity: d.GranularityTick, Side: d.PriceSideBid,
		From: time.UnixMilli(max(since, now-300000) + 1).UTC(), To: time.UnixMilli(now + 1).UTC()})
	if err != nil {
		var status *d.HTTPStatusError
		if errors.As(err, &status) {
			if status.StatusCode == 403 {
				return "Dukascopy HTTP 403 challenge or access denied"
			}
			return fmt.Sprintf("Dukascopy HTTP %d", status.StatusCode)
		}
		if strings.Contains(err.Error(), "invalid character") || strings.Contains(err.Error(), "EOF") || strings.Contains(err.Error(), "empty") {
			return "Dukascopy empty response or verification challenge"
		}
		return err.Error()
	}
	if !strings.EqualFold(result.Instrument.Code, code) {
		return "Unexpected Dukascopy instrument"
	}
	return encodeTicks(result.Ticks)
}
func encodeTicks(ticks []d.Tick) string {
	rows := make([][3]any, 0, len(ticks))
	for _, t := range ticks {
		if t.Bid <= 0 || t.BidVolume < 0 {
			return "Invalid Dukascopy quote"
		}
		rows = append(rows, [3]any{t.Time.UnixMilli(), t.Bid, t.BidVolume})
	}
	data, err := json.Marshal(rows)
	if err != nil {
		return err.Error()
	}
	return string(data)
}

func main() {}
