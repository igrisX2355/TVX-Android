// Refresh descriptions by exact provider code. Preserve Android IDs and aliases
// across SDK releases and never truncate the catalog to the SDK offline subset.
package main

import (
	"context"
	"encoding/json"
	"fmt"
	d "github.com/Nosvemos/dukascopy-go/pkg/dukascopy"
	"log"
	"os"
	"time"
)

func main() {
	const file = "../../assets/catalog.json"
	data, err := os.ReadFile(file)
	if err != nil {
		log.Fatal(err)
	}
	var rows [][4]string
	if err = json.Unmarshal(data, &rows); err != nil {
		log.Fatal(err)
	}
	c, err := d.NewClient("https://jetta.dukascopy.com", 12*time.Second)
	if err != nil {
		log.Fatal(err)
	}
	instruments, err := c.WithRetries(0).WithForceUpdate(true).ListInstruments(context.Background())
	if err != nil {
		log.Fatal(err)
	}
	names := map[string]string{}
	for _, m := range instruments {
		names[m.Code] = m.Description
	}
	changed, matched := 0, 0
	for i, row := range rows {
		if desc := names[row[2]]; desc != "" {
			matched++
			if row[3] != desc {
				rows[i][3] = desc
				changed++
			}
		}
	}
	if matched == 0 {
		log.Fatal("No matching live provider codes, preserving the offline catalog")
	}
	if changed > 0 {
		data, err = json.Marshal(rows)
		if err != nil {
			log.Fatal(err)
		}
		if err = os.WriteFile(file+".tmp", data, 0644); err != nil {
			log.Fatal(err)
		}
		if err = os.Rename(file+".tmp", file); err != nil {
			log.Fatal(err)
		}
	}
	fmt.Printf("%d instruments, %d matched, %d updated\n", len(rows), matched, changed)
}
