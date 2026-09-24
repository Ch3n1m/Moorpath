package main

import (
	"context"
	"math"
	"time"

	"github.com/pkg/sftp"
)

type diskUsage struct {
	Total     int64 `json:"total"`
	Used      int64 `json:"used"`
	Available int64 `json:"available"`
}

// Reject impossible counters and overflow before converting to the signed wire model.
func diskUsageFromStat(v *sftp.StatVFS) *diskUsage {
	if v == nil || v.Frsize == 0 || v.Blocks == 0 || v.Bfree > v.Blocks || v.Bavail > v.Bfree || v.Blocks > math.MaxInt64/v.Frsize {
		return nil
	}
	return &diskUsage{Total: int64(v.Blocks * v.Frsize), Used: int64((v.Blocks - v.Bfree) * v.Frsize), Available: int64(v.Bavail * v.Frsize)}
}

type diskClient interface {
	HasExtension(string) (string, bool)
	StatVFS(string) (*sftp.StatVFS, error)
}

func (s *session) readDiskUsage(ctx context.Context, path string, timeout time.Duration) (*diskUsage, string) {
	return queryDiskUsage(ctx, s.client, path, timeout, &s.diskTimedOut)
}

// The library has no cancellable StatVFS. After a timeout never start another
// query on this session; at most one pending request remains until disconnect.
// Browsing and transfers can continue on the multiplexed SFTP client.
func queryDiskUsage(ctx context.Context, client diskClient, path string, timeout time.Duration, timedOut *bool) (*diskUsage, string) {
	if *timedOut {
		return nil, "timeout"
	}
	if version, ok := client.HasExtension("statvfs@openssh.com"); !ok || version != "2" {
		return nil, "unsupported"
	}
	type answer struct {
		usage  *diskUsage
		status string
	}
	done := make(chan answer, 1)
	go func() {
		v, err := client.StatVFS(path)
		if err != nil {
			done <- answer{status: "unavailable"}
			return
		}
		usage := diskUsageFromStat(v)
		if usage == nil {
			done <- answer{status: "invalid"}
			return
		}
		done <- answer{usage: usage, status: "available"}
	}()
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	select {
	case result := <-done:
		return result.usage, result.status
	case <-timer.C:
		*timedOut = true
		return nil, "timeout"
	case <-ctx.Done():
		*timedOut = true
		return nil, "unavailable"
	}
}
