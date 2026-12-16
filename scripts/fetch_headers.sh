#!/usr/bin/env bash
set -euo pipefail

BIN="${1:?binary to scan required}"
OUT="${2:?sdk out dir required}"
WORK="${QQ_WORK:-./.qqwork}/hdr"

EV="$(grep -aoE 'Electron/[0-9]+\.[0-9]+\.[0-9]+' "$BIN" 2>/dev/null | head -n1 | cut -d/ -f2 || true)"
if [ -z "$EV" ] && command -v node >/dev/null 2>&1; then
  EV="$(node -e 'const b=require("fs").readFileSync(process.argv[1]);for(const e of ["latin1","utf16le"]){const m=b.toString(e).match(/Electron\/([0-9]+\.[0-9]+\.[0-9]+)/);if(m){process.stdout.write(m[1]);break}}' "$BIN" 2>/dev/null || true)"
fi
[ -n "$EV" ] || { echo "::error::could not detect Electron version from $BIN" >&2; exit 1; }
echo "==> QQNT embeds Electron $EV"

url="https://artifacts.electronjs.org/headers/dist/v${EV}/node-v${EV}-headers.tar.gz"
echo "==> $url"
rm -rf "$WORK"
mkdir -p "$WORK"
curl -fSL ${CURL_OPTS:-} --retry 5 --retry-all-errors --retry-delay 2 --connect-timeout 30 -o "$WORK/headers.tgz" "$url"
tar -xzf "$WORK/headers.tgz" -C "$WORK"

src="$(find "$WORK" -type d -path '*/include/node' | head -n1 || true)"
[ -n "$src" ] || { echo "::error::include/node not found in headers tarball" >&2; exit 1; }
mkdir -p "$OUT/include"
rm -rf "$OUT/include/QQNT"
cp -r "$src" "$OUT/include/QQNT"

hdr_macro() {
  [ -f "$1" ] || return 0
  sed -nE "s/^#define[[:space:]]+${2}[[:space:]]+([0-9]+).*/\1/p" "$1" | tr -d '\r' | head -n1
}

NODEV=""
nmaj="$(hdr_macro "$OUT/include/QQNT/node_version.h" NODE_MAJOR_VERSION)"
nmin="$(hdr_macro "$OUT/include/QQNT/node_version.h" NODE_MINOR_VERSION)"
npat="$(hdr_macro "$OUT/include/QQNT/node_version.h" NODE_PATCH_VERSION)"
[ -n "$nmaj" ] && [ -n "$nmin" ] && [ -n "$npat" ] && NODEV="${nmaj}.${nmin}.${npat}"

V8V=""
vmaj="$(hdr_macro "$OUT/include/QQNT/v8-version.h" V8_MAJOR_VERSION)"
vmin="$(hdr_macro "$OUT/include/QQNT/v8-version.h" V8_MINOR_VERSION)"
vbld="$(hdr_macro "$OUT/include/QQNT/v8-version.h" V8_BUILD_NUMBER)"
vpat="$(hdr_macro "$OUT/include/QQNT/v8-version.h" V8_PATCH_LEVEL)"
if [ -n "$vmaj" ] && [ -n "$vmin" ] && [ -n "$vbld" ]; then
  if [ "${vpat:-0}" -gt 0 ]; then
    V8V="${vmaj}.${vmin}.${vbld}.${vpat}"
  else
    V8V="${vmaj}.${vmin}.${vbld}"
  fi
fi

nhdr="$(find "$OUT/include/QQNT" -name '*.h' | wc -l | tr -d '[:space:]')"
echo "==> headers -> $OUT/include/QQNT ($nhdr .h files, node ${NODEV:-unknown}, v8 ${V8V:-unknown})"

{
  echo "electron=$EV"
  echo "node=${NODEV:-unknown}"
  echo "v8=${V8V:-unknown}"
  echo "headers=include/QQNT (use as <QQNT/node.h>, <QQNT/node_api.h>, <QQNT/v8.h>, ...)"
} >> "$OUT/manifest.txt"
