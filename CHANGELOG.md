# Changelog

## 1.1.0 — 2026-09-24

Moorpath · 泊径: the first feature update for personal VPS workflows. Renamed the app and release artifacts while keeping the bundle identifier, site storage and task journals compatible.

- Per-server pinned folders (20) and recent successful locations (10), quick navigation with ⌘K, explicit common VPS paths, and multi-selection absolute-path copying with ⌘⌥C.
- Optional read-only connections, enforced at UI, enqueue, dispatch and helper boundaries. Browsing/downloads remain available; writes, retries and remote cleanup cannot bypass the session policy.
- Filename-based sensitive-file hints and confirmation before opening group/other permissions. Contextual hints for configuration, logs and web/service directories.
- Regression coverage for legacy configuration, task identity, bounded navigation metadata and helper-level write rejection with successful downloads.


- Add a compact used/total capacity bar for the current remote directory's filesystem, with account-available space in its tooltip and accessible description. Refresh on connection, directory listing and post-task refresh; unsupported, invalid or timed-out capacity queries degrade without blocking file operations.
- Document native UI constraints in DESIGN.md and record naming/product research without changing the application name.

## 1.0.0 — 2026-09-20

First versioned desktop distribution, with a local unnotarized Universal DMG.

- SSH/SFTP file management: uploads/downloads, recursive directories, create, rename, move, copy, permanent delete and ordinary permissions.
- Bounded queue, current-file progress, conflict policy, cancellation and explicit retries. Temporary writes protect existing destinations; unsupported atomic replacements fail safely.
- Persistent task history and reports. Interrupted tasks are restored for review and never automatically replayed. Recorded temporary files can be checked and cleaned after reconnecting the original site.
- Safe sleep disconnect, explicit reconnect, ordered protocol backpressure and cached file-list sorting.
- Added MFA, ProxyJump, native OpenSSH SFTP and recovery regression coverage, 128 MiB transfer and 12,000-item directory measurements.
- Light/dark native UI, compact-window check, accessibility labels, file-operation keyboard shortcuts and app icon.
- Universal build, optional Developer ID/notarization pipeline, verified copy-install DMG, SHA-256 and macOS CI workflow.

Distribution limits: this build lacks Developer ID/notarization, and Intel/minimum macOS physical compatibility has not been verified. No password storage, automatic write replay, resume, sync, ACL/xattr cloning or trash. See README and release acceptance for tested scope.

## 0.2.0 — 2026-09-19

Core file operations and bidirectional transfer implementation, conflict handling and fault regression tests.

## 0.1.0 — 2026-09-19

Native macOS foundation, system OpenSSH authentication, site storage, private-key path discovery and read-only SFTP browsing.
