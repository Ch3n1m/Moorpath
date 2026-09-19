# Third-party components

The native UI and Askpass helper use Apple's system frameworks. The app invokes the system `/usr/bin/ssh`; OpenSSH is not redistributed in this bundle.

The bundled Go helper uses `github.com/pkg/sftp v1.13.11` (BSD-2-Clause), with its transitive Go module dependencies pinned in `helper/go.sum`. Go runtime and dependency licenses are included under `Resources/Licenses` in packaged builds. No Cyberduck, Nimble Commander, electerm, rclone or Citadel source has been incorporated.

See the individual license files for the governing copyright and license notices.
