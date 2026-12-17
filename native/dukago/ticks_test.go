package main

import (
	"bytes"
	"encoding/binary"
	"fmt"
	d "github.com/Nosvemos/dukascopy-go/pkg/dukascopy"
	"github.com/ulikunitz/xz/lzma"
	"math"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

var hour = time.Date(2026, 1, 6, 10, 0, 0, 0, time.UTC).UnixMilli()

func TestLive(t *testing.T) {
	if os.Getenv("TVX_LIVE") != "1" {
		t.Skip("opt in with TVX_LIVE=1")
	}
	now := time.Now().UnixMilli()
	got := live("EURUSD", now-60000, now)
	if !strings.HasPrefix(got, "[[") {
		t.Fatal(got)
	}
	t.Logf("EUR-USD tick response: %d bytes", len(got))
}

const instruments = `{"instruments":[{"name":"EUR/USD","code":"EUR-USD","priceScale":5}]}`

func TestDownloadWindow(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/instruments":
			fmt.Fprint(w, instruments)
		case "/v1/ticks/EUR-USD/2026/1/6/9":
			fmt.Fprintf(w, `{"timestamp":%d,"bid":1,"multiplier":0.25,"times":[0,1,1],"asks":[0,0,0],"bids":[1,1,1],"askVolumes":[9,9,9],"bidVolumes":[1,2,3]}`, hour-180000)
		case "/v1/ticks/EUR-USD/2026/1/6/10":
			fmt.Fprintf(w, `{"timestamp":%d,"bid":2,"multiplier":0.25,"times":[120000,1],"asks":[0,0],"bids":[1,1],"askVolumes":[9,9],"bidVolumes":[4,5]}`, hour)
		default:
			t.Errorf("unexpected request %s", r.URL)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	client := newClient(server.URL).WithEngine(d.EngineJetta)
	for _, tc := range []struct {
		since int64
		want  string
	}{
		{0, fmt.Sprintf(`[[%d,1.5,2],[%d,1.75,3],[%d,2.25,4]]`, hour-179999, hour-179998, hour+120000)},
		{hour - 179999, fmt.Sprintf(`[[%d,1.75,3],[%d,2.25,4]]`, hour-179998, hour+120000)},
		{hour + 120000, `[]`},
	} {
		if got := fetch(client, "EUR-USD", tc.since, hour+120000); got != tc.want {
			t.Errorf("since %d: got %s, want %s", tc.since, got, tc.want)
		}
	}
}

func TestHTTPResponses(t *testing.T) {
	for _, tc := range []struct {
		status int
		want   string
	}{
		{429, "HTTP 429"}, {403, "challenge"}, {200, "challenge"}, {404, "[]"},
	} {
		t.Run(fmt.Sprint(tc.status), func(t *testing.T) {
			var hits atomic.Int32
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path == "/v1/instruments" {
					fmt.Fprint(w, instruments)
					return
				}
				hits.Add(1)
				w.WriteHeader(tc.status)
				fmt.Fprint(w, "<html>challenge</html>")
			}))
			defer server.Close()
			got := fetch(newClient(server.URL).WithEngine(d.EngineJetta).WithRetries(0), "EUR-USD", hour, hour+1000)
			if !strings.Contains(got, tc.want) || hits.Load() != 1 {
				t.Fatalf("got %s after %d requests", got, hits.Load())
			}
		})
	}
}

func TestTail(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/ticks/EUR-USD" || r.URL.Query().Get("from") != fmt.Sprint(hour+1) {
			t.Errorf("bad request %v", r.URL)
		}
		fmt.Fprintf(w, `{"timestamp":%d,"bid":1,"ask":2,"multiplier":0.25,"times":[0,1,6],"bids":[1,1,1],"asks":[0,0,0],"bidVolumes":[2,4,6]}`, hour)
	}))
	defer server.Close()
	got, err := tail(server.URL, "EUR-USD", hour, hour+5)
	if err != nil || len(got) != 1 || got[0].Bid != 1.5 || got[0].BidVolume != 4 {
		t.Fatalf("%v %v", got, err)
	}
}

func TestArchivePage(t *testing.T) {
	barFile := func(offset uint32) []byte {
		var raw bytes.Buffer
		for _, value := range []uint32{offset, 100000, 125000, 100000, 200000} {
			if err := binary.Write(&raw, binary.BigEndian, value); err != nil {
				t.Fatal(err)
			}
		}
		if err := binary.Write(&raw, binary.BigEndian, math.Float32bits(2)); err != nil {
			t.Fatal(err)
		}
		var compressed bytes.Buffer
		writer, err := lzma.NewWriter(&compressed)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := writer.Write(raw.Bytes()); err != nil {
			t.Fatal(err)
		}
		if err := writer.Close(); err != nil {
			t.Fatal(err)
		}
		return compressed.Bytes()
	}
	current := time.Now().UTC()
	currentStart := time.Date(current.Year(), current.Month(), current.Day(), 0, 0, 0, 0, time.UTC)
	historical := time.UnixMilli(hour).UTC()
	currentPath := fmt.Sprintf("/datafeed/EURUSD/%d/%02d/%02d/BID_candles_min_1.bi5", current.Year(), int(current.Month())-1, current.Day())
	historicalPath := fmt.Sprintf("/datafeed/EURUSD/%d/%02d/%02d/BID_candles_min_1.bi5", historical.Year(), int(historical.Month())-1, historical.Day())
	historicalFile := barFile(uint32(historical.Hour() * 3600))
	currentFile := barFile(60)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/instruments":
			fmt.Fprint(w, instruments)
		case historicalPath:
			w.Write(historicalFile)
		case currentPath:
			w.Write(currentFile)
		default:
			t.Errorf("unexpected request %v", r.URL)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	c := newClient(server.URL)
	if got := archive(c, server.URL, "EUR-USD", "minute", hour, hour+60000); got != fmt.Sprintf(`{"rows":[[%d,1,2,1,1.25,2]]}`, hour) {
		t.Error(got)
	}
	if got := archive(c, server.URL, "EUR-USD", "minute", currentStart.UnixMilli(), 0); got != fmt.Sprintf(`{"rows":[[%d,1,2,1,1.25,2]]}`, currentStart.UnixMilli()+60000) {
		t.Error(got)
	}
}
