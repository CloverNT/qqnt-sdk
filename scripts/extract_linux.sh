#!/usr/bin/env bash
set -euo pipefail

PKG="${1:?package path required}"
OUTROOT="${2:?output root required}"
ARCH="${3:-x64}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/common.sh"

WORK="${QQ_WORK:-./.qqwork}"
ROOT="$WORK/root"
rm -rf "$WORK"
mkdir -p "$ROOT" "$OUTROOT"
PKG_ABS="$(abs_path "$PKG")"

echo "==> Unpacking $PKG"
case "$PKG" in
  *.deb)
    extract_deb "$PKG_ABS" "$WORK" "$ROOT"
    ;;
  *.AppImage|*.appimage)
    chmod +x "$PKG_ABS"
    ( cd "$WORK" && "$PKG_ABS" --appimage-extract >/dev/null )
    ;;
  *)
    echo "::error::unsupported package type: $PKG" >&2
    exit 1
    ;;
esac

VER="$(detect_pkg_version "$WORK")"
if [ -z "$VER" ]; then
  echo "::error::could not detect QQ version (no resources/app/package.json). Tree:" >&2
  find "$WORK" -maxdepth 7 -type f -name package.json 2>/dev/null | head -n 40 >&2 || true
  exit 1
fi

FOLDER="qqnt-sdk-${VER}-linux-${ARCH}"
OUTDIR="$OUTROOT/$FOLDER"
LIBDIR="$OUTDIR/lib"
rm -rf "$OUTDIR"
mkdir -p "$LIBDIR"
echo "==> Detected version $VER -> $FOLDER"

MANIFEST="$OUTDIR/manifest.txt"
{ echo "version=$VER"; echo "system=linux"; echo "arch=$ARCH"; } > "$MANIFEST"
copied=0
missing=()
QQBIN=""

for name in qq wrapper.node; do
  src="$(find_largest "$WORK" "$name")"
  if [ -z "$src" ]; then
    echo "::warning::not found: $name"
    missing+=("$name")
    continue
  fi
  [ "$name" = "qq" ] && QQBIN="$src"
  dst="$LIBDIR/$name"
  cp -L "$src" "$dst"
  desc="$(file -b "$dst" 2>/dev/null || echo unknown)"
  sz="$(file_size "$dst")"
  echo "==> $name -> lib/$name (${sz} bytes): $desc"
  echo "file=lib/$name source=$src (${sz}B) type=$desc" >> "$MANIFEST"
  copied=$((copied + 1))
done

if [ "$copied" -eq 0 ]; then
  echo "::error::No expected files found. Tree:" >&2
  find "$WORK" -maxdepth 7 -type f 2>/dev/null | head -n 80 >&2 || true
  exit 1
fi
if [ "${#missing[@]}" -gt 0 ]; then
  echo "MISSING: ${missing[*]}" >> "$MANIFEST"
  echo "::warning::missing: ${missing[*]}"
fi

[ -n "$QQBIN" ] || { echo "::error::could not find the qq binary to detect Electron version" >&2; exit 1; }
bash "$SCRIPT_DIR/fetch_headers.sh" "$QQBIN" "$OUTDIR"

echo "==> SDK ready: $OUTDIR"
ls -lR "$OUTDIR" | head -n 40 || true
