#!/usr/bin/env bash
set -euo pipefail

# Build a qqnt-sdk package from the macOS QQ client.
#   extract_macos.sh <QQ.dmg | QQ.app> <out-root> [x64|arm64|universal]
# The macOS client is a universal (x86_64 + arm64) app, so a single .dmg/.app
# yields either per-arch package. Headers are identical across OSes and come from
# the matching Electron release via fetch_headers.sh.

PKG="${1:?package path required: a QQ .dmg or a QQ.app bundle}"
OUTROOT="${2:?output root required}"
ARCH="${3:-universal}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WORK="${QQ_WORK:-./.qqwork}"
rm -rf "$WORK"; mkdir -p "$WORK" "$OUTROOT"

case "$ARCH" in
  x64)       LIPOARCH=x86_64 ;;
  arm64)     LIPOARCH=arm64 ;;
  universal) LIPOARCH="" ;;
  *) echo "::error::unsupported arch: $ARCH (expected x64|arm64|universal)" >&2; exit 1 ;;
esac

MOUNT=""
cleanup() { [ -n "$MOUNT" ] && hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true; }
trap cleanup EXIT

# --- Resolve to a QQ.app we can read ------------------------------------------------------
APP=""
case "$PKG" in
  *.dmg|*.DMG)
    MOUNT="$WORK/mnt"; mkdir -p "$MOUNT"
    echo "==> attaching $PKG"
    hdiutil attach "$PKG" -nobrowse -readonly -mountpoint "$MOUNT" >/dev/null
    src_app="$(find "$MOUNT" -maxdepth 2 -type d -name '*.app' | head -n1 || true)"
    [ -z "$src_app" ] && { echo "::error::no .app inside $PKG" >&2; exit 1; }
    echo "==> copying $(basename "$src_app") out of the image"
    cp -R "$src_app" "$WORK/"; APP="$WORK/$(basename "$src_app")"
    hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true; MOUNT=""
    ;;
  *.app)
    APP="$PKG" ;;
  *)
    echo "::error::unsupported package type: $PKG (expected .dmg or .app)" >&2; exit 1 ;;
esac
[ -d "$APP" ] || { echo "::error::QQ.app not found at $APP" >&2; exit 1; }

# --- Detect version (resources/app/package.json -> X.Y.Z-BUILD) ---------------------------
PJ="$APP/Contents/Resources/app/package.json"
[ -f "$PJ" ] || { echo "::error::no resources/app/package.json in $APP" >&2; exit 1; }
VER="$(grep -oE '"version"[[:space:]]*:[[:space:]]*"[^"]+"' "$PJ" \
      | head -n1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+-[0-9]+' | head -n1 || true)"
[ -z "$VER" ] && { echo "::error::could not detect QQ version from $PJ" >&2; exit 1; }

FOLDER="qqnt-sdk-${VER}-macos-${ARCH}"
OUTDIR="$OUTROOT/$FOLDER"; LIBDIR="$OUTDIR/lib"
rm -rf "$OUTDIR"; mkdir -p "$LIBDIR"
echo "==> Detected version $VER  ->  $FOLDER"

# --- Copy reference binaries (thinned to the target arch) ---------------------------------
# The code-bearing binary is the embedded Electron framework; the Node addon QQ loads is
# wrapper.node. On non-Windows these are reference-only (QQNT_SDK_LINK_LIBS=OFF).
QQNT_BIN="$(find "$APP/Contents/Frameworks" -type f -name QQNT -path '*QQNT.framework*' | head -n1 || true)"
WRAPPER="$APP/Contents/Resources/app/wrapper.node"

thin() { # <src> <dst>
  local src="$1" dst="$2"
  if [ -z "$LIPOARCH" ]; then cp -L "$src" "$dst"
  elif lipo "$src" -verify_arch "$LIPOARCH" >/dev/null 2>&1; then lipo "$src" -thin "$LIPOARCH" -output "$dst"
  else cp -L "$src" "$dst"; fi
}

MANIFEST="$OUTDIR/manifest.txt"
{ echo "version=$VER"; echo "system=macos"; echo "arch=$ARCH"; } > "$MANIFEST"

copy_one() { # <label> <src> <dstname>
  local label="$1" src="$2" dst="$LIBDIR/$3"
  if [ -z "$src" ] || [ ! -f "$src" ]; then echo "::warning::not found: $label"; return 1; fi
  thin "$src" "$dst"
  local sz; sz="$(wc -c <"$dst" | tr -d ' ')"
  echo "==> $label -> lib/$(basename "$dst") (${sz}B)"
  echo "file=lib/$(basename "$dst") source=${src#"$APP"/} (${sz}B) type=$(file -b "$dst" 2>/dev/null || echo unknown)" >> "$MANIFEST"
}
copy_one "QQNT (Electron) framework" "$QQNT_BIN" qqnt || true
copy_one "wrapper.node"              "$WRAPPER"  wrapper.node || true

# --- Headers (match the embedded Electron; config.gypi carries the V8 defines) ------------
[ -n "$QQNT_BIN" ] || { echo "::error::QQNT framework binary not found (needed to detect Electron version)" >&2; exit 1; }
bash "$SCRIPT_DIR/fetch_headers.sh" "$QQNT_BIN" "$OUTDIR"

echo "==> SDK ready: $OUTDIR"
ls -lR "$OUTDIR" | head -n 40 || true
