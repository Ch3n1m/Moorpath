package main

import (
	"context"
	"os"
	"path/filepath"
	"testing"
)

func TestRecoveryCleansOnlyRecordedRegularStage(t *testing.T) {
	c := writableClient(t)
	root := t.TempDir()
	records := t.TempDir()
	id := nonce()
	temp := filepath.Join(root, ".filemanager-"+id+".part")
	destination := filepath.Join(root, "target")
	writeTest(t, temp, []byte("partial"))
	writeTest(t, destination, []byte("original"))
	record := stageRecord{Version: 1, ID: id, Path: temp, Destination: destination, Created: true}
	file, e := saveStage(records, record)
	if e != nil {
		t.Fatal(e)
	}
	if e = cleanStage(c, file); e != nil {
		t.Fatal(e)
	}
	assertContent(t, destination, []byte("original"))
	if _, e = os.Stat(temp); !os.IsNotExist(e) {
		t.Fatal("stage not removed")
	}
	if _, e = os.Stat(file); !os.IsNotExist(e) {
		t.Fatal("manifest not removed")
	}
	// A changed name or symlink must never be deleted.
	record.Path = destination
	file, e = saveStage(records, record)
	if e != nil {
		t.Fatal(e)
	}
	if cleanStage(c, file) == nil {
		t.Fatal("arbitrary path accepted")
	}
	assertContent(t, destination, []byte("original"))
	record.Path = temp
	file, _ = saveStage(records, record)
	os.Symlink(destination, temp)
	if cleanStage(c, file) == nil {
		t.Fatal("symlink accepted")
	}
	assertContent(t, destination, []byte("original"))
}
func TestLocalRecoveryConfinedToRoot(t *testing.T) {
	c := writableClient(t)
	root := t.TempDir()
	records := t.TempDir()
	id := nonce()
	temp := ".filemanager-" + id + ".part"
	writeTest(t, filepath.Join(root, temp), []byte("partial"))
	r := stageRecord{Version: 1, ID: id, Path: temp, Destination: "target", LocalRoot: root, Created: true}
	name, e := saveStage(records, r)
	if e != nil {
		t.Fatal(e)
	}
	if e = cleanStage(c, name); e != nil {
		t.Fatal(e)
	}
	outside := t.TempDir()
	os.Symlink(outside, filepath.Join(root, "escape"))
	writeTest(t, filepath.Join(outside, temp), []byte("safe"))
	r.Path = "escape/" + temp
	r.Destination = "escape/target"
	name, _ = saveStage(records, r)
	if cleanStage(c, name) == nil {
		t.Fatal("root escaped")
	}
	assertContent(t, filepath.Join(outside, temp), []byte("safe"))
}
func TestTransferRecoveryRecordLifecycle(t *testing.T) {
	c := writableClient(t)
	root := t.TempDir()
	records := t.TempDir()
	source := filepath.Join(root, "source")
	writeTest(t, source, []byte("payload"))
	r := runOperation(context.Background(), c, request{ID: "test", Method: "upload", Path: source, Destination: filepath.Join(root, "target"), Policy: "keepBoth", Recovery: records}, func(response) {})
	if r.Status != "completed" {
		t.Fatal(r)
	}
	files, e := os.ReadDir(records)
	if e != nil || len(files) != 0 {
		t.Fatal("manifest leak", files, e)
	}
}

func TestInterruptedTransferKeepsManifestForReconnection(t *testing.T) {
	c := writableClient(t)
	root := t.TempDir()
	records := t.TempDir()
	source := filepath.Join(root, "source")
	destination := filepath.Join(root, "target")
	f, e := os.Create(source)
	if e != nil {
		t.Fatal(e)
	}
	f.Truncate(4 * 1024 * 1024)
	f.Close()
	writeTest(t, destination, []byte("old"))
	r := runOperation(context.Background(), c, request{ID: "interrupted", Method: "upload", Path: source, Destination: destination, Policy: "replace", Recovery: records}, func(event response) {
		if event.Event == "progress" {
			c.Close()
		}
	})
	if r.Status != "uncertain" {
		t.Fatal(r)
	}
	files, e := os.ReadDir(records)
	if e != nil || len(files) != 1 {
		t.Fatalf("missing recovery manifest: %v %v", files, e)
	}
	fresh := writableClient(t)
	if e = cleanStage(fresh, filepath.Join(records, files[0].Name())); e != nil {
		t.Fatal(e)
	}
	assertContent(t, destination, []byte("old"))
}
