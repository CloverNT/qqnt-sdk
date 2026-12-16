#!/usr/bin/env bash
set -euo pipefail

PKG="${1:?package path required}"
PLATFORM="${2:?platform required: windows|linux|macos}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/common.sh"

WORK="${QQ_WORK:-./.qqwork}/detect"
MOUNT=""
cleanup() {
  [ -n "$MOUNT" ] && hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [ -d "$WORK/mnt" ] && command -v hdiutil >/dev/null 2>&1; then
  hdiutil detach "$WORK/mnt" -force >/dev/null 2>&1 || true
fi
rm -rf "$WORK"
mkdir -p "$WORK"

VER=""
case "$PLATFORM" in
  windows)
    extract_win_installer "$PKG" "$WORK"
    VER="$(detect_pkg_version "$WORK")"
    ;;
  macos)
    case "$PKG" in
      *.dmg|*.DMG)
        MOUNT="$WORK/mnt"
        mkdir -p "$MOUNT"
        echo "==> attaching $PKG"
        hdiutil attach "$PKG" -nobrowse -readonly -mountpoint "$MOUNT" >/dev/null
        app="$(find "$MOUNT" -maxdepth 2 -type d -name '*.app' | head -n1 || true)"
        [ -n "$app" ] && VER="$(detect_pkg_version "$app")"
        hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true
        MOUNT=""
        ;;
      *.app|*.app/)
        VER="$(detect_pkg_version "${PKG%/}")"
        ;;
      *)
        echo "::error::macos expects a .dmg or .app ($PKG)" >&2
        exit 1
        ;;
    esac
    ;;
  linux)
    ROOT="$WORK/root"
    mkdir -p "$ROOT"
    PKG_ABS="$(abs_path "$PKG")"
    echo "==> Extracting $PKG"
    case "$PKG" in
      *.deb)
        extract_deb "$PKG_ABS" "$WORK" "$ROOT"
        VER="$(detect_pkg_version "$ROOT")"
        ;;
      *.AppImage|*.appimage)
        chmod +x "$PKG_ABS"
        ( cd "$WORK" && "$PKG_ABS" --appimage-extract >/dev/null )
        VER="$(detect_pkg_version "$WORK")"
        ;;
      *)
        echo "::error::linux expects a .deb or .AppImage ($PKG)" >&2
        exit 1
        ;;
    esac
    ;;
  *)
    echo "::error::unknown platform: $PLATFORM (expected windows|linux|macos)" >&2
    exit 1
    ;;
esac

if [ -z "$VER" ]; then
  echo "::error::could not detect QQ version from $PKG ($PLATFORM)." >&2
  find "$WORK" -maxdepth 5 -type d 2>/dev/null | head -n 60 >&2 || true
  exit 1
fi

echo "==> detected version: $VER"
[ -n "${GITHUB_OUTPUT:-}" ] && echo "version=$VER" >> "$GITHUB_OUTPUT"
echo "$VER"
