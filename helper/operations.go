package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/pkg/sftp"
)

func isOperation(m string) bool {
	switch m {
	case "upload", "download", "copy", "move", "delete", "mkdir", "create", "chmod", "cleanup":
		return true
	}
	return false
}

// Local accesses are confined by os.Root, including ancestors changed into links.
// Remote operations rely on SFTP paths, never shell quoting or server commands.
type fileHandle interface {
	io.Reader
	io.Writer
	io.Closer
	Stat() (os.FileInfo, error)
}
type filesystem struct {
	remote    *sftp.Client
	root      *os.Root
	localRoot string
}

func (f filesystem) stat(p string) (os.FileInfo, error) {
	if f.remote != nil {
		return f.remote.Lstat(p)
	}
	return f.root.Lstat(p)
}
func (f filesystem) open(p string, flags int) (fileHandle, error) {
	if f.remote != nil {
		return f.remote.OpenFile(p, flags)
	}
	return f.root.OpenFile(p, flags, 0600)
}
func (f filesystem) mkdir(p string) error {
	if f.remote != nil {
		return f.remote.Mkdir(p)
	}
	return f.root.Mkdir(p, 0755)
}
func (f filesystem) chmod(p string, m os.FileMode) error {
	if f.remote != nil {
		return f.remote.Chmod(p, m)
	}
	return f.root.Chmod(p, m)
}
func (f filesystem) remove(p string, dir bool) error {
	if f.remote != nil {
		if dir {
			return f.remote.RemoveDirectory(p)
		}
		return f.remote.Remove(p)
	}
	return f.root.Remove(p)
}
func (f filesystem) readDir(ctx context.Context, p string) ([]os.FileInfo, error) {
	if f.remote != nil {
		return f.remote.ReadDirContext(ctx, p)
	}
	h, e := f.root.Open(p)
	if e != nil {
		return nil, e
	}
	defer h.Close()
	return h.Readdir(-1)
}
func (f filesystem) commit(temp, dst string, replace bool) error {
	if f.remote != nil {
		if replace {
			if _, ok := f.remote.HasExtension("posix-rename@openssh.com"); !ok {
				return errors.New("服务器不支持原子替换，请选择保留两者")
			}
			return f.remote.PosixRename(temp, dst)
		}
		// hardlink is exclusive and prevents even a nonconforming server rename from clobbering.
		if _, ok := f.remote.HasExtension("hardlink@openssh.com"); ok {
			if e := f.remote.Link(temp, dst); e != nil {
				if os.IsExist(e) {
					return e
				}
				if _, se := f.remote.Lstat(dst); se == nil {
					return os.ErrExist
				}
				return f.remote.Rename(temp, dst)
			}
			_ = f.remote.Remove(temp)
			return nil
		}
		return f.remote.Rename(temp, dst) // SFTP v3 RENAME requires a nonexistent destination.
	}
	if replace {
		return f.root.Rename(temp, dst)
	}
	if e := f.root.Link(temp, dst); e != nil {
		if os.IsExist(e) {
			return e
		}
		if _, se := f.root.Lstat(dst); se == nil {
			return os.ErrExist
		}
		return f.root.Rename(temp, dst)
	}
	_ = f.root.Remove(temp)
	return nil
}
func validPath(p string) bool { return p != "" && utf8.ValidString(p) && !strings.ContainsRune(p, 0) }
func validName(p string) bool {
	return validPath(p) && p != "." && p != ".." && !strings.Contains(p, "/")
}
func nonce() string { var b [16]byte; _, _ = rand.Read(b[:]); return hex.EncodeToString(b[:]) }

func connectionLost(err error) bool {
	var status *sftp.StatusError
	if errors.As(err, &status) && (status.FxCode() == sftp.ErrSSHFxConnectionLost || status.FxCode() == sftp.ErrSSHFxNoConnection) {
		return true
	}
	return errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) || errors.Is(err, net.ErrClosed) || errors.Is(err, sftp.ErrSSHFxConnectionLost) || errors.Is(err, sftp.ErrSSHFxNoConnection)
}

var errOperationLimit = errors.New("超过单任务 100,000 项或 128 层限制，请分批处理")

type operationRunner struct {
	ctx       context.Context
	req       request
	emit      func(response)
	result    response
	visited   int
	last      time.Time
	uncertain bool
}

func (o *operationRunner) item(p, status string, err error) {
	if connectionLost(err) {
		o.uncertain = true
	}
	switch status {
	case "completed":
		o.result.Succeeded++
	case "skipped":
		o.result.Skipped++
	default:
		o.result.Failed++
		if err != nil && o.result.Error == "" {
			o.result.Error = err.Error()
		}
	}
	r := response{ID: o.req.ID, OK: true, Event: "item", Path: p, Status: status}
	if err != nil {
		r.Error = err.Error()
	}
	o.emit(r)
}
func (o *operationRunner) progress(p string, n, total int64) {
	if n != total && time.Since(o.last) < 100*time.Millisecond {
		return
	}
	o.last = time.Now()
	o.emit(response{ID: o.req.ID, OK: true, Event: "progress", Path: p, Done: n, Total: total})
}
func (o *operationRunner) check(depth int) error {
	if e := o.ctx.Err(); e != nil {
		return e
	}
	o.visited++
	if depth > 128 || o.visited > 100000 {
		return errOperationLimit
	}
	return nil
}

type progressReader struct {
	r    io.Reader
	size int64
	o    *operationRunner
	from string
	done int64
}

func (r *progressReader) Size() int64 { return r.size }

func (r *progressReader) Read(p []byte) (int, error) {
	if err := r.o.ctx.Err(); err != nil {
		return 0, err
	}
	n, err := r.r.Read(p)
	if n > 0 {
		r.done += int64(n)
		r.o.progress(r.from, r.done, r.size)
	}
	if err == nil {
		if ctxErr := r.o.ctx.Err(); ctxErr != nil {
			return n, ctxErr
		}
	}
	return n, err
}

type progressWriter struct {
	w     io.Writer
	total int64
	o     *operationRunner
	from  string
	done  int64
}

func (w *progressWriter) Write(p []byte) (int, error) {
	if err := w.o.ctx.Err(); err != nil {
		return 0, err
	}
	n, err := w.w.Write(p)
	if n > 0 {
		w.done += int64(n)
		w.o.progress(w.from, w.done, w.total)
	}
	if err == nil {
		if ctxErr := w.o.ctx.Err(); ctxErr != nil {
			return n, ctxErr
		}
	}
	return n, err
}

func (o *operationRunner) streamCopy(input, output fileHandle, from string, total int64) (int64, error) {
	sftpSrc, srcRemote := input.(*sftp.File)
	sftpDst, dstRemote := output.(*sftp.File)
	if !srcRemote && dstRemote {
		return sftpDst.ReadFrom(&progressReader{r: input, size: total, o: o, from: from})
	}
	if srcRemote && !dstRemote {
		return sftpSrc.WriteTo(&progressWriter{w: output, total: total, o: o, from: from})
	}
	if srcRemote && dstRemote {
		pr, pw := io.Pipe()
		errCh := make(chan error, 1)
		go func() {
			_, wErr := sftpSrc.WriteTo(pw)
			_ = pw.CloseWithError(wErr)
			errCh <- wErr
		}()
		done, rErr := sftpDst.ReadFrom(&progressReader{r: pr, size: total, o: o, from: from})
		_ = pr.CloseWithError(rErr)
		wErr := <-errCh
		if ctxErr := o.ctx.Err(); ctxErr != nil {
			return done, ctxErr
		}
		if rErr != nil {
			return done, rErr
		}
		if wErr != nil {
			return done, wErr
		}
		return done, nil
	}
	buffer := make([]byte, 128*1024)
	var done int64
	for {
		if e := o.ctx.Err(); e != nil {
			return done, e
		}
		n, readErr := input.Read(buffer)
		if n > 0 {
			written, writeErr := output.Write(buffer[:n])
			done += int64(written)
			if writeErr != nil {
				return done, writeErr
			}
			if written != n {
				return done, io.ErrShortWrite
			}
			o.progress(from, done, total)
		}
		if readErr == io.EOF {
			return done, nil
		}
		if readErr != nil {
			return done, readErr
		}
	}
}
func keepBothCandidate(p string, isDir bool, i int) string {
	dir, base := path.Split(p)
	if isDir {
		return dir + fmt.Sprintf("%s (%d)", base, i)
	}
	ext := path.Ext(base)
	if ext == "" || ext == base {
		return dir + fmt.Sprintf("%s (%d)", base, i)
	}
	stem := strings.TrimSuffix(base, ext)
	return dir + fmt.Sprintf("%s (%d)%s", stem, i, ext)
}

func chooseDestination(f filesystem, p, policy string) (string, bool, bool, error) {
	info, e := f.stat(p)
	if os.IsNotExist(e) {
		return p, false, false, nil
	}
	if e != nil {
		return p, false, false, e
	}
	switch policy {
	case "skip":
		return p, false, true, nil
	case "keepBoth":
		for i := 1; i <= 10000; i++ {
			candidate := keepBothCandidate(p, info.IsDir(), i)
			if _, e = f.stat(candidate); os.IsNotExist(e) {
				return candidate, false, false, nil
			} else if e != nil {
				return p, false, false, e
			}
		}
		return p, false, false, errors.New("无法生成不重复的文件名")
	case "replace":
		if info.Mode()&os.ModeSymlink != 0 || (!info.IsDir() && !info.Mode().IsRegular()) {
			return p, false, false, errors.New("无法覆盖符号链接或特殊文件")
		}
		return p, true, false, nil
	default:
		return p, false, false, errors.New("目标已存在，请先选择同名处理方式")
	}
}
func (o *operationRunner) copyTree(src, dst filesystem, from, to string, depth int) error {
	if e := o.check(depth); e != nil {
		return e
	}
	info, e := src.stat(from)
	if e != nil {
		return e
	}
	if info.Mode()&os.ModeSymlink != 0 || (!info.IsDir() && !info.Mode().IsRegular()) {
		o.item(from, "skipped", errors.New("符号链接和特殊文件不参与传输"))
		return nil
	}
	target, exists, skip, e := chooseDestination(dst, to, o.req.Policy)
	if e != nil {
		return e
	}
	if skip {
		o.item(to, "skipped", nil)
		return nil
	}
	if info.IsDir() {
		if exists {
			di, e := dst.stat(target)
			if e != nil {
				return e
			}
			if !di.IsDir() {
				return errors.New("目录与文件类型冲突，不能替换")
			}
		} else if e = dst.mkdir(target); e != nil {
			return e
		}
		children, e := src.readDir(o.ctx, from)
		if e != nil {
			return e
		}
		for _, child := range children {
			if e = o.ctx.Err(); e != nil {
				return e
			}
			if !validName(child.Name()) {
				o.item(from, "failed", errors.New("不支持的文件名，已跳过"))
				continue
			}
			a, b := path.Join(from, child.Name()), path.Join(target, child.Name())
			if e = o.copyTree(src, dst, a, b, depth+1); e != nil {
				if o.ctx.Err() != nil || errors.Is(e, errOperationLimit) || connectionLost(e) {
					return e
				}
				o.item(a, "failed", e)
			}
		}
		if !exists {
			perm := info.Mode().Perm()
			if dst.remote == nil {
				perm |= 0700
			}
			if e = dst.chmod(target, perm); e != nil {
				o.emit(response{ID: o.req.ID, OK: true, Event: "item", Path: target, Status: "warning", Error: "已创建目录，但未能同步权限：" + e.Error()})
			}
		}
		o.item(target, "completed", nil)
		return nil
	}
	if exists {
		di, e := dst.stat(target)
		if e != nil {
			return e
		}
		if !di.Mode().IsRegular() {
			return errors.New("目标不是普通文件")
		}
	}
	input, e := src.open(from, os.O_RDONLY)
	if e != nil {
		return e
	}
	defer input.Close()
	actual, e := input.Stat()
	if e != nil {
		return e
	}
	if !actual.Mode().IsRegular() {
		return errors.New("来源已变更，不是普通文件")
	}
	id := nonce()
	temp := path.Join(path.Dir(target), ".filemanager-"+id+".part")
	output, e := dst.open(temp, os.O_WRONLY|os.O_CREATE|os.O_EXCL)
	if e != nil {
		return e
	}
	closed := false
	committed := false
	var manifest string
	defer func() {
		if !closed {
			_ = output.Close()
		}
		if committed {
			if manifest != "" {
				_ = os.Remove(manifest)
			}
			return
		}
		if cleanupErr := dst.remove(temp, false); cleanupErr != nil && !os.IsNotExist(cleanupErr) {
			o.emit(response{ID: o.req.ID, OK: true, Event: "item", Path: temp, Status: "warning", Error: "临时文件清理未确认，请重新连接后检查"})
		} else if manifest != "" {
			_ = os.Remove(manifest)
		}
	}()
	record := stageRecord{Version: 1, ID: id, Path: temp, Destination: target, LocalRoot: dst.localRoot, Created: true}
	manifest, e = saveStage(o.req.Recovery, record)
	if e != nil {
		return e
	}
	if dst.remote != nil {
		_ = dst.chmod(temp, 0600)
	}
	done, e := o.streamCopy(input, output, from, actual.Size())
	if e != nil {
		return e
	}
	if after, statErr := input.Stat(); statErr == nil && (done != actual.Size() || after.Size() != actual.Size() || !after.ModTime().Equal(actual.ModTime())) {
		o.emit(response{ID: o.req.ID, OK: true, Event: "item", Path: from, Status: "warning", Error: "源文件在传输期间有更新，已保存当前读取到的内容"})
	}
	staged, e := output.Stat()
	if e != nil {
		return e
	}
	if staged.Size() != done {
		return errors.New("临时文件大小校验失败")
	}
	if e = output.Close(); e != nil {
		return e
	}
	closed = true
	if e = o.ctx.Err(); e != nil {
		return e
	}
	// Preserve ordinary permissions only; never propagate setuid/setgid/sticky bits.
	perm := info.Mode().Perm()
	if dst.remote == nil {
		perm |= 0600
	}
	if e = dst.chmod(temp, perm); e != nil {
		o.emit(response{ID: o.req.ID, OK: true, Event: "item", Path: target, Status: "warning", Error: "已传输文件，但未能同步权限：" + e.Error()})
	}
	if e = dst.commit(temp, target, exists); e != nil {
		return fmt.Errorf("提交未确认，请检查目标后重试：%w", e)
	}
	committed = true
	o.progress(target, done, done)
	o.item(target, "completed", nil)
	return nil
}
func (o *operationRunner) deleteTree(f filesystem, p string, depth int) error {
	if e := o.check(depth); e != nil {
		return e
	}
	info, e := f.stat(p)
	if e != nil {
		return e
	}
	if info.IsDir() {
		children, e := f.readDir(o.ctx, p)
		if e != nil {
			return e
		}
		failed := false
		for _, c := range children {
			if o.ctx.Err() != nil {
				return o.ctx.Err()
			}
			if !validName(c.Name()) {
				failed = true
				o.item(p, "failed", errors.New("不支持的文件名"))
				continue
			}
			child := path.Join(p, c.Name())
			if e = o.deleteTree(f, child, depth+1); e != nil {
				if o.ctx.Err() != nil || errors.Is(e, errOperationLimit) || connectionLost(e) {
					return e
				}
				failed = true
				o.item(child, "failed", e)
			}
		}
		if failed {
			return errors.New("部分子项未删除，已保留目录")
		}
	}
	if e = f.remove(p, info.IsDir()); e != nil {
		return e
	}
	o.item(p, "completed", nil)
	return nil
}
func runOperation(ctx context.Context, c *sftp.Client, r request, emit func(response)) response {
	if ctx == nil {
		ctx = context.Background()
	}
	o := operationRunner{ctx: ctx, req: r, emit: emit, result: response{ID: r.ID, OK: true}}
	remote := filesystem{remote: c}
	var err error
	if !validPath(r.Path) {
		err = errors.New("无效来源路径")
	} else if (r.Method == "upload" || r.Method == "download" || r.Method == "copy" || r.Method == "move") && !validPath(r.Destination) {
		err = errors.New("无效目标路径")
	}
	if err == nil {
		err = ctx.Err()
	}
	if err == nil {
		switch r.Method {
		case "upload", "download":
			localPath := r.Path
			if r.Method == "download" {
				localPath = r.Destination
			}
			if !filepath.IsAbs(localPath) {
				err = errors.New("本地路径必须是绝对路径")
				break
			}
			var root *os.Root
			root, err = os.OpenRoot(filepath.Dir(localPath))
			if err != nil {
				break
			}
			defer root.Close()
			local := filesystem{root: root, localRoot: filepath.Dir(localPath)}
			if r.Method == "upload" {
				err = o.copyTree(local, remote, filepath.Base(r.Path), r.Destination, 0)
			} else {
				err = o.copyTree(remote, local, r.Path, filepath.Base(r.Destination), 0)
			}
		case "copy", "move":
			// Canonical parents prevent aliases such as /a/link/../b from copying into itself.
			var a, b string
			a, err = c.RealPath(path.Dir(r.Path))
			if err != nil {
				break
			}
			b, err = c.RealPath(path.Dir(r.Destination))
			if err != nil {
				break
			}
			a = path.Join(a, path.Base(r.Path))
			b = path.Join(b, path.Base(r.Destination))
			if a == "/" || a == b || strings.HasPrefix(b, a+"/") {
				err = errors.New("目标不能是来源本身或其子目录")
				break
			}
			if r.Method == "copy" {
				err = o.copyTree(remote, remote, a, b, 0)
			} else {
				var skip bool
				b, _, skip, err = chooseDestination(remote, b, r.Policy)
				if err != nil {
					break
				}
				if skip {
					o.item(b, "skipped", nil)
					break
				}
				if _, e := remote.stat(b); e == nil {
					err = errors.New("移动不会覆盖已有目标，请使用保留两者")
					break
				} else if !os.IsNotExist(e) {
					err = e
					break
				}
				err = c.Rename(a, b)
				if err == nil {
					o.item(b, "completed", nil)
				}
			}
		case "delete":
			clean := path.Clean(r.Path)
			if clean == "/" || clean == "." || clean == ".." {
				err = errors.New("拒绝删除根目录或相对父目录")
				break
			}
			err = o.deleteTree(remote, clean, 0)
		case "cleanup":
			err = cleanStage(c, r.Path)
			if err == nil {
				o.item(r.Path, "completed", nil)
			}
		case "mkdir":
			err = remote.mkdir(r.Path)
			if err == nil {
				o.item(r.Path, "completed", nil)
			}
		case "create":
			var f fileHandle
			f, err = remote.open(r.Path, os.O_CREATE|os.O_EXCL|os.O_WRONLY)
			if err == nil {
				err = f.Close()
				if err == nil {
					o.item(r.Path, "completed", nil)
				}
			}
		case "chmod":
			var info os.FileInfo
			info, err = remote.stat(r.Path)
			if err != nil {
				break
			}
			if info.Mode()&os.ModeSymlink != 0 || r.Mode > 0777 {
				err = errors.New("仅可修改普通权限位，符号链接不支持此操作")
				break
			}
			err = remote.chmod(r.Path, os.FileMode(r.Mode))
			if err == nil {
				o.item(r.Path, "completed", nil)
			}
		default:
			err = errors.New("未知操作")
		}
	}
	if err != nil {
		if o.result.Error == "" {
			o.result.Error = err.Error()
		}
		o.item(r.Path, "failed", err)
	}
	o.result.Status = "completed"
	if o.uncertain {
		o.result.Status = "uncertain"
	} else if ctx.Err() != nil {
		o.result.Status = "cancelled"
	} else if o.result.Failed > 0 {
		o.result.Status = "failed"
	}
	return o.result
}
