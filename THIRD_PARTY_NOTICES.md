# Third-Party Notices

Moorpath uses Apple's native macOS frameworks and invokes the system `/usr/bin/ssh` binary (OpenSSH is not redistributed inside the app bundle).

The bundled SFTP helper (`filemanager-helper`) uses [`github.com/pkg/sftp`](https://github.com/pkg/sftp) (`v1.13.11`, BSD-2-Clause) along with its Go dependencies pinned in `helper/go.sum`. The Go runtime and dependency licenses are included under `Resources/Licenses` in packaged builds.

See the individual files in `Resources/Licenses` for full copyright and license texts.
