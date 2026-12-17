# Release Procedure

Building a distributable Universal DMG requires macOS, Xcode Command Line Tools (Swift 5.9+), Go 1.25+, and a clean Git working tree.

## Local Build & Verification

```sh
scripts/test.sh
scripts/test-integration.sh
scripts/test-performance.sh
scripts/release.sh
scripts/verify-dmg.sh dist/Moorpath-1.2.0-universal-local-unnotarized.dmg
```

`scripts/release.sh` builds `arm64` and `x86_64` binaries targeting macOS 14.0, merges them with `lipo`, signs nested helpers before the `.app` bundle, packages a compressed UDZO DMG (`Moorpath.app`, `/Applications` symlink, `安装说明.md`, `BUILD-INFO.txt`), and writes a `.sha256` checksum.

To run packaging checks on an uncommitted tree during development, pass `ALLOW_DIRTY=1`.

## Developer ID Signing & Notarization

By default `scripts/release.sh` produces an ad-hoc signed image (`local-unnotarized`). To produce a Developer ID signed and notarized distribution DMG, provide your signing identity and an existing `notarytool` keychain profile:

```sh
SIGNING_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
NOTARY_PROFILE='your-notary-keychain-profile' \
scripts/release.sh
```

Never commit certificates, private keys, or Apple credentials to the repository.

## GitHub Actions

`.github/workflows/ci.yml` runs `scripts/test.sh`, `scripts/test-integration.sh`, and `scripts/release.sh` on `macos-15` for pushes to `main`, `v*` tags, and pull requests, uploading the resulting unnotarized DMG as a workflow artifact.
