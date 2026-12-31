# SnoopPeel

**Decrypt iPhone apps you own, on the device — no Mac, no jailbreak, no helper.**

SnoopPeel signs in to the App Store with your Apple ID, downloads an app you
own (or opens an encrypted IPA you already have), strips FairPlay and account
data on-device, and saves a clean IPA for use with LiveContainer, Feather,
AltStore or SideStore.

It is a from-scratch rebuild in the spirit of [HeyDecrypt](https://github.com/dan1165/HeyDecrypt),
using the same userland decrypt engine but with a new SwiftUI app and two
things aimed at day-to-day use:

- **Saved Apple ID logins.** The engine's underlying ipatool keychain only
  holds a *session*, which Apple expires often, forcing a full re-login (and a
  fresh 2FA code) every time. SnoopPeel keeps your Apple ID in the device
  Keychain (opt-in, never leaves the device) and silently re-authenticates when
  the session lapses — so you're only ever asked for a new 2FA code, not the
  whole sign-in.
- **A cleaner interface** — a four-tab app (Decrypt · Store · Library ·
  Settings), a decrypt queue you can line up jobs in, inline progress with a log
  tail, and a tidy library with Share/Files export.

> Only decrypt apps your Apple ID is licensed for.

## Why userland (no jailbreak)

Decryption runs entirely in userland, so it can't panic the device:

- **hotd0g** stages the app in a shared App Group directory without needing an
  entitlement (iOS 15.0 – 27.3 RC).
- **FairPlayCore** asks the kernel to unwrap FairPlay via `mremap_encrypted`
  with `cryptid 2` on a `PROT_READ` mapping — no `PROT_EXEC`, no AMFI check.
- **ipatool** (embedded Go c-archive, run through the **Unicorn** TCI
  interpreter so no JIT is needed) handles App Store login, search, license and
  download.

The trade-off: supported iOS is bounded by the hotd0g range (16.0 – 27.3 RC).
If staging shows *Unavailable* in Settings, decryption can't run on that build.

## Build

Builds unsigned via GitHub Actions (xtool on a macOS Intel runner) — no Mac
needed. Push to `main` publishes a rolling `nightly` release; tagging `vX.Y.Z`
(matching `Info.plist`) publishes a versioned release. Locally on a Mac:

```sh
brew install xtool-org/tap/xtool
./scripts/build_ipa.sh        # -> dist/SnoopPeel-unsigned.ipa
python3 scripts/verify_ipa.py
```

Sign the IPA with Feather / AltStore / SideStore / xtool before installing.

## Rename

`SnoopPeel` is a placeholder name. To rename, change it in `Info.plist`
(`CFBundleDisplayName`), `xtool.yml` (`bundleID`), `Package.swift` (target
names), `scripts/*`, and `UpdateChecker.repo` / `CredentialStore.service` /
`Staging.fallbackGroupIDs`.

## Credits

Built on FairPlayCore (iPadn), hotd0g (lostfnm), ipatool (majd), Unicorn and
ZIPFoundation, and inspired by HeyDecrypt and TrollDecrypt. Licensed
**GPL-3.0-or-later** (inherited from the GPL engine components). See
`THIRD_PARTY_NOTICES.md`.
