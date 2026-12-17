package main

import (
	"context"
	"encoding/json"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/pkg/sftp"
)

func TestSSHArgumentsPreserveTrustAndInheritance(t *testing.T) {
	args, err := sshArgs(site{Host: "production"})
	if err != nil {
		t.Fatal(err)
	}
	for _, a := range args {
		if a == "-p" || a == "-l" {
			t.Fatalf("must inherit config: %v", args)
		}
	}
	joined := strings.Join(args, " ")
	for _, setting := range []string{"StrictHostKeyChecking=ask", "ForwardAgent=no", "ClearAllForwardings=yes", "ControlPath=none", "RemoteCommand=none"} {
		if !strings.Contains(joined, setting) {
			t.Fatal(setting)
		}
	}
	if !reflect.DeepEqual(args[len(args)-4:], []string{"-s", "--", "production", "sftp"}) {
		t.Fatal(args)
	}
}
func TestRejectMaliciousParameters(t *testing.T) {
	for _, host := range []string{"-oProxyCommand=id", "host;id", "$(id)", "host\nname", "host with space"} {
		if _, err := sshArgs(site{Host: host}); err == nil {
			t.Fatal("accepted", host)
		}
	}
	port := 65536
	if _, err := sshArgs(site{Host: "host", Port: &port}); err == nil {
		t.Fatal("invalid port")
	}
	if _, err := sshArgs(site{Host: "host", Identity: "key\nfile"}); err == nil {
		t.Fatal("invalid identity")
	}
}
func TestIdentityRemainsAnOpaquePath(t *testing.T) {
	name := "/not-present/a key with spaces"
	args, err := sshArgs(site{Host: "host", Identity: name})
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for i, a := range args {
		if a == "-i" && args[i+1] == name {
			found = true
		}
	}
	if !found {
		t.Fatal(args)
	}
}
func TestSFTPReadOnlyDirectoryOverPipe(t *testing.T) {
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "folder"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "中文 file.txt"), []byte("test"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("folder", filepath.Join(dir, "link")); err != nil {
		t.Fatal(err)
	}
	serverConn, clientConn := net.Pipe()
	server, err := sftp.NewServer(serverConn, sftp.ReadOnly())
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	go server.Serve()
	client, err := sftp.NewClientPipe(clientConn, clientConn)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	resolved, entries, truncated, err := listDirectory(context.Background(), client, dir)
	if err != nil {
		t.Fatal(err)
	}
	if resolved == "" || len(entries) != 3 || truncated {
		t.Fatalf("unexpected listing: %v", entries)
	}
	kinds := map[string]string{}
	for _, e := range entries {
		kinds[e.Name] = e.Kind
	}
	if kinds["folder"] != "directory" || kinds["link"] != "symlink" || kinds["中文 file.txt"] != "file" {
		t.Fatal(kinds)
	}
	if _, _, _, err = listDirectory(context.Background(), client, dir+"/missing"); err == nil {
		t.Fatal("missing directory accepted")
	}
	if err = client.Mkdir(filepath.Join(dir, "forbidden")); err == nil {
		t.Fatal("test server must reject writes")
	}
}
func TestProtocolErrorsAndDisconnect(t *testing.T) {
	inputR, inputW := io.Pipe()
	outputR, outputW := io.Pipe()
	done := make(chan struct{})
	go func() { serve(context.Background(), inputR, outputW, ""); outputW.Close(); close(done) }()
	encoder := json.NewEncoder(inputW)
	decoder := json.NewDecoder(outputR)
	for _, method := range []string{"ping", "list", "delete", "disconnect"} {
		if err := encoder.Encode(request{ID: method, Method: method}); err != nil {
			t.Fatal(err)
		}
		var r response
		if err := decoder.Decode(&r); err != nil {
			t.Fatal(err)
		}
		if r.ID != method {
			t.Fatal(r)
		}
		if (method == "ping" || method == "disconnect") != r.OK {
			t.Fatal(r)
		}
	}
	inputW.Close()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("helper did not exit")
	}
}
func TestStderrIsBoundedAndClassified(t *testing.T) {
	b := &tailBuffer{}
	b.Write([]byte(strings.Repeat("private diagnostic", 2000)))
	if len(b.text()) != 8192 {
		t.Fatal(len(b.text()))
	}
	message := classifyConnection("Permission denied secret-server-path")
	if strings.Contains(message, "secret-server-path") {
		t.Fatal("raw diagnostic leaked")
	}
	if !strings.Contains(classifyConnection("REMOTE HOST IDENTIFICATION HAS CHANGED"), "已阻止") {
		t.Fatal("trust change not classified")
	}
	if !strings.Contains(classifyConnection("Permissions 0644 for '/key' are too open."), "600") {
		t.Fatal("open private key permissions not classified")
	}
	if !strings.Contains(classifyConnection("Unable to negotiate with host: no matching host key type found."), "算法") {
		t.Fatal("algorithm mismatch not classified")
	}
	if !strings.Contains(classifyConnection("Received disconnect from host: 2: Too many authentication failures"), "密钥过多") {
		t.Fatal("too many auth failures not classified")
	}
	raw := "\x00\x07line1\n" + strings.Repeat("a", 2000)
	sanitized := sanitizeDiagnostic(raw)
	if strings.ContainsRune(sanitized, '\x00') || strings.ContainsRune(sanitized, '\x07') {
		t.Fatal("control characters not stripped")
	}
	if len(sanitized) > 1500 {
		t.Fatalf("diagnostic exceeded limit: %d", len(sanitized))
	}
}
func TestSessionCloseReapsChild(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cmd := exec.CommandContext(ctx, "/bin/sleep", "30")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	s := &session{cmd: cmd, cancel: cancel, wait: make(chan error, 1)}
	go func() { s.wait <- cmd.Wait() }()
	s.close()
	s.close()
	if cmd.ProcessState == nil {
		t.Fatal("child not reaped")
	}
}

func TestListDirectorySymlinkTargetAndTilde(t *testing.T) {
	dir := t.TempDir()
	sub := filepath.Join(dir, "sub")
	if err := os.Mkdir(sub, 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("../sub", filepath.Join(dir, "link-to-sub")); err != nil {
		t.Fatal(err)
	}
	serverConn, clientConn := net.Pipe()
	server, err := sftp.NewServer(serverConn, sftp.WithServerWorkingDirectory(dir))
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	go server.Serve()
	client, err := sftp.NewClientPipe(clientConn, clientConn)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()

	resolved, entries, _, err := listDirectory(context.Background(), client, "~")
	if err != nil {
		t.Fatal(err)
	}
	if resolved == "" {
		t.Fatal("expected resolved path for ~")
	}
	var linkTarget string
	for _, e := range entries {
		if e.Name == "link-to-sub" {
			linkTarget = e.Target
		}
	}
	if linkTarget != "../sub" {
		t.Fatalf("expected symlink target ../sub, got %q", linkTarget)
	}
	if _, _, _, err := listDirectory(context.Background(), client, "~/sub"); err != nil {
		t.Fatalf("expected ~/sub to resolve: %v", err)
	}
}

func TestListConcurrentlyDuringActiveTransfer(t *testing.T) {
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
	dir := t.TempDir()
	src := filepath.Join(dir, "big.bin")
	dst := filepath.Join(dir, "big-remote.bin")
	writeTest(t, src, []byte(strings.Repeat("x", 4*1024*1024)))

	if err := encoder.Encode(request{ID: "conn", Method: "connect", Site: &site{InitialPath: dir}}); err != nil {
		t.Fatal(err)
	}
	var res response
	if err := decoder.Decode(&res); err != nil || !res.OK {
		t.Fatalf("connect failed: %+v %v", res, err)
	}

	if err := encoder.Encode(request{ID: "up", Method: "upload", Path: src, Destination: dst, Policy: "replace"}); err != nil {
		t.Fatal(err)
	}
	if err := encoder.Encode(request{ID: "ls", Method: "list", Path: dir}); err != nil {
		t.Fatal(err)
	}

	sawListBeforeUploadDone := false
	sawUploadDone := false
	for !sawUploadDone {
		res = response{}
		if err := decoder.Decode(&res); err != nil {
			t.Fatal(err)
		}
		if res.ID == "ls" && res.OK {
			if !sawUploadDone {
				sawListBeforeUploadDone = true
			}
		}
		if res.ID == "up" && res.Event == "" {
			if !res.OK || res.Status != "completed" {
				t.Fatalf("upload failed: %+v", res)
			}
			sawUploadDone = true
		}
	}
	if !sawListBeforeUploadDone {
		t.Fatal("expected list response concurrently without waiting behind upload")
	}
}
