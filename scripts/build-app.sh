#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="ResolveTrackpad"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
BUNDLE_ID="com.resolvetrackpad.app"
source "$ROOT_DIR/scripts/signing.sh"

INSTALL=false
OPEN_APP=false

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=true ;;
    --open) OPEN_APP=true ;;
    *)
      echo "Unknown argument: $arg" >&2
      echo "Usage: $0 [--install] [--open]" >&2
      exit 1
      ;;
  esac
done

if [[ -n "${VERSION:-}${BUILD_NUMBER:-}" ]]; then
  VERSION="${VERSION:-}"
  BUILD_NUMBER="${BUILD_NUMBER:-}"
  if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]]; then
    echo "Expected VERSION=x.y.z and a positive integer BUILD_NUMBER" >&2
    exit 1
  fi
else
  # Local builds sort after the release they contain and before the next one.
  # Release 1.0.0 is build 1 and each later release adds one.
  VERSION=1.0.0
  BUILD_NUMBER=1
  TAGS="$(git -C "$ROOT_DIR" tag --merged HEAD --sort=-v:refname 'v[0-9]*' 2>/dev/null || true)"
  if [[ -n "$TAGS" ]]; then
    LATEST="${TAGS%%$'\n'*}"
    VERSION="${LATEST#v}"
    BUILD_NUMBER="$(($(wc -l <<<"$TAGS")))"
    AHEAD="$(git -C "$ROOT_DIR" rev-list --count "$LATEST..HEAD")"
    if [[ "$AHEAD" -gt 0 ]]; then BUILD_NUMBER="$BUILD_NUMBER.$AHEAD"; fi
  fi
fi

CACHE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/resolvetrackpad-build.XXXXXX")"
STAGING=""
cleanup() {
  rm -rf "$CACHE_ROOT"
  if [[ -n "$STAGING" && -d "$STAGING" ]]; then
    rm -rf "$STAGING"
  fi
}
trap cleanup EXIT
export CLANG_MODULE_CACHE_PATH="$CACHE_ROOT/clang-cache"

echo "==> Building $APP_NAME $VERSION ($BUILD_NUMBER) for Apple silicon and Intel..."
cd "$ROOT_DIR"
BINARIES=()
for arch in arm64 x86_64; do
  build=(swift build -c release --disable-sandbox --triple "$arch-apple-macosx14.0")
  "${build[@]}"
  BINARIES+=("$("${build[@]}" --show-bin-path)/$APP_NAME")
done

echo "==> Generating AppIcon.icns..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/Frameworks"
swift -module-cache-path "$CACHE_ROOT/swift-cache" "$ROOT_DIR/scripts/generate-icon.swift" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

echo "==> Assembling $APP_BUNDLE..."
lipo -create "${BINARIES[@]}" -output "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP_BUNDLE/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP_BUNDLE/Contents/Info.plist"
ditto "$SPARKLE_DIR/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
cp "$SPARKLE_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/Sparkle-LICENSE.txt"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Code signing $APP_BUNDLE (identity: $SIGN_IDENTITY)..."
# No --deep: it would strip the entitlements from Sparkle's own signed helpers.
codesign --force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Built: $APP_BUNDLE"

if [[ "$INSTALL" == true ]]; then
  TARGET="/Applications/$APP_NAME.app"
  STAGING="/Applications/.$APP_NAME.staging.$$.app"
  BACKUP="/Applications/.$APP_NAME.backup.$$.app"
  echo "==> Installing to $TARGET..."
  if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    echo "==> Stopping running $APP_NAME..."
    pkill -x "$APP_NAME" || true
    sleep 0.4
  fi
  rm -rf "$STAGING" "$BACKUP"
  cp -R "$APP_BUNDLE" "$STAGING"
  codesign --verify --deep --strict "$STAGING"
  if [[ -d "$TARGET" ]]; then
    mv "$TARGET" "$BACKUP"
  fi
  if mv "$STAGING" "$TARGET"; then
    STAGING=""
    rm -rf "$BACKUP"
  else
    if [[ -d "$BACKUP" ]]; then
      mv "$BACKUP" "$TARGET"
    fi
    exit 1
  fi
  echo "==> Installed: $TARGET"
  if [[ "$OPEN_APP" == true ]]; then
    open "$TARGET"
  fi
elif [[ "$OPEN_APP" == true ]]; then
  open "$APP_BUNDLE"
fi
