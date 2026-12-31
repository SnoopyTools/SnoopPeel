# Third-party notices

SnoopPeel is GPL-3.0-or-later. It reuses the userland decrypt engine and
security-sensitive pipeline from HeyDecrypt and its upstreams. Full licence
texts are in `ThirdParty/`.

- **FairPlayCore / iPadn** — on-device FairPlay decryption primitives (GPL-2.0-or-later).
  `Sources/CFairPlay`, and the unpack/SINF/pack pipeline in `Sources/SnoopPeel/Engine/Decryptor.swift`
  and `MachOScanner.swift` are adapted from it.
- **hotd0g** (Simon Münch / lostfnm) — App Group sandbox staging without entitlements (GPL-3.0-or-later). `Sources/CHotd0g`.
- **ipatool** (majd) — App Store login, search, licence and download. Compiled as a Go c-archive in `Vendor/libheydecrypt_engine.a`; patch in `ThirdParty/ipatool/`.
- **Unicorn TCI** — no-JIT CPU interpreter. `Vendor/libunicorn.a`.
- **ZIPFoundation** (weichsel) — IPA unpack/repack (MIT).
- **HeyDecrypt** (dan1165) — the project this is rebuilt from; engine binaries and C/Swift pipeline originate there.

The `Vendor/*.a` static libraries are prebuilt; regenerate them with
`scripts/build-ios-engine.sh`.

- **NoCloudKit** — Core Data/CloudKit neutralisation dylib (from HeyDecrypt, GPL-3.0-or-later). `Tweaks/NoCloudKit/NoCloudKit.m`, attached to decrypted apps via `Sources/SnoopPeel/Engine/NoCloudKit.swift` + `DylibInjector.swift`.
