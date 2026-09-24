# Release procedure

Requires Xcode command-line tools, Go 1.25+, a clean checkout, and macOS. Source artifacts include a deterministic vector icon generator; rebuilding that asset uses `swift scripts/make-icon.swift build/AppIcon.iconset` and `iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns`.

```sh
scripts/test.sh
scripts/test-integration.sh
scripts/test-performance.sh
scripts/release.sh
scripts/verify-dmg.sh dist/Moorpath-1.1.0-universal-local-unnotarized.dmg
```

`release.sh` compiles both architectures for macOS 14, combines the app and both helpers with lipo, signs inner binaries before the bundle, creates a compressed DMG with an Applications link and installation guide, verifies the image, and writes SHA-256. The image records the source commit. Dirty trees are refused; `ALLOW_DIRTY=1` is only for development packaging checks. Generated packages, caches and local tools are ignored by Git.

The install verification mounts read-only, copies the app into a temporary project directory, verifies signatures and architectures, runs the copied app's own demo renderer, then unmounts. It never overwrites the user's installed app or modifies their SSH/profile files.

## Developer ID and notarization

The local 1.1 build is **ad-hoc signed and unnotarized**. No valid signing identity was available on this machine. The following path is implemented but has not been executed without credentials:

```sh
SIGNING_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
NOTARY_PROFILE='your-existing-keychain-profile' scripts/release.sh
```

Use an existing Keychain profile for `notarytool`; do not put Apple account passwords, private keys, or tokens in scripts, repository files or release notes. With an identity, signing enables hardened runtime and timestamping. With a notary profile, the script submits a ZIP, staples and validates the app, packages the DMG, then submits/staples/validates the DMG. Submission failure stops the pipeline; file naming distinguishes `local-unnotarized`, `signed-unnotarized`, and `notarized` outputs.

This follows Apple's [notarization requirements](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) and [custom workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow). An ad-hoc signature is not an Apple distribution certificate or proof of Gatekeeper acceptance.

## Git and CI

Commit verified changes in stages. Before tagging, check `git diff --check`, a clean worktree, tests and install verification. Create an annotated `v1.1.0` tag; push `main` and that tag only to the user-authorized destination, without force. GitHub Actions runs read-only tests and Universal packaging; artifacts are explicitly unnotarized. The workflow does not publish a GitHub Release, use signing secrets, or claim CI passed before a run actually completes.

Intel/minimum-OS physical tests, real network/environment compatibility and human-assisted authentication remain separate from cross-compilation and automated local fixtures. Record unsupported checks rather than silently treating them as passed.

The visible brand is Moorpath · 泊径. Internal executable/helper/module names and `local.filemanager.desktop` remain stable for upgrade compatibility. Publish the verified DMG and SHA-256 as release assets, never commit generated binaries or personal configuration.
