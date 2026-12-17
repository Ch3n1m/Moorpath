package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"net"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"

	"github.com/pkg/sftp"
)

func writableClient(t *testing.T) *sftp.Client {
	t.Helper()
	a, b := net.Pipe()
	server, e := sftp.NewServer(a)
	if e != nil {
		t.Fatal(e)
	}
	go server.Serve()
	client, e := sftp.NewClientPipe(b, b, sftp.UseConcurrentWrites(true), sftp.UseConcurrentReads(true), sftp.MaxConcurrentRequestsPerFile(32))
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() { client.Close(); server.Close() })
	return client
}
func perform(t *testing.T, c *sftp.Client, r request) response {
	t.Helper()
	r.ID = "test"
	if r.Policy == "" {
		r.Policy = "keepBoth"
	}
	out := runOperation(context.Background(), c, r, func(r response) {
		if r.Error != "" {
			t.Log(r.Error)
		}
	})
	if out.Status != "completed" {
		t.Fatalf("%s: %+v", r.Method, out)
	}
	return out
}
func writeTest(t *testing.T, p string, b []byte) {
	t.Helper()
	if e := os.WriteFile(p, b, 0600); e != nil {
		t.Fatal(e)
	}
}
func assertContent(t *testing.T, p string, want []byte) {
	t.Helper()
	got, e := os.ReadFile(p)
	if e != nil {
		t.Fatal(e)
	}
	if sha256.Sum256(got) != sha256.Sum256(want) {
		t.Fatalf("hash mismatch %s", p)
	}
}

// Also called through real /usr/bin/ssh by the loopback integration fixture.
func exerciseFileOperations(t *testing.T, c *sftp.Client, dir string) {
	t.Helper()
	local := t.TempDir()
	source := filepath.Join(local, "source")
	if e := os.Mkdir(source, 0700); e != nil {
		t.Fatal(e)
	}
	data := bytes.Repeat([]byte("中文 data\x00\xff\n"), 40000)
	writeTest(t, filepath.Join(source, "large file.bin"), data)
	writeTest(t, filepath.Join(source, "empty"), nil)
	if e := os.Mkdir(filepath.Join(source, "nested"), 0700); e != nil {
		t.Fatal(e)
	}
	writeTest(t, filepath.Join(source, "nested", "quote ' \" ; $().txt"), []byte("literal name"))
	if e := os.Symlink("/", filepath.Join(source, "external-link")); e != nil {
		t.Fatal(e)
	}
	remote := filepath.Join(dir, "uploaded")
	result := perform(t, c, request{Method: "upload", Path: source, Destination: remote})
	if result.Skipped != 1 {
		t.Fatal(result)
	}
	assertContent(t, filepath.Join(remote, "large file.bin"), data)
	download := filepath.Join(local, "download")
	perform(t, c, request{Method: "download", Path: remote, Destination: download})
	assertContent(t, filepath.Join(download, "large file.bin"), data)
	assertContent(t, filepath.Join(download, "nested", "quote ' \" ; $().txt"), []byte("literal name"))
	copied := filepath.Join(dir, "copied")
	perform(t, c, request{Method: "copy", Path: remote, Destination: copied})
	assertContent(t, filepath.Join(copied, "large file.bin"), data)
	renamed := filepath.Join(dir, "moved")
	perform(t, c, request{Method: "move", Path: copied, Destination: renamed})
	perform(t, c, request{Method: "chmod", Path: filepath.Join(renamed, "empty"), Mode: 0640})
	info, e := os.Stat(filepath.Join(renamed, "empty"))
	if e != nil || info.Mode().Perm() != 0640 {
		t.Fatalf("permissions: %v %v", info, e)
	}
	perform(t, c, request{Method: "mkdir", Path: filepath.Join(dir, "created")})
	perform(t, c, request{Method: "create", Path: filepath.Join(dir, "created", "new")})
	perform(t, c, request{Method: "delete", Path: renamed})
	if _, e = os.Stat(renamed); !os.IsNotExist(e) {
		t.Fatal("delete failed", e)
	}
}
func TestFileOperationsRoundTrip(t *testing.T) {
	exerciseFileOperations(t, writableClient(t), t.TempDir())
}
func TestConflictPoliciesAndExclusiveCreate(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	src := filepath.Join(dir, "source")
	dst := filepath.Join(dir, "target.txt")
	writeTest(t, src, []byte("new"))
	writeTest(t, dst, []byte("old"))
	for _, method := range []string{"upload", "download", "copy"} {
		for _, policy := range []string{"skip", "keepBoth", "replace"} {
			writeTest(t, dst, []byte("old"))
			r := perform(t, c, request{Method: method, Path: src, Destination: dst, Policy: policy})
			if policy == "replace" {
				assertContent(t, dst, []byte("new"))
			} else {
				assertContent(t, dst, []byte("old"))
			}
			if policy == "skip" && r.Skipped != 1 {
				t.Fatal(r)
			}
		}
	}
	r := runOperation(context.Background(), c, request{ID: "create", Method: "create", Path: dst}, func(response) {})
	if r.Failed == 0 {
		t.Fatal("exclusive create replaced existing file")
	}
	assertContent(t, dst, []byte("new"))
}
func TestCancellationPreservesOldFileAndCleansTemporary(t *testing.T) {
	for _, method := range []string{"upload", "download", "copy"} {
		t.Run(method, func(t *testing.T) {
			c := writableClient(t)
			dir := t.TempDir()
			src := filepath.Join(dir, "source")
			dst := filepath.Join(dir, "target")
			writeTest(t, src, bytes.Repeat([]byte("x"), 4*1024*1024))
			writeTest(t, dst, []byte("old"))
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			r := runOperation(ctx, c, request{ID: "cancel", Method: method, Path: src, Destination: dst, Policy: "replace"}, func(event response) {
				if event.Event == "progress" {
					cancel()
				}
			})
			if r.Status != "cancelled" {
				t.Fatal(r)
			}
			assertContent(t, dst, []byte("old"))
			items, _ := os.ReadDir(dir)
			for _, i := range items {
				if strings.HasPrefix(i.Name(), ".filemanager-") {
					t.Fatal("temporary file leaked", i.Name())
				}
			}
		})
	}
}
func TestSymlinkTraversalAndPartialFailures(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	src := filepath.Join(dir, "source")
	dst := filepath.Join(dir, "target")
	outside := t.TempDir()
	os.Mkdir(src, 0700)
	os.Mkdir(dst, 0700)
	writeTest(t, filepath.Join(src, "conflict"), []byte("overwrite"))
	writeTest(t, filepath.Join(src, "valid"), []byte("ok"))
	writeTest(t, filepath.Join(outside, "protected"), []byte("old"))
	os.Symlink(filepath.Join(outside, "protected"), filepath.Join(dst, "conflict"))
	r := runOperation(context.Background(), c, request{ID: "partial", Method: "download", Path: src, Destination: dst, Policy: "replace"}, func(response) {})
	if r.Failed != 1 || r.Succeeded < 1 {
		t.Fatal(r)
	}
	assertContent(t, filepath.Join(outside, "protected"), []byte("old"))
	assertContent(t, filepath.Join(dst, "valid"), []byte("ok"))
	root, e := os.OpenRoot(dst)
	if e != nil {
		t.Fatal(e)
	}
	defer root.Close()
	fs := filesystem{root: root}
	os.Symlink(outside, filepath.Join(dst, "escape"))
	if _, e = fs.open("escape/new", os.O_CREATE|os.O_WRONLY); e == nil {
		t.Fatal("local root escaped")
	}
	perform(t, c, request{Method: "delete", Path: filepath.Join(dst, "conflict")})
	assertContent(t, filepath.Join(outside, "protected"), []byte("old"))
}
func TestRecursiveCopyIntoSelfRejected(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	for _, method := range []string{"copy", "move"} {
		r := runOperation(context.Background(), c, request{ID: "self", Method: method, Path: dir, Destination: filepath.Join(dir, "child"), Policy: "keepBoth"}, func(response) {})
		if r.Failed == 0 {
			t.Fatal("self-copy accepted")
		}
	}
}
func TestDisconnectDoesNotCommitPartialFile(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	src := filepath.Join(dir, "source")
	dst := filepath.Join(dir, "target")
	writeTest(t, src, bytes.Repeat([]byte("x"), 4*1024*1024))
	writeTest(t, dst, []byte("old"))
	r := runOperation(context.Background(), c, request{ID: "lost", Method: "upload", Path: src, Destination: dst, Policy: "replace"}, func(event response) {
		if event.Event == "progress" {
			c.Close()
		}
	})
	if r.Status != "uncertain" {
		t.Fatal(r)
	}
	assertContent(t, dst, []byte("old"))
}
func TestInvalidUTF8NotExposedAsLossyPath(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	if e := os.WriteFile(filepath.Join(dir, string([]byte{0xff})), []byte("x"), 0600); e != nil {
		if validName(string([]byte{0xff})) {
			t.Fatal("invalid UTF-8 accepted")
		}
		t.Skip("host filesystem rejects non-UTF8 filenames; validation checked")
	}
	_, entries, truncated, e := listDirectory(context.Background(), c, dir)
	if e != nil || len(entries) != 0 || !truncated {
		t.Fatalf("lossy listing %v %v %v", entries, truncated, e)
	}
}

func TestServerWithoutAtomicReplacePreservesTarget(t *testing.T) {
	if e := sftp.SetSFTPExtensions(); e != nil {
		t.Fatal(e)
	}
	c := writableClient(t)
	// NewClientPipe has completed extension negotiation, so restoration is race-free.
	if e := sftp.SetSFTPExtensions("hardlink@openssh.com", "posix-rename@openssh.com", "statvfs@openssh.com"); e != nil {
		t.Fatal(e)
	}
	dir := t.TempDir()
	src := filepath.Join(dir, "source")
	dst := filepath.Join(dir, "target")
	writeTest(t, src, []byte("new"))
	writeTest(t, dst, []byte("old"))
	r := runOperation(context.Background(), c, request{ID: "atomic", Method: "upload", Path: src, Destination: dst, Policy: "replace"}, func(response) {})
	if r.Status != "failed" {
		t.Fatal(r)
	}
	assertContent(t, dst, []byte("old"))
}

func TestCommitNoClobberEvenIfTargetAppearsLate(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	root, e := os.OpenRoot(dir)
	if e != nil {
		t.Fatal(e)
	}
	defer root.Close()
	for _, remote := range []bool{false, true} {
		writeTest(t, filepath.Join(dir, "temp"), []byte("new"))
		writeTest(t, filepath.Join(dir, "target"), []byte("old"))
		fs := filesystem{root: root}
		temp, target := "temp", "target"
		if remote {
			fs = filesystem{remote: c}
			temp = filepath.Join(dir, temp)
			target = filepath.Join(dir, target)
		}
		if e = fs.commit(temp, target, false); e == nil {
			t.Fatal("late target clobbered")
		}
		assertContent(t, filepath.Join(dir, "target"), []byte("old"))
	}
}
func TestActiveFileChangeCommitsWithWarning(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	src := filepath.Join(dir, "source.log")
	dst := filepath.Join(dir, "target.log")
	writeTest(t, src, bytes.Repeat([]byte("x"), 2*1024*1024))
	writeTest(t, dst, []byte("old"))
	changed := false
	warned := false
	r := runOperation(context.Background(), c, request{ID: "change", Method: "upload", Path: src, Destination: dst, Policy: "replace"}, func(event response) {
		if event.Event == "progress" && !changed {
			changed = true
			writeTest(t, src, []byte("changed"))
		}
		if event.Event == "item" && event.Status == "warning" {
			warned = true
		}
	})
	if r.Status != "completed" {
		t.Fatal(r)
	}
	if !warned {
		t.Fatal("expected warning when source changed mid-transfer")
	}
}

func TestMkdirAndCreateDoNotForceRestrictiveMode(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	oldMask := syscall.Umask(0o022)
	defer syscall.Umask(oldMask)

	mkdirPath := filepath.Join(dir, "webroot")
	createPath := filepath.Join(dir, "index.html")
	perform(t, c, request{Method: "mkdir", Path: mkdirPath})
	perform(t, c, request{Method: "create", Path: createPath})

	dirInfo, err := os.Stat(mkdirPath)
	if err != nil {
		t.Fatal(err)
	}
	if dirInfo.Mode().Perm()&0o055 == 0 {
		t.Fatalf("mkdir forced restrictive permissions: %o", dirInfo.Mode().Perm())
	}
	fileInfo, err := os.Stat(createPath)
	if err != nil {
		t.Fatal(err)
	}
	if fileInfo.Mode().Perm()&0o044 == 0 {
		t.Fatalf("create forced restrictive permissions: %o", fileInfo.Mode().Perm())
	}
}
func TestRecursiveDeleteCancellationKeepsRemainingTree(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	tree := filepath.Join(dir, "tree")
	os.Mkdir(tree, 0700)
	for _, name := range []string{"a", "b", "c"} {
		writeTest(t, filepath.Join(tree, name), []byte("x"))
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	r := runOperation(ctx, c, request{ID: "delete", Method: "delete", Path: tree}, func(event response) {
		if event.Event == "item" && event.Status == "completed" {
			cancel()
		}
	})
	if r.Status != "cancelled" || r.Succeeded != 1 {
		t.Fatal(r)
	}
	items, e := os.ReadDir(tree)
	if e != nil || len(items) != 2 {
		t.Fatalf("remaining tree %v %v", items, e)
	}
}

func TestKeepBothNamingForDotfilesAndDirectories(t *testing.T) {
	c := writableClient(t)
	dir := t.TempDir()
	root, err := os.OpenRoot(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	fs := filesystem{root: root}
	_ = c

	writeTest(t, filepath.Join(dir, ".env"), []byte("1"))
	writeTest(t, filepath.Join(dir, "index.html"), []byte("1"))
	if err := os.Mkdir(filepath.Join(dir, "v1.0"), 0755); err != nil {
		t.Fatal(err)
	}

	envDst, _, _, err := chooseDestination(fs, ".env", "keepBoth")
	if err != nil || envDst != ".env (1)" {
		t.Fatalf("dotfile keepBoth got %q err=%v", envDst, err)
	}
	htmlDst, _, _, err := chooseDestination(fs, "index.html", "keepBoth")
	if err != nil || htmlDst != "index (1).html" {
		t.Fatalf("file keepBoth got %q err=%v", htmlDst, err)
	}
	dirDst, _, _, err := chooseDestination(fs, "v1.0", "keepBoth")
	if err != nil || dirDst != "v1.0 (1)" {
		t.Fatalf("dir keepBoth got %q err=%v", dirDst, err)
	}
}
