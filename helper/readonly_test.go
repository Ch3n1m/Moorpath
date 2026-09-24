package main

import (
	"context"
	"encoding/json"
	"io"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

func TestReadOnlySessionRejectsWritesButDownloads(t *testing.T) {
	client := writableClient(t)
	wait := make(chan error, 1)
	wait <- nil
	sess := &session{client: client, cmd: exec.Command("unused"), cancel: func() {}, wait: wait}
	inputR, inputW := io.Pipe()
	outputR, outputW := io.Pipe()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	done := make(chan struct{})
	go func() {
		defer close(done)
		defer outputW.Close()
		serveUsing(ctx, inputR, outputW, "", func(context.Context, site, string) (*session, error) { return sess, nil })
	}()
	defer func() { inputW.Close(); outputR.Close(); <-done }()
	encoder, decoder := json.NewEncoder(inputW), json.NewDecoder(outputR)
	send := func(r request) response {
		t.Helper()
		if err := encoder.Encode(r); err != nil {
			t.Fatal(err)
		}
		for {
			var result response
			if err := decoder.Decode(&result); err != nil {
				t.Fatal(err)
			}
			if result.Event == "" {
				return result
			}
		}
	}
	dir := t.TempDir()
	source := filepath.Join(dir, "secret")
	writeTest(t, source, []byte("original"))
	if r := send(request{ID: "connect", Method: "connect", Site: &site{InitialPath: dir, ReadOnly: true}}); !r.OK {
		t.Fatal(r)
	}
	for _, method := range []string{"upload", "copy", "move", "delete", "mkdir", "create", "chmod", "cleanup"} {
		// Per-operation Site cannot downgrade the established session protection.
		r := send(request{ID: method, Method: method, Path: source, Destination: filepath.Join(dir, "target"), Site: &site{ReadOnly: false}})
		if r.OK || r.Code != "read_only" {
			t.Fatalf("%s: %+v", method, r)
		}
	}
	assertContent(t, source, []byte("original"))
	destination := filepath.Join(t.TempDir(), "download")
	if r := send(request{ID: "download", Method: "download", Path: source, Destination: destination, Policy: "keepBoth"}); !r.OK || r.Status != "completed" {
		t.Fatal(r)
	}
	assertContent(t, destination, []byte("original"))
	if r := send(request{ID: "list", Method: "list", Path: dir}); !r.OK {
		t.Fatal(r)
	}
}
