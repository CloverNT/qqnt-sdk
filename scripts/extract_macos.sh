#!/usr/bin/env bash
set -euo pipefail

PKG="${1:?package path required: a QQ .dmg or a QQ.app bundle}"
OUTROOT="${2:?output root required}"
ARCH="${3:-universal}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/common.sh"

case "$ARCH" in
  x64)       LIPOARCH=x86_64 ;;
  arm64)     LIPOARCH=arm64 ;;
  universal) LIPOARCH="" ;;
  *) echo "::error::unsupported arch: $ARCH (expected x64|arm64|universal)" >&2; exit 1 ;;
esac

WORK="${QQ_WORK:-./.qqwork}"
MOUNT=""
cleanup() {
  [ -n "$MOUNT" ] && hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [ -d "$WORK/mnt" ] && command -v hdiutil >/dev/null 2>&1; then
  hdiutil detach "$WORK/mnt" -force >/dev/null 2>&1 || true
fi
rm -rf "$WORK"
mkdir -p "$WORK" "$OUTROOT"

APP=""
case "$PKG" in
  *.dmg|*.DMG)
    MOUNT="$WORK/mnt"
    mkdir -p "$MOUNT"
    echo "==> attaching $PKG"
    hdiutil attach "$PKG" -nobrowse -readonly -mountpoint "$MOUNT" >/dev/null
    APP="$(find "$MOUNT" -maxdepth 2 -type d -name '*.app' | head -n1 || true)"
    [ -n "$APP" ] || { echo "::error::no .app inside $PKG" >&2; exit 1; }
    ;;
  *.app|*.app/)
    APP="${PKG%/}"
    ;;
  *)
    echo "::error::unsupported package type: $PKG (expected .dmg or .app)" >&2
    exit 1
    ;;
esac
[ -d "$APP" ] || { echo "::error::QQ.app not found at $APP" >&2; exit 1; }

VER="$(detect_pkg_version "$APP")"
[ -n "$VER" ] || { echo "::error::could not detect QQ version from $APP" >&2; exit 1; }

FOLDER="qqnt-sdk-${VER}-macos-${ARCH}"
OUTDIR="$OUTROOT/$FOLDER"
LIBDIR="$OUTDIR/lib"
rm -rf "$OUTDIR"
mkdir -p "$LIBDIR"
echo "==> Detected version $VER -> $FOLDER"

QQNT_BIN="$(find "$APP/Contents/Frameworks" -type f -name QQNT -path '*QQNT.framework*' 2>/dev/null | head -n1 || true)"
WRAPPER="$APP/Contents/Resources/app/wrapper.node"

thin() {
  local src="$1" dst="$2"
  if [ -z "$LIPOARCH" ]; then
    cp -L "$src" "$dst"
  elif lipo "$src" -verify_arch "$LIPOARCH" >/dev/null 2>&1; then
    lipo "$src" -thin "$LIPOARCH" -output "$dst"
  else
    cp -L "$src" "$dst"
  fi
}

MANIFEST="$OUTDIR/manifest.txt"
{ echo "version=$VER"; echo "system=macos"; echo "arch=$ARCH"; } > "$MANIFEST"
copied=0
missing=()

copy_one() {
  local label="$1" src="$2" dst="$LIBDIR/$3"
  if [ -z "$src" ] || [ ! -f "$src" ]; then
    echo "::warning::not found: $label"
    missing+=("$3")
    return 0
  fi
  thin "$src" "$dst"
  local sz desc
  sz="$(file_size "$dst")"
  desc="$(file -b "$dst" 2>/dev/null || echo unknown)"
  echo "==> $label -> lib/$(basename "$dst") (${sz} bytes): $desc"
  echo "file=lib/$(basename "$dst") source=${src#"$APP"/} (${sz}B) type=$desc" >> "$MANIFEST"
  copied=$((copied + 1))
}

copy_one "QQNT framework" "$QQNT_BIN" qqnt
copy_one "wrapper.node"   "$WRAPPER"  wrapper.node

if [ -n "$MOUNT" ]; then
  hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true
  MOUNT=""
fi

if [ "$copied" -eq 0 ] || [ ! -f "$LIBDIR/qqnt" ]; then
  echo "::error::QQNT framework binary not found in $APP" >&2
  exit 1
fi
if [ "${#missing[@]}" -gt 0 ]; then
  echo "MISSING: ${missing[*]}" >> "$MANIFEST"
fi

bash "$SCRIPT_DIR/fetch_headers.sh" "$LIBDIR/qqnt" "$OUTDIR"

echo "==> SDK ready: $OUTDIR"
ls -lR "$OUTDIR" | head -n 40 || true
