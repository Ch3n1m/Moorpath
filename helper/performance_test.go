//go:build performance

package main

import (
	"context"
	"crypto/sha256"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"
)

func TestReleaseScale(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	source := filepath.Join(dir, "source")
	f, e := os.Create(source)
	if e != nil {
		t.Fatal(e)
	}
	const size = 128 * 1024 * 1024
	if e = f.Truncate(size); e != nil {
		t.Fatal(e)
	}
	f.Close()
	runtime.GC()
	var before, after runtime.MemStats
	runtime.ReadMemStats(&before)
	start := time.Now()
	remote := filepath.Join(dir, "remote")
	local := filepath.Join(dir, "download")
	perform(t, c, request{Method: "upload", Path: source, Destination: remote})
	perform(t, c, request{Method: "download", Path: remote, Destination: local})
	elapsed := time.Since(start)
	runtime.GC()
	runtime.ReadMemStats(&after)
	hash := func(p string) string {
		f, e := os.Open(p)
		if e != nil {
			t.Fatal(e)
		}
		defer f.Close()
		h := sha256.New()
		if _, e = io.Copy(h, f); e != nil {
			t.Fatal(e)
		}
		return fmt.Sprintf("%x", h.Sum(nil))
	}
	if hash(source) != hash(local) {
		t.Fatal("large-file hash mismatch")
	}
	listing := filepath.Join(dir, "many")
	os.Mkdir(listing, 0700)
	for i := 0; i < 12000; i++ {
		f, e := os.Create(filepath.Join(listing, fmt.Sprintf("item-%05d", i)))
		if e != nil {
			t.Fatal(e)
		}
		f.Close()
	}
	start = time.Now()
	_, entries, truncated, e := listDirectory(context.Background(), c, listing)
	listElapsed := time.Since(start)
	if e != nil || !truncated || len(entries) != 10000 {
		t.Fatalf("listing boundary %d %v %v", len(entries), truncated, e)
	}
	if entries[0].Name != "item-00000" || entries[9999].Name != "item-09999" {
		t.Fatalf("expected deterministic pre-truncation order, got first=%q last=%q", entries[0].Name, entries[9999].Name)
	}
	t.Logf("128 MiB upload + download: %s; throughput %.1f MiB/s; live Go heap before=%d after=%d bytes; 12,000-entry listing capped at %d in %s", elapsed, 256/elapsed.Seconds(), before.HeapAlloc, after.HeapAlloc, len(entries), listElapsed)
}
