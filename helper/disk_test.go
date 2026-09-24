package main

import (
	"context"
	"errors"
	"github.com/pkg/sftp"
	"math"
	"testing"
	"time"
)

func TestDiskCounters(t *testing.T) {
	v := &sftp.StatVFS{Frsize: 4096, Blocks: 100, Bfree: 30, Bavail: 20}
	got := diskUsageFromStat(v)
	if got == nil || got.Total != 409600 || got.Used != 286720 || got.Available != 81920 {
		t.Fatal(got)
	}
	for _, bad := range []*sftp.StatVFS{nil, {}, {Frsize: 1}, {Frsize: 1, Blocks: 1, Bfree: 2}, {Frsize: 1, Blocks: 2, Bfree: 1, Bavail: 2}, {Frsize: 4096, Blocks: math.MaxUint64}, {Frsize: math.MaxUint64, Blocks: 1}} {
		if diskUsageFromStat(bad) != nil {
			t.Fatalf("accepted invalid counters: %+v", bad)
		}
	}
	full := diskUsageFromStat(&sftp.StatVFS{Frsize: 1, Blocks: 100})
	if full == nil || full.Used != 100 || full.Available != 0 {
		t.Fatal(full)
	}
}

type fakeDiskClient struct {
	supported bool
	err       error
	wait      <-chan struct{}
	paths     []string
}

func (f *fakeDiskClient) HasExtension(string) (string, bool) { return "2", f.supported }
func (f *fakeDiskClient) StatVFS(path string) (*sftp.StatVFS, error) {
	if f.wait != nil {
		<-f.wait
	}
	f.paths = append(f.paths, path)
	return &sftp.StatVFS{Frsize: 1, Blocks: 100, Bfree: 30, Bavail: 20}, f.err
}
func TestDiskCapabilityFailureAndPaths(t *testing.T) {
	f := &fakeDiskClient{}
	timedOut := false
	if _, status := queryDiskUsage(context.Background(), f, "/one", time.Second, &timedOut); status != "unsupported" || len(f.paths) != 0 {
		t.Fatal(status)
	}
	f.supported = true
	for _, path := range []string{"/one", "/other mount/中文"} {
		if got, status := queryDiskUsage(context.Background(), f, path, time.Second, &timedOut); status != "available" || got == nil {
			t.Fatal(status)
		}
	}
	if len(f.paths) != 2 || f.paths[1] != "/other mount/中文" {
		t.Fatal(f.paths)
	}
	f.err = errors.New("permission denied")
	if got, status := queryDiskUsage(context.Background(), f, "/denied", time.Second, &timedOut); status != "unavailable" || got != nil {
		t.Fatal(status)
	}
}
func TestDiskTimeoutDoesNotQueueMoreRequests(t *testing.T) {
	wait := make(chan struct{})
	defer close(wait)
	f := &fakeDiskClient{supported: true, wait: wait}
	timedOut := false
	if _, status := queryDiskUsage(context.Background(), f, "/", time.Millisecond, &timedOut); status != "timeout" || !timedOut {
		t.Fatal(status)
	}
	if _, status := queryDiskUsage(context.Background(), f, "/next", time.Second, &timedOut); status != "timeout" {
		t.Fatal(status)
	}
}
func TestDiskRealSFTPPipe(t *testing.T) {
	client := writableClient(t)
	timedOut := false
	got, status := queryDiskUsage(context.Background(), client, t.TempDir(), time.Second, &timedOut)
	if status != "available" || got == nil || got.Total <= 0 || got.Used > got.Total {
		t.Fatalf("%s %+v", status, got)
	}
}
