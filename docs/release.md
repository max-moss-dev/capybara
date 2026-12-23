# Releasing Capybara

Capybara is ad-hoc signed (no Apple Developer ID) and updates itself through Sparkle 2 with EdDSA-signed
updates hosted on GitHub Releases of a public repo (default `max-moss-dev/capybara-releases`, override with
`CAPYBARA_RELEASES_REPO`). Feed: `https://github.com/<repo>/releases/latest/download/appcast.xml`.
The appcast holds the latest release only.

## One-time setup

1. `script/release.sh --init-keys` (run on the Mac that cuts releases) creates an Ed25519 key as a plain
   file, `~/.config/capybara-release/sparkle_ed25519.key` (mode 600, override with `CAPYBARA_SPARKLE_KEY_FILE`); no
   Keychain is used. Only the public key is written to `script/sparkle_public_key.txt`. Commit that file.
2. Back up the key file into a password manager. Never commit it. If it is lost, installed copies can no longer be updated
   and must be reinstalled by hand.
3. Create the public releases repo (`gh repo create max-moss-dev/capybara-releases --public --add-readme`; a release needs a commit to tag).

Until the key exists, Sparkle is inactive: Info.plist has no `SUFeedURL`/`SUPublicEDKey`, and Settings says
"Updates are not configured in this build".

## Toolchain

The Mac that cuts releases builds with the Swift 6.0.3 toolchain (see `docs/claude-artifacts.md`). Export it first:

```bash
export TOOLCHAINS=org.swift.603202412101a PATH="$HOME/Library/Developer/Toolchains/swift-6.0.3-RELEASE.xctoolchain/usr/bin:$PATH" ORC_SWIFT_SDK=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX14.2.sdk
```

`release.sh` builds each architecture by itself and joins them with `lipo`. Only release builds carry the update feed.

## Cutting a release

1. Bump `VERSION` (for example `0.1.1`) and commit. The build number is the git commit count.
2. `script/release.sh` is a dry run: universal build (arm64 + x86_64, minimum macOS 13.0), ad-hoc signed
   bundle in `dist/release/Capybara.app`, `dist/release/Capybara-<VERSION>.dmg`, and, with the key present,
   `dist/release/appcast.xml`. Nothing is uploaded.
3. `script/release.sh --publish` additionally runs `gh release create v<VERSION>` in the releases repo
   with the DMG and `appcast.xml`.

## First install on a Mac without Developer ID

1. Download the DMG from the releases page, open it, drag Capybara to Applications.
2. Clear the quarantine flag: `xattr -dr com.apple.quarantine /Applications/Capybara.app`, or open Capybara once and
   use System Settings > Privacy & Security > Open Anyway.

## Updates afterwards

Capybara checks once a day (Settings > Updates has a toggle and a "Check for Updates…" button; the app menu
has the same item). Sparkle downloads the DMG, verifies the EdDSA signature against the key in the app,
replaces the app and relaunches. Updates downloaded by Sparkle are not quarantined, so no further
Gatekeeper steps are needed.

## Requirements

- macOS 13 (Ventura) or newer, Intel or Apple Silicon.

## On the other Mac

- Install `Capybara.mcpb` in Claude Desktop from Capybara → Settings → Integrations.
- Press Connect on the Claude page for Claude Code sessions in the notch.
- `python3` is needed only by the Claude Code plugin; permissions are asked as features are used.
