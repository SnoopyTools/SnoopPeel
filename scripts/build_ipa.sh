#!/usr/bin/env bash
# Build an unsigned SnoopPeel IPA for arm64 iOS devices.
#
# Outputs:
#   dist/SnoopPeel-<version>-unsigned.ipa
#   dist/SnoopPeel-<version>-unsigned.ipa.sha256
#   dist/SnoopPeel-unsigned.ipa
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
APP="SnoopPeel"

if ! command -v xtool >/dev/null 2>&1; then
  echo "xtool is required (https://github.com/xtool-org/xtool)." >&2
  exit 1
fi

echo "==> Building $APP with xtool (release, arm64-apple-ios)"
xtool dev build -c release --ipa

RAW_IPA="$ROOT/xtool/$APP.ipa"
[[ -f "$RAW_IPA" ]] || { echo "xtool did not produce $RAW_IPA" >&2; exit 1; }

VERSION="$(python3 - <<'PY'
import plistlib
with open('Info.plist', 'rb') as f:
    print(plistlib.load(f).get('CFBundleShortVersionString', '1.0.0'))
PY
)"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/snooppeel-ipa.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

echo "==> Assembling unsigned IPA $VERSION"
unzip -q "$RAW_IPA" -d "$WORK"
BUNDLE="$WORK/Payload/$APP.app"
[[ -d "$BUNDLE" ]] || { echo "Unexpected IPA layout: missing Payload/$APP.app" >&2; exit 1; }

fail() { echo "IPA verification failed: $1" >&2; exit 1; }
[[ -f "$BUNDLE/$APP" ]]        || fail "missing main executable"
[[ -f "$BUNDLE/Info.plist" ]]  || fail "missing Info.plist"
[[ -f "$BUNDLE/AppIcon.png" ]] || fail "missing AppIcon.png"
[[ ! -e "$BUNDLE/SC_Info" ]]   || fail "SC_Info must not be shipped"
[[ ! -e "$BUNDLE/iTunesMetadata.plist" ]] || fail "iTunesMetadata.plist must not be shipped"

find "$BUNDLE" -name '.DS_Store' -delete 2>/dev/null || true

mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/$APP-${VERSION}-unsigned.ipa"
rm -f "$OUT"
( cd "$WORK" && zip -qry "$OUT" Payload )
cp "$OUT" "$ROOT/dist/$APP-unsigned.ipa"

if command -v sha256sum >/dev/null 2>&1; then
  ( cd "$ROOT/dist" && sha256sum "$APP-${VERSION}-unsigned.ipa" > "$APP-${VERSION}-unsigned.ipa.sha256" )
else
  ( cd "$ROOT/dist" && shasum -a 256 "$APP-${VERSION}-unsigned.ipa" > "$APP-${VERSION}-unsigned.ipa.sha256" )
fi

SIZE="$(du -h "$OUT" | awk '{print $1}')"
echo "==> Wrote $OUT ($SIZE)"
echo "    Unsigned: sign it with Feather / AltStore / SideStore / xtool before installing."
