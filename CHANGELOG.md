# Changelog

## 1.2.0 — 2026-12-18

A stability, performance, and usability overhaul focused on making daily VPS maintenance fast and reliable.

### Reliability & Performance
* **Concurrent pipelined SFTP transfers**: Enabled concurrent SFTP reads/writes (`MaxConcurrentRequestsPerFile(32)`), switched uploads/downloads/remote copies to streaming `ReadFrom` / `WriteTo` pipelines, and eliminated per-file `fsync` barriers and redundant cleanup round-trips.
* **Active file downloads**: Transferring files that are actively being written (such as live server logs) now commits with a warning instead of failing and deleting the transferred file.
* **Deadlock-free IPC & SSH diagnostics**: Replaced `HelperBridge` locking and `DispatchQueue.main.sync` with non-blocking GCD `DispatchSource` read/write queues; expanded SSH error classification and added an expandable "查看详情" diagnostic viewer when connections fail.
* **Permission & filesystem compatibility**: Remote `mkdir` and `create` now respect server `umask` instead of forcing `0700`/`0600`; downloads preserve owner readability; non-hardlink filesystems fall back gracefully to `Rename`; cancel timeout raised from 3s to 15s.
* **Safer state handling**: Fixed a deadlock that prevented cleaning local `.part` staging files while connected in read-only mode; prevented pruning/accidental deletion of hidden/filtered-out selections; avoided disconnecting active sessions when editing or removing inactive servers.

### Usability & Architecture
* **Decoupled browsing & transfers**: Directory navigation, attribute inspection, and quick file operations remain responsive while background transfers run.
* **Instant lightweight operations**: `mkdir`, `create`, `rename`, `move`, `delete`, and `chmod` execute directly without cluttering the transfer queue or writing task report directories.
* **Symlinks, `~`, and UI polish**: Display symlink targets (`→ target`), allow opening directory symlinks directly, support `~` path expansion, fix `keepBoth` naming for dotfiles (`.env (1)`) and dotted folders (`v1.0 (1)`), show full year in timestamps, pre-fill octal mode in permissions (`644` / `0644`), add empty-area context menu and drag-and-drop highlight, and rewrite UI copy into natural Chinese.
* **Code & test cleanup**: Deterministic pre-truncation directory sorting and O(1) frame size estimation in the Go helper; strong enum types (`EntryKind`, `ConflictPolicy`, `DiskStatus`, `JobState`), `LineFramer`, and `AppLogicTests` in `FileManagerCore`.

## 1.1.0 — 2026-09-24

Moorpath · 泊径: feature update for personal VPS workflows while preserving bundle ID, site config, and task journal compatibility.

* Per-server pinned folders (up to 20) and recent locations (up to 10), `⌘K` quick navigation, and `⌘⌥C` multi-selection path copying.
* Optional read-only connection mode enforced across UI and helper layers.
* Current-filesystem disk capacity indicator via SFTP `statvfs@openssh.com`, plus sensitive-filename permission prompts and system directory hints.

## 1.0.0 — 2026-09-20

Initial versioned desktop release with Universal DMG packaging (`local-unnotarized`).

* SSH/SFTP file browsing, recursive upload/download, create, rename, move, copy, permanent delete, and ordinary permissions.
* Bounded transfer queue with progress, cancellation, conflict policies, temporary staging, and crash recovery journals.
* Loopback OpenSSH integration test suite (MFA, `ProxyJump`, `ssh-agent`, host key verification) and macOS light/dark UI.
