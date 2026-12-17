//go:build integration

package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/pkg/sftp"
	"golang.org/x/crypto/ssh"
)

// These tests run the real macOS OpenSSH binary against an ephemeral, loopback-only
// SSH/SFTP fixture. All keys, host trust and SSH config are isolated in t.TempDir().
func TestSystemSSHIntegration(t *testing.T) {
	for _, mode := range []string{"key", "password", "agent", "keyboard-interactive", "mfa-rejected", "proxy-jump", "openssh-sftp", "encrypted-key", "first-host-accepted", "first-host-denied", "changed-host", "sftp-disabled"} {
		t.Run(mode, func(t *testing.T) {
			dir := t.TempDir()
			_, hostPrivate, err := ed25519.GenerateKey(rand.Reader)
			if err != nil {
				t.Fatal(err)
			}
			hostSigner, err := ssh.NewSignerFromKey(hostPrivate)
			if err != nil {
				t.Fatal(err)
			}
			_, userPrivate, err := ed25519.GenerateKey(rand.Reader)
			if err != nil {
				t.Fatal(err)
			}
			userSigner, err := ssh.NewSignerFromKey(userPrivate)
			if err != nil {
				t.Fatal(err)
			}
			keyBlock, err := ssh.MarshalPrivateKey(userPrivate, "test-only")
			if err != nil {
				t.Fatal(err)
			}
			identity := filepath.Join(dir, "test_identity")
			if err = os.WriteFile(identity, pem.EncodeToMemory(keyBlock), 0600); err != nil {
				t.Fatal(err)
			}
			if mode == "encrypted-key" {
				if out, err := exec.Command("/usr/bin/ssh-keygen", "-p", "-P", "", "-N", "fixture-only-password", "-f", identity).CombinedOutput(); err != nil {
					t.Fatalf("fixture key encryption: %v %s", err, out)
				}
			}
			agentSocket := filepath.Join(dir, "agent.sock")
			if mode == "agent" {
				agent := exec.Command("/usr/bin/ssh-agent", "-D", "-a", agentSocket)
				if err := agent.Start(); err != nil {
					t.Fatal(err)
				}
				defer func() { _ = agent.Process.Kill(); _ = agent.Wait() }()
				for i := 0; i < 100; i++ {
					if _, err := os.Stat(agentSocket); err == nil {
						break
					}
					time.Sleep(10 * time.Millisecond)
				}
				add := exec.Command("/usr/bin/ssh-add", identity)
				add.Env = []string{"SSH_AUTH_SOCK=" + agentSocket, "PATH=/usr/bin:/bin"}
				if out, err := add.CombinedOutput(); err != nil {
					t.Fatalf("fixture agent: %v %s", err, out)
				}
			}
			config := &ssh.ServerConfig{
				PublicKeyCallback: func(c ssh.ConnMetadata, key ssh.PublicKey) (*ssh.Permissions, error) {
					if mode != "password" && mode != "keyboard-interactive" && mode != "mfa-rejected" && string(key.Marshal()) == string(userSigner.PublicKey().Marshal()) {
						return nil, nil
					}
					return nil, errors.New("fixture key rejected")
				},
				PasswordCallback: func(c ssh.ConnMetadata, password []byte) (*ssh.Permissions, error) {
					if mode == "password" && string(password) == "fixture-only-password" {
						return nil, nil
					}
					return nil, errors.New("fixture password rejected")
				},
			}
			config.KeyboardInteractiveCallback = func(meta ssh.ConnMetadata, challenge ssh.KeyboardInteractiveChallenge) (*ssh.Permissions, error) {
				if mode != "keyboard-interactive" && mode != "mfa-rejected" {
					return nil, errors.New("not enabled")
				}
				answers, e := challenge("fixture", "two-step authentication", []string{"Password: ", "Verification code: "}, []bool{false, false})
				if e != nil {
					return nil, e
				}
				if len(answers) != 2 || answers[0] != "fixture-only-password" || answers[1] != "123456" || mode == "mfa-rejected" {
					return nil, errors.New("invalid challenge response")
				}
				return nil, nil
			}
			config.AddHostKey(hostSigner)
			listener, err := net.Listen("tcp", "127.0.0.1:0")
			if err != nil {
				t.Fatal(err)
			}
			defer listener.Close()
			port := listener.Addr().(*net.TCPAddr).Port
			serverDone := make(chan struct{})
			go func() {
				defer close(serverDone)
				conn, err := listener.Accept()
				if err != nil {
					return
				}
				defer conn.Close()
				_ = conn.SetDeadline(time.Now().Add(15 * time.Second))
				sshConn, channels, requests, err := ssh.NewServerConn(conn, config)
				if err != nil {
					return
				}
				defer sshConn.Close()
				go ssh.DiscardRequests(requests)
				for incoming := range channels {
					if incoming.ChannelType() != "session" {
						_ = incoming.Reject(ssh.UnknownChannelType, "session only")
						continue
					}
					channel, reqs, err := incoming.Accept()
					if err != nil {
						return
					}
					go func() {
						defer channel.Close()
						for req := range reqs {
							var payload struct{ Name string }
							valid := req.Type == "subsystem" && ssh.Unmarshal(req.Payload, &payload) == nil && payload.Name == "sftp" && mode != "sftp-disabled"
							_ = req.Reply(valid, nil)
							if valid {
								if mode == "openssh-sftp" {
									command := exec.Command("/usr/libexec/sftp-server", "-e")
									command.Stdin = channel
									command.Stdout = channel
									command.Stderr = io.Discard
									_ = command.Run()
									return
								}
								server, err := sftp.NewServer(channel)
								if err != nil {
									return
								}
								_ = server.Serve()
								_ = server.Close()
								return
							}
						}
					}()
				}
			}()
			knownKey := hostSigner.PublicKey()
			if mode == "changed-host" {
				knownKey = userSigner.PublicKey()
			}
			known := filepath.Join(dir, "known_hosts")
			if err = os.WriteFile(known, []byte(fmt.Sprintf("[127.0.0.1]:%d %s", port, ssh.MarshalAuthorizedKey(knownKey))), 0600); err != nil {
				t.Fatal(err)
			}
			if strings.HasPrefix(mode, "first-host-") {
				if err := os.WriteFile(known, nil, 0600); err != nil {
					t.Fatal(err)
				}
			}
			sshConfig := filepath.Join(dir, "config")
			text := fmt.Sprintf("Host *\n  UserKnownHostsFile %s\n  GlobalKnownHostsFile /dev/null\n  IdentityAgent none\n  IdentitiesOnly yes\n", known)
			if mode == "agent" {
				text = fmt.Sprintf("Host *\n  UserKnownHostsFile %s\n  GlobalKnownHostsFile /dev/null\n  IdentityAgent %s\n  IdentityFile none\n  IdentitiesOnly no\n", known, agentSocket)
			}
			if mode == "proxy-jump" {
				jumpPort, stopJump := startJumpFixture(t, config, port)
				defer stopJump()
				jumpKnown := fmt.Sprintf("[127.0.0.1]:%d %s", jumpPort, ssh.MarshalAuthorizedKey(knownKey))
				f, e := os.OpenFile(known, os.O_APPEND|os.O_WRONLY, 0600)
				if e != nil {
					t.Fatal(e)
				}
				_, _ = f.WriteString(jumpKnown)
				_ = f.Close()
				text = fmt.Sprintf("Host jump-fixture\n  HostName 127.0.0.1\n  Port %d\n  User fixture\n  IdentityFile %s\nHost 127.0.0.1\n  ProxyJump jump-fixture\n", jumpPort, identity) + text
			}
			if err = os.WriteFile(sshConfig, []byte(text), 0600); err != nil {
				t.Fatal(err)
			}
			askpass := filepath.Join(dir, "askpass")
			if err = os.WriteFile(askpass, []byte("#!/bin/sh\nprintf '%s\\n' 'fixture-only-password'\n"), 0700); err != nil {
				t.Fatal(err)
			}
			if mode == "keyboard-interactive" || mode == "mfa-rejected" {
				script := "#!/bin/sh\ncase \"$1\" in\n *'Verification code:'*) printf '123456\\n';;\n *) printf 'fixture-only-password\\n';;\nesac\n"
				if e := os.WriteFile(askpass, []byte(script), 0700); e != nil {
					t.Fatal(e)
				}
			}
			if mode == "first-host-accepted" {
				// The native helper recognizes only this explicit OpenSSH host prompt.
				script := "#!/bin/sh\ncase \"$1\" in\n  *'SHA256:'*'Are you sure you want to continue connecting'*) printf 'yes\\n';;\n  *) exit 1;;\nesac\n"
				if err := os.WriteFile(askpass, []byte(script), 0700); err != nil {
					t.Fatal(err)
				}
			}
			if mode == "first-host-denied" {
				if err := os.WriteFile(askpass, []byte("#!/bin/sh\nexit 1\n"), 0700); err != nil {
					t.Fatal(err)
				}
			}
			if err = os.WriteFile(filepath.Join(dir, "visible.txt"), []byte("hello"), 0600); err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()
			if mode == "agent" {
				identity = ""
			}
			session, err := connectUsing(ctx, site{Host: "127.0.0.1", User: "fixture", Port: &port, Identity: identity}, askpass, func(cmd *exec.Cmd) {
				cmd.Args = append([]string{cmd.Path, "-F", sshConfig}, cmd.Args[1:]...)
			})
			if mode == "mfa-rejected" {
				if err == nil {
					session.close()
					t.Fatal("rejected MFA connected")
				}
				return
			}
			if mode == "changed-host" {
				if err == nil {
					session.close()
					t.Fatal("changed host key accepted")
				}
				if !strings.Contains(err.Error(), "已阻止") {
					t.Fatal(err)
				}
				return
			}
			if mode == "first-host-denied" {
				if err == nil {
					session.close()
					t.Fatal("rejected first host accepted")
				}
				if !strings.Contains(err.Error(), "未通过确认") {
					t.Fatal(err)
				}
				return
			}
			if mode == "sftp-disabled" {
				if err == nil {
					session.close()
					t.Fatal("subsystem rejection ignored")
				}
				if !strings.Contains(err.Error(), "SFTP 子系统") {
					t.Fatal(err)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			_, entries, _, err := listDirectory(ctx, session.client, dir)
			if err != nil {
				session.close()
				t.Fatal(err)
			}
			found := false
			for _, e := range entries {
				if e.Name == "visible.txt" {
					found = true
				}
			}
			if !found {
				t.Fatal("test file missing")
			}
			if mode == "key" || mode == "openssh-sftp" {
				exerciseFileOperations(t, session.client, dir)
			}
			if mode == "key" {
				exerciseWireCancellation(t, session, dir)
			}
			session.close()
			select {
			case <-serverDone:
			case <-time.After(3 * time.Second):
				t.Fatal("SSH connection not cleaned up")
			}
		})
	}
}

func exerciseWireCancellation(t *testing.T, sess *session, dir string) {
	t.Helper()
	inputR, inputW := io.Pipe()
	outputR, outputW := io.Pipe()
	done := make(chan struct{})
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	go func() {
		defer close(done)
		defer outputW.Close()
		serveUsing(ctx, inputR, outputW, "", func(context.Context, site, string) (*session, error) { return sess, nil })
	}()
	defer inputW.Close()
	defer outputR.Close()
	encoder := json.NewEncoder(inputW)
	decoder := json.NewDecoder(outputR)
	if e := encoder.Encode(request{ID: "connect", Method: "connect", Site: &site{InitialPath: dir}}); e != nil {
		t.Fatal(e)
	}
	var result response
	if e := decoder.Decode(&result); e != nil || !result.OK {
		t.Fatalf("connect: %+v %v", result, e)
	}
	if result.DiskStatus != "available" || result.Disk == nil || result.Disk.Total <= 0 {
		t.Fatalf("connect capacity: %+v", result)
	}
	if e := encoder.Encode(request{ID: "list-disk", Method: "list", Path: dir}); e != nil {
		t.Fatal(e)
	}
	result = response{}
	if e := decoder.Decode(&result); e != nil || !result.OK || result.Disk == nil || result.Path != dir {
		t.Fatalf("list capacity: %+v %v", result, e)
	}
	source := filepath.Join(dir, "wire-source")
	target := filepath.Join(dir, "wire-target")
	writeTest(t, source, bytes.Repeat([]byte("x"), 4*1024*1024))
	writeTest(t, target, []byte("original"))
	if e := encoder.Encode(request{ID: "upload", Method: "upload", Path: source, Destination: target, Policy: "replace"}); e != nil {
		t.Fatal(e)
	}
	cancelled := false
	ack := false
	for {
		result = response{}
		if e := decoder.Decode(&result); e != nil {
			t.Fatal(e)
		}
		if result.Event == "progress" && !cancelled {
			cancelled = true
			if e := encoder.Encode(request{ID: "stop", Method: "cancel", Target: "upload"}); e != nil {
				t.Fatal(e)
			}
		}
		if result.ID == "stop" {
			ack = result.OK
		}
		if result.ID == "upload" && result.Event == "" {
			if result.Status != "cancelled" {
				t.Fatal(result)
			}
			break
		}
	}
	if !ack || !cancelled {
		t.Fatal("cancellation not acknowledged")
	}
	assertContent(t, target, []byte("original"))
	if e := encoder.Encode(request{ID: "disconnect", Method: "disconnect"}); e != nil {
		t.Fatal(e)
	}
	if e := decoder.Decode(&result); e != nil || !result.OK {
		t.Fatal(result, e)
	}
	select {
	case <-done:
	case <-ctx.Done():
		t.Fatal("protocol did not exit")
	}
}

// The jump host permits only forwarding to this test's final destination.
func startJumpFixture(t *testing.T, config *ssh.ServerConfig, targetPort int) (int, func()) {
	t.Helper()
	listener, e := net.Listen("tcp", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	done := make(chan struct{})
	ctx, cancel := context.WithCancel(context.Background())
	go func() {
		defer close(done)
		conn, e := listener.Accept()
		if e != nil {
			return
		}
		defer conn.Close()
		go func() { <-ctx.Done(); conn.Close() }()
		server, channels, requests, e := ssh.NewServerConn(conn, config)
		if e != nil {
			return
		}
		defer server.Close()
		go ssh.DiscardRequests(requests)
		for incoming := range channels {
			var payload struct {
				Host       string
				Port       uint32
				Origin     string
				OriginPort uint32
			}
			if incoming.ChannelType() != "direct-tcpip" || ssh.Unmarshal(incoming.ExtraData(), &payload) != nil || payload.Host != "127.0.0.1" || payload.Port != uint32(targetPort) {
				incoming.Reject(ssh.Prohibited, "fixture target only")
				continue
			}
			destination, e := net.Dial("tcp", fmt.Sprintf("127.0.0.1:%d", targetPort))
			if e != nil {
				incoming.Reject(ssh.ConnectionFailed, "failed")
				continue
			}
			channel, requests, e := incoming.Accept()
			if e != nil {
				destination.Close()
				continue
			}
			go ssh.DiscardRequests(requests)
			go func() {
				defer destination.Close()
				defer channel.Close()
				finished := make(chan struct{})
				go func() { io.Copy(channel, destination); channel.CloseWrite(); close(finished) }()
				io.Copy(destination, channel)
				destination.Close()
				<-finished
			}()
		}
	}()
	return listener.Addr().(*net.TCPAddr).Port, func() {
		cancel()
		listener.Close()
		select {
		case <-done:
		case <-time.After(3 * time.Second):
			t.Error("jump fixture did not exit")
		}
	}
}
