// FileManager's private SFTP bridge. It never loads identity contents.
package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"path"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode/utf8"

	"github.com/pkg/sftp"
)

type site struct {
	ReadOnly    bool   `json:"readOnly"`
	Host        string `json:"host"`
	User        string `json:"user"`
	Port        *int   `json:"port"`
	Identity    string `json:"identity"`
	InitialPath string `json:"initialPath"`
}
type request struct {
	ctx         context.Context
	ID          string `json:"id"`
	Method      string `json:"method"`
	Site        *site  `json:"site"`
	Path        string `json:"path"`
	Destination string `json:"destination"`
	Policy      string `json:"policy"`
	Mode        uint32 `json:"permissions"`
	Target      string `json:"target"`
	Recovery    string `json:"recovery"`
}
type entry struct {
	Name     string `json:"name"`
	Path     string `json:"path"`
	Size     int64  `json:"size"`
	Modified int64  `json:"modified"`
	Mode     string `json:"mode"`
	Kind     string `json:"kind"`
	Target   string `json:"target,omitempty"`
}
type response struct {
	Disk       *diskUsage `json:"disk,omitempty"`
	DiskStatus string     `json:"diskStatus,omitempty"`
	ID         string     `json:"id"`
	OK         bool       `json:"ok"`
	Path       string     `json:"path,omitempty"`
	Entries    []entry    `json:"entries,omitempty"`
	Error      string     `json:"error,omitempty"`
	Code       string     `json:"code,omitempty"`
	Truncated  bool       `json:"truncated,omitempty"`
	Diagnostic string     `json:"diagnostic,omitempty"`
	Event      string     `json:"event,omitempty"`
	Done       int64      `json:"done,omitempty"`
	Total      int64      `json:"total,omitempty"`
	Status     string     `json:"status,omitempty"`
	Succeeded  int        `json:"succeeded,omitempty"`
	Failed     int        `json:"failed,omitempty"`
	Skipped    int        `json:"skipped,omitempty"`
}

var hostPattern = regexp.MustCompile(`^[A-Za-z0-9._:%-]+$`)
var userPattern = regexp.MustCompile(`^[A-Za-z0-9._@\\-]+$`)

func sshArgs(s site) ([]string, error) {
	if s.Host == "" || strings.HasPrefix(s.Host, "-") || !hostPattern.MatchString(s.Host) {
		return nil, errors.New("无效的服务器地址")
	}
	if s.User != "" && (strings.HasPrefix(s.User, "-") || !userPattern.MatchString(s.User)) {
		return nil, errors.New("无效的用户名")
	}
	args := []string{"-T", "-o", "StrictHostKeyChecking=ask", "-o", "UpdateHostKeys=no",
		"-o", "ForwardAgent=no", "-o", "ForwardX11=no", "-o", "ClearAllForwardings=yes",
		"-o", "PermitLocalCommand=no", "-o", "RemoteCommand=none", "-o", "ControlMaster=no",
		"-o", "ControlPath=none", "-o", "ConnectTimeout=15", "-o", "ConnectionAttempts=1",
		"-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2", "-o", "NumberOfPasswordPrompts=3"}
	if s.User != "" {
		args = append(args, "-l", s.User)
	}
	if s.Port != nil {
		if *s.Port < 1 || *s.Port > 65535 {
			return nil, errors.New("无效的端口")
		}
		args = append(args, "-p", fmt.Sprint(*s.Port))
	}
	if s.Identity != "" {
		if !filepath.IsAbs(s.Identity) || strings.ContainsAny(s.Identity, "\x00\r\n") {
			return nil, errors.New("身份文件必须是绝对路径")
		}
		args = append(args, "-o", "IdentitiesOnly=yes", "-i", s.Identity)
	}
	return append(args, "-s", "--", s.Host, "sftp"), nil
}

// Bounded stderr retained for classification only. Raw server messages are not logged or returned.
type tailBuffer struct {
	mu   sync.Mutex
	data []byte
}

func (b *tailBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.data = append(b.data, p...)
	if len(b.data) > 8192 {
		b.data = append([]byte(nil), b.data[len(b.data)-8192:]...)
	}
	return len(p), nil
}
func (b *tailBuffer) text() string { b.mu.Lock(); defer b.mu.Unlock(); return string(b.data) }

type session struct {
	readOnly     bool
	diskTimedOut bool
	client       *sftp.Client
	cmd          *exec.Cmd
	cancel       context.CancelFunc
	wait         chan error
	stderr       *tailBuffer
	once         sync.Once
}

func (s *session) close() {
	s.once.Do(func() {
		s.cancel()
		if s.cmd.Process != nil {
			_ = syscall.Kill(-s.cmd.Process.Pid, syscall.SIGTERM)
		}
		if s.client != nil {
			_ = s.client.Close()
		}
		select {
		case <-s.wait:
		case <-time.After(2 * time.Second):
			if s.cmd.Process != nil {
				_ = syscall.Kill(-s.cmd.Process.Pid, syscall.SIGKILL)
			}
			<-s.wait
		}
	})
}

func connect(ctx context.Context, config site, askpass string) (*session, error) {
	return connectUsing(ctx, config, askpass, nil)
}

// configure is an internal test seam, never populated from the wire or environment.
func connectUsing(ctx context.Context, config site, askpass string, configure func(*exec.Cmd)) (*session, error) {
	args, err := sshArgs(config)
	if err != nil {
		return nil, err
	}
	if !filepath.IsAbs(askpass) {
		return nil, errors.New("认证辅助程序未正确打包")
	}
	childCtx, cancel := context.WithCancel(ctx)
	cmd := exec.CommandContext(childCtx, "/usr/bin/ssh", args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error {
		if cmd.Process != nil {
			return syscall.Kill(-cmd.Process.Pid, syscall.SIGTERM)
		}
		return nil
	}
	cmd.WaitDelay = 2 * time.Second
	env := make([]string, 0, len(os.Environ())+4)
	for _, v := range os.Environ() {
		if !strings.HasPrefix(v, "SSH_ASKPASS=") && !strings.HasPrefix(v, "SSH_ASKPASS_REQUIRE=") &&
			!strings.HasPrefix(v, "FM_AUTH_DESTINATION=") {
			env = append(env, v)
		}
	}
	cmd.Env = append(env, "SSH_ASKPASS="+askpass, "SSH_ASKPASS_REQUIRE=force", "FM_AUTH_DESTINATION="+config.Host, "LC_ALL=C")
	if configure != nil {
		configure(cmd)
	}
	stderr := &tailBuffer{}
	cmd.Stderr = stderr
	stdin, err := cmd.StdinPipe()
	if err != nil {
		cancel()
		return nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		cancel()
		_ = stdin.Close()
		return nil, err
	}
	if err = cmd.Start(); err != nil {
		cancel()
		_ = stdin.Close()
		_ = stdout.Close()
		return nil, err
	}
	sess := &session{cmd: cmd, cancel: cancel, wait: make(chan error, 1), stderr: stderr}
	go func() { sess.wait <- cmd.Wait() }()
	// Bound the entire authentication + subsystem handshake; closing kills Askpass in the process group.
	handshake := time.AfterFunc(120*time.Second, cancel)
	client, err := sftp.NewClientPipe(
		stdout, stdin,
		sftp.UseConcurrentWrites(true),
		sftp.UseConcurrentReads(true),
		sftp.MaxConcurrentRequestsPerFile(32),
	)
	handshake.Stop()
	if err != nil {
		raw := stderr.text()
		sess.close()
		return nil, &connectionError{summary: classifyConnection(raw), diagnostic: sanitizeDiagnostic(raw)}
	}
	sess.client = client
	return sess, nil
}

type connectionError struct {
	summary    string
	diagnostic string
}

func (e *connectionError) Error() string { return e.summary }

func sanitizeDiagnostic(stderr string) string {
	var cleaned strings.Builder
	for _, r := range strings.TrimSpace(stderr) {
		if r == '\n' || r == '\t' || (r >= 0x20 && r != 0x7f) {
			cleaned.WriteRune(r)
		}
	}
	s := strings.TrimSpace(cleaned.String())
	const maxBytes = 1500
	if len(s) <= maxBytes {
		return s
	}
	start := len(s) - maxBytes
	for start < len(s) && !utf8.RuneStart(s[start]) {
		start++
	}
	return s[start:]
}

func classifyConnection(stderr string) string {
	switch {
	case strings.Contains(stderr, "REMOTE HOST IDENTIFICATION HAS CHANGED"):
		return "服务器主机密钥已变化，连接已阻止。请通过可信渠道核对后处理 known_hosts。"
	case strings.Contains(stderr, "Host key verification failed"):
		return "主机身份未通过确认，连接已取消。"
	case strings.Contains(stderr, "UNPROTECTED PRIVATE KEY"), strings.Contains(stderr, "Permissions") && strings.Contains(stderr, "are too open"):
		return "私钥文件权限过宽（需设为 600），OpenSSH 已拒绝使用。"
	case strings.Contains(stderr, "Too many authentication failures"):
		return "尝试的 SSH 密钥过多，服务器拒绝连接。请在服务器设置中指定身份文件。"
	case strings.Contains(stderr, "no matching host key type"), strings.Contains(stderr, "no matching key exchange"), strings.Contains(stderr, "no matching cipher"):
		return "SSH 加密算法协商失败（服务器版本可能较旧），请在 ~/.ssh/config 中配置兼容算法。"
	case strings.Contains(stderr, "Permission denied"):
		return "认证失败或已取消。请检查用户名、密码、所选身份或 SSH agent。"
	case strings.Contains(stderr, "subsystem request failed"):
		return "SSH 已连接，但服务器没有提供可用的 SFTP 子系统。"
	case strings.Contains(stderr, "Could not resolve hostname"):
		return "无法解析服务器地址。请检查域名或 SSH 配置别名。"
	case strings.Contains(stderr, "No route to host"), strings.Contains(stderr, "Network is unreachable"):
		return "无法到达服务器网络。请检查网络、VPN 或防火墙。"
	case strings.Contains(stderr, "Connection refused"):
		return "服务器拒绝连接。请检查 SSH 端口和服务状态。"
	case strings.Contains(stderr, "Connection reset"), strings.Contains(stderr, "kex_exchange_identification"):
		return "连接被服务器重置，请检查 SSH 服务状态或防火墙限制。"
	case strings.Contains(stderr, "timed out"):
		return "连接超时。请检查网络、VPN 和服务器地址。"
	default:
		return "SSH/SFTP 连接失败、超时或已取消。请检查连接配置及认证提示。"
	}
}

var errNotDirectory = errors.New("目标不是目录")

func listDirectory(ctx context.Context, client *sftp.Client, directory string) (string, []entry, bool, error) {
	if directory == "" || directory == "~" {
		directory = "."
	} else if strings.HasPrefix(directory, "~/") {
		directory = strings.TrimPrefix(directory, "~/")
		if directory == "" {
			directory = "."
		}
	}
	if !utf8.ValidString(directory) || strings.ContainsRune(directory, '\x00') {
		return "", nil, false, errors.New("无效路径")
	}
	resolved, err := client.RealPath(directory)
	if err != nil {
		return "", nil, false, err
	}
	if !utf8.ValidString(resolved) {
		return "", nil, false, errors.New("目录路径不是有效 UTF-8")
	}
	files, err := client.ReadDirContext(ctx, resolved)
	if err != nil {
		if info, statErr := client.Stat(resolved); statErr == nil && !info.IsDir() {
			return "", nil, false, errNotDirectory
		}
		return "", nil, false, err
	}
	sort.Slice(files, func(i, j int) bool {
		iDir := files[i].IsDir() && files[i].Mode()&os.ModeSymlink == 0
		jDir := files[j].IsDir() && files[j].Mode()&os.ModeSymlink == 0
		if iDir != jDir {
			return iDir
		}
		return files[i].Name() < files[j].Name()
	})
	// Bound JSON frame size; the library currently gathers the listing before returning.
	truncated := len(files) > 10000
	if truncated {
		files = files[:10000]
	}
	entries := make([]entry, 0, len(files))
	frameBytes := 0
	resolvedLinks := 0
	for _, f := range files {
		name := f.Name()
		if !utf8.ValidString(name) {
			truncated = true
			continue
		}
		if name == "." || name == ".." || strings.ContainsAny(name, "/\x00") {
			continue
		}
		kind := "special"
		if f.Mode().IsRegular() {
			kind = "file"
		}
		if f.IsDir() {
			kind = "directory"
		}
		var target string
		fullPath := path.Join(resolved, name)
		if f.Mode()&os.ModeSymlink != 0 {
			kind = "symlink"
			if resolvedLinks < 200 {
				resolvedLinks++
				if linkTarget, linkErr := client.ReadLink(fullPath); linkErr == nil && utf8.ValidString(linkTarget) {
					target = linkTarget
				}
			}
		}
		item := entry{Name: name, Path: fullPath, Size: f.Size(), Modified: f.ModTime().Unix(), Mode: f.Mode().String(), Kind: kind, Target: target}
		frameBytes += 128 + len(name)*2 + len(fullPath)*2 + len(item.Mode) + len(item.Kind) + len(target)*2
		if frameBytes > 4*1024*1024 {
			truncated = true
			break
		}
		entries = append(entries, item)
	}
	return resolved, entries, truncated, nil
}

func serve(ctx context.Context, input io.Reader, output io.Writer, askpass string) {
	serveUsing(ctx, input, output, askpass, connect)
}

// Dependency seam for testing the entire control stream against a real SSH session.
func serveUsing(ctx context.Context, input io.Reader, output io.Writer, askpass string, dial func(context.Context, site, string) (*session, error)) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	requests := make(chan request, 8)
	var outMu sync.Mutex
	var cancelMu sync.Mutex
	cancels := map[string]context.CancelFunc{}
	send := func(r response) {
		outMu.Lock()
		defer outMu.Unlock()
		if err := json.NewEncoder(output).Encode(r); err != nil {
			cancel()
		}
	}
	go func() {
		defer cancel()
		scanner := bufio.NewScanner(input)
		scanner.Buffer(make([]byte, 4096), 64*1024)
		for scanner.Scan() {
			var r request
			if err := json.Unmarshal(scanner.Bytes(), &r); err != nil || r.ID == "" {
				send(response{ID: r.ID, Code: "invalid_request", Error: "请求格式无效"})
				continue
			}
			if r.Method == "cancel" {
				cancelMu.Lock()
				if stop := cancels[r.Target]; stop != nil {
					stop()
				}
				cancelMu.Unlock()
				send(response{ID: r.ID, OK: true})
				continue
			}
			if isOperation(r.Method) {
				cancelMu.Lock()
				opCtx, stop := context.WithCancel(ctx)
				cancels[r.ID] = stop
				cancelMu.Unlock()
				r.ctx = opCtx
			}
			if r.Method == "disconnect" {
				send(response{ID: r.ID, OK: true})
				return
			}
			select {
			case requests <- r:
			case <-ctx.Done():
				return
			}
		}
	}()
	var current *session
	var disconnected <-chan struct{}
	var opWG sync.WaitGroup
	opSem := make(chan struct{}, 1)
	isTransferMethod := func(m string) bool {
		return m == "upload" || m == "download" || m == "copy" || m == "cleanup"
	}
	defer func() {
		cancel()
		if current != nil {
			current.close()
		}
		opWG.Wait()
	}()
	for {
		select {
		case <-ctx.Done():
			return
		case <-disconnected:
			return
		case r := <-requests:
			result := response{ID: r.ID}
			switch r.Method {
			case "ping":
				result.OK = true
			case "connect":
				disconnected = nil
				cancelMu.Lock()
				for _, stop := range cancels {
					stop()
				}
				cancelMu.Unlock()
				if current != nil {
					current.close()
					current = nil
				}
				opWG.Wait()
				if r.Site == nil {
					result.Code = "invalid_request"
					result.Error = "缺少连接配置"
					break
				}
				var err error
				current, err = dial(ctx, *r.Site, askpass)
				if err != nil {
					result.Code = "connection"
					result.Error = err.Error()
					var ce *connectionError
					if errors.As(err, &ce) {
						result.Diagnostic = ce.diagnostic
					}
					break
				}
				current.readOnly = r.Site.ReadOnly
				done := make(chan struct{})
				disconnected = done
				go func(c *sftp.Client) { _ = c.Wait(); close(done) }(current.client)
				result.Path, result.Entries, result.Truncated, err = listDirectory(ctx, current.client, r.Site.InitialPath)
				if err != nil {
					// A failed initial path must not masquerade as an authentication error.
					result.Path, result.Entries, result.Truncated, err = listDirectory(ctx, current.client, ".")
				}
				if err != nil {
					current.close()
					current = nil
					disconnected = nil
					result.Code = "directory"
					result.Error = "已登录服务器，但无法打开起始目录。"
				} else {
					result.OK = true
				}
			case "list":
				if current == nil {
					result.Code = "disconnected"
					result.Error = "尚未连接服务器"
					break
				}
				var err error
				result.Path, result.Entries, result.Truncated, err = listDirectory(ctx, current.client, r.Path)
				if err != nil {
					if errors.Is(err, errNotDirectory) {
						result.Code = "not_directory"
						result.Error = "目标不是目录。"
					} else {
						result.Code = "directory"
						result.Error = "无法读取该目录：路径不存在、权限不足或连接已中断。"
					}
				} else {
					result.OK = true
				}
			case "upload", "download", "copy", "move", "delete", "mkdir", "create", "chmod", "cleanup":
				if current == nil {
					result.Error = "尚未连接服务器"
					break
				}
				if current.readOnly && r.Method != "download" {
					result.Code = "read_only"
					result.Error = "当前为只读连接，不能修改服务器文件。"
					break
				}
				if isTransferMethod(r.Method) {
					sess := current
					opReq := r
					opWG.Add(1)
					go func() {
						defer opWG.Done()
						defer func() {
							cancelMu.Lock()
							if stop := cancels[opReq.ID]; stop != nil {
								stop()
								delete(cancels, opReq.ID)
							}
							cancelMu.Unlock()
						}()
						select {
						case opSem <- struct{}{}:
							defer func() { <-opSem }()
						case <-opReq.ctx.Done():
							send(response{ID: opReq.ID, OK: true, Status: "cancelled"})
							return
						}
						finished := make(chan struct{})
						go func(opCtx context.Context, c *sftp.Client) {
							select {
							case <-finished:
								return
							case <-opCtx.Done():
							}
							timer := time.NewTimer(15 * time.Second)
							defer timer.Stop()
							select {
							case <-finished:
							case <-timer.C:
								_ = c.Close()
							}
						}(opReq.ctx, sess.client)
						res := runOperation(opReq.ctx, sess.client, opReq, send)
						close(finished)
						send(res)
					}()
					continue
				}
				result = runOperation(r.ctx, current.client, r, send)

			default:
				result.Code = "unsupported"
				result.Error = "不支持此文件操作。"
			}
			if result.OK && (r.Method == "connect" || r.Method == "list") {
				result.Disk, result.DiskStatus = current.readDiskUsage(ctx, result.Path, 2*time.Second)
			}
			cancelMu.Lock()
			if stop := cancels[r.ID]; stop != nil {
				stop()
				delete(cancels, r.ID)
			}
			cancelMu.Unlock()
			send(result)
		}
	}
}

func main() {
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer cancel()
	serve(ctx, os.Stdin, os.Stdout, os.Getenv("FM_ASKPASS_PATH"))
}
