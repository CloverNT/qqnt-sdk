#!/usr/bin/env bash
set -euo pipefail

INSTALLER="${1:?installer path required}"
OUTROOT="${2:?output root required}"
ARCH="${3:-x64}"
TARGETS="${4:-QQ.exe,QQNT.dll,wrapper.node}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/common.sh"

case "$ARCH" in
  x64)   MACHINE=X64 ;;
  arm64) MACHINE=ARM64 ;;
  *)     echo "::error::unsupported arch: $ARCH" >&2; exit 1 ;;
esac

find_lib_exe() {
  local l vsw vsroot
  l="$(command -v lib.exe 2>/dev/null || command -v lib 2>/dev/null || true)"
  [ -n "$l" ] && { echo "$l"; return 0; }
  for vsw in \
    "/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe" \
    "/c/Program Files/Microsoft Visual Studio/Installer/vswhere.exe"; do
    [ -x "$vsw" ] || continue
    vsroot="$("$vsw" -latest -products '*' -property installationPath 2>/dev/null | tr -d '\r' | head -n1 || true)"
    [ -n "$vsroot" ] || continue
    command -v cygpath >/dev/null 2>&1 && vsroot="$(cygpath -u "$vsroot")"
    l="$(find "$vsroot/VC/Tools/MSVC" -type f \( -ipath '*/bin/Hostx64/x64/lib.exe' -o -ipath '*/bin/Hostarm64/arm64/lib.exe' \) 2>/dev/null | sort -V | tail -n1 || true)"
    if [ -n "$l" ]; then
      echo "$l"
      return 0
    fi
  done
  return 0
}

LIB_EXE="$(find_lib_exe)"
[ -n "$LIB_EXE" ] || { echo "::error::MSVC lib.exe not found (install Visual Studio Build Tools or run under Developer Command Prompt)" >&2; exit 1; }
PATH="$(dirname "$LIB_EXE"):$PATH"
export PATH
command -v node >/dev/null 2>&1 || { echo "::error::node not on PATH (needed to read PE exports)" >&2; exit 1; }

EXTRACT="${QQ_WORK:-./.qqwork}/extract"
rm -rf "$EXTRACT"
mkdir -p "$EXTRACT" "$OUTROOT"

extract_win_installer "$INSTALLER" "$EXTRACT"

VER="$(detect_pkg_version "$EXTRACT")"
if [ -z "$VER" ]; then
  echo "::error::could not detect QQ version from the installer. Extracted dirs:" >&2
  find "$EXTRACT" -maxdepth 4 -type d 2>/dev/null | head -n 60 >&2 || true
  exit 1
fi

FOLDER="qqnt-sdk-${VER}-windows-${ARCH}"
OUTDIR="$OUTROOT/$FOLDER"
LIBDIR="$OUTDIR/lib"
rm -rf "$OUTDIR"
mkdir -p "$LIBDIR"
echo "==> Detected version $VER -> $FOLDER"

MANIFEST="$OUTDIR/manifest.txt"
{ echo "version=$VER"; echo "system=windows"; echo "arch=$ARCH"; echo "tool=msvc-lib"; } > "$MANIFEST"
made=0
missing=()

IFS=',' read -ra LIST <<< "$TARGETS"
for raw in "${LIST[@]}"; do
  target="$(printf '%s' "$raw" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  [ -n "$target" ] || continue
  file_path="$(find_largest "$EXTRACT" "$target")"
  if [ -z "$file_path" ]; then
    echo "::warning::target not found in installer: $target"
    missing+=("$target")
    continue
  fi
  base="${target%.*}"
  echo "==> $target -> $file_path"
  file "$file_path" 2>/dev/null || true
  def="$LIBDIR/${base}.def"
  lib="$LIBDIR/${base}.lib"
  node "$SCRIPT_DIR/pe_to_def.mjs" "$file_path" "$target" "$def"
  MSYS2_ARG_CONV_EXCL='*' "$LIB_EXE" /nologo "/def:$def" "/out:$lib" "/machine:$MACHINE"
  rm -f "$LIBDIR/${base}.exp"
  sz="$(file_size "$lib")"
  echo "    -> lib/$(basename "$lib") (${sz} bytes), lib/$(basename "$def")"
  echo "target=$target source=$file_path def=lib/$(basename "$def") importlib=lib/$(basename "$lib") (${sz}B)" >> "$MANIFEST"
  made=$((made + 1))
done

if [ "$made" -eq 0 ]; then
  echo "::error::No targets found in the installer. Tree:" >&2
  find "$EXTRACT" -maxdepth 4 -type f 2>/dev/null | head -n 100 >&2 || true
  exit 1
fi
if [ "${#missing[@]}" -gt 0 ]; then
  echo "MISSING (no PE found): ${missing[*]}" >> "$MANIFEST"
  echo "::warning::Requested targets not found: ${missing[*]}"
fi

hdrbin="$(find_largest "$EXTRACT" "QQNT.dll")"
[ -z "$hdrbin" ] && hdrbin="$(find_largest "$EXTRACT" "*.dll")"
[ -n "$hdrbin" ] || { echo "::error::no binary found to detect Electron version" >&2; exit 1; }
bash "$SCRIPT_DIR/fetch_headers.sh" "$hdrbin" "$OUTDIR"

echo "==> SDK ready: $OUTDIR"
ls -lR "$OUTDIR" | head -n 40 || true
