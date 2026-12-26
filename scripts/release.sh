#!/usr/bin/env bash
# Package a signed DMG and update feed locally. This never publishes, pushes or installs.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
source scripts/signing.sh
if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "Usage: $0 VERSION BUILD_NUMBER [notes.txt]" >&2
  exit 2
fi
version=$1
number=$2
root="${RELEASE_DIR:-$ROOT_DIR/dist/releases}"
dest="$root/$version"
if [[ -e "$dest" ]]; then echo "Release already exists: $dest" >&2; exit 1; fi

swift package resolve
bin="$SPARKLE_DIR/bin"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" Resources/Info.plist; }
if [[ "$("$bin/generate_keys" --account "$SPARKLE_ACCOUNT" -p)" != "$(plist SUPublicEDKey)" ]]; then
  echo "Missing or mismatched ResolveTrackpad update key in Keychain" >&2
  exit 1
fi

mkdir -p "$root"
work="$(mktemp -d "$root/.package.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/assets" "$work/disk"
VERSION="$version" BUILD_NUMBER="$number" DIST_DIR="$work/disk" bash scripts/build-app.sh
app="$work/disk/ResolveTrackpad.app"
if ! codesign --verify --strict \
  -R="identifier \"com.resolvetrackpad.app\" and certificate leaf = H\"$RELEASE_CERT_SHA1\"" "$app"; then
  echo "Not signed with the release certificate; updating would lose Accessibility access" >&2
  exit 1
fi

ln -s /Applications "$work/disk/Applications"
name="ResolveTrackpad-$version"
dmg="$work/assets/$name.dmg"
xml="$work/assets/appcast.xml"
hdiutil create -quiet -volname ResolveTrackpad -fs HFS+ -format UDZO -srcfolder "$work/disk" "$dmg"
hdiutil verify -quiet "$dmg"
feed="$(plist SUFeedURL)"
prefix="${feed%/latest/download/appcast.xml}/download/v$version/"
if [[ $# -eq 3 ]]; then cp "$3" "$work/assets/$name.txt"; fi
"$bin/generate_appcast" --account "$SPARKLE_ACCOUNT" --maximum-deltas 0 \
  --download-url-prefix "$prefix" --embed-release-notes "$work/assets"
"$bin/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$xml"
signature="$(python3 scripts/check_appcast.py "$xml" "$dmg" "$prefix" "$version" "$number")"
"$bin/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$dmg" "$signature"
mkdir "$work/verified"
mv "$dmg" "$xml" "$work/verified/"
mv "$work/verified" "$dest"
echo "Verified local release for tag v$version in $dest"
