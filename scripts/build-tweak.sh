#!/bin/sh
# Build the NoCloudKit compatibility dylib (arm64 iOS) into the app's resources,
# so SnoopPeel can attach it to decrypted apps. Requires clang + an iPhoneOS SDK
# and ld64.lld (from xtool's Darwin Swift SDK on Linux, or Xcode on macOS).
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
SRC="$ROOT/Tweaks/NoCloudKit/NoCloudKit.m"
OUT="$ROOT/Sources/SnoopPeel/Resources/NoCloudKit.dylib"
DEPLOYMENT_TARGET="16.0"

if command -v xcrun >/dev/null 2>&1; then
  SDKROOT=$(xcrun --sdk iphoneos --show-sdk-path)
else
  SDKROOT=${IPHONEOS_SDK:-}
  [ -n "$SDKROOT" ] || SDKROOT=$(find "$HOME/.swiftpm/swift-sdks" -path '*/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk' -type d 2>/dev/null | head -1)
fi
[ -n "$SDKROOT" ] && [ -d "$SDKROOT" ] || { echo "iPhoneOS SDK not found; set IPHONEOS_SDK." >&2; exit 1; }

if [ "$(uname -s)" = "Linux" ]; then
  LLD=$(find "$HOME/.swiftpm/swift-sdks" -path '*/toolset/bin/ld64.lld' 2>/dev/null | head -1)
  [ -n "$LLD" ] || { echo "ld64.lld not found; run 'xtool sdk install' first." >&2; exit 1; }
  export PATH="$(dirname "$LLD"):$PATH"
fi

mkdir -p "$(dirname "$OUT")"
clang \
  -target "arm64-apple-ios$DEPLOYMENT_TARGET" \
  -isysroot "$SDKROOT" \
  -fobjc-arc -dynamiclib -fuse-ld=lld \
  -install_name @executable_path/Frameworks/NoCloudKit.dylib \
  -framework Foundation \
  -o "$OUT" \
  "$SRC"
echo "Wrote $OUT"
