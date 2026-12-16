#!/usr/bin/env bash

abs_path() {
  echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
}

file_size() {
  wc -c <"$1" | tr -d '[:space:]'
}

find_7z() {
  local c
  for c in "/c/Program Files/7-Zip/7z.exe" "/c/Program Files (x86)/7-Zip/7z.exe"; do
    [ -x "$c" ] && { echo "$c"; return 0; }
  done
  for c in 7zz 7z 7za; do
    command -v "$c" 2>/dev/null && return 0
  done
  return 0
}

find_largest() {
  local dir="$1" pattern="$2" best="" best_sz=-1 f sz
  while IFS= read -r -d '' f; do
    sz="$(file_size "$f")"
    if [ "${sz:-0}" -gt "$best_sz" ]; then
      best_sz="$sz"
      best="$f"
    fi
  done < <(find "$dir" -type f -iname "$pattern" -print0 2>/dev/null)
  [ -n "$best" ] && printf '%s\n' "$best" || true
}

pkg_version_from_json() {
  local dir="$1" pj="" cand
  [ -n "$dir" ] && [ -d "$dir" ] || return 0
  for cand in "$dir/Contents/Resources/app/package.json" "$dir/resources/app/package.json"; do
    if [ -f "$cand" ]; then pj="$cand"; break; fi
  done
  [ -z "$pj" ] && pj="$(find "$dir" -type f -ipath '*/resources/app/package.json' 2>/dev/null | head -n1 || true)"
  [ -z "$pj" ] && return 0
  grep -oE '"version"[[:space:]]*:[[:space:]]*"[^"]+"' "$pj" \
    | head -n1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+-[0-9]+' | head -n1 || true
}

detect_pkg_version() {
  local dir="$1" v=""
  [ -n "$dir" ] && [ -d "$dir" ] || return 0
  v="$(find "$dir" -type d -path '*/versions/*' 2>/dev/null \
    | sed -nE 's#.*/versions/([0-9]+\.[0-9]+\.[0-9]+-[0-9]+)$#\1#p' \
    | sort -V | tail -n1 || true)"
  [ -z "$v" ] && v="$(pkg_version_from_json "$dir")"
  [ -n "$v" ] && printf '%s\n' "$v" || true
}

extract_win_installer() {
  local installer="$1" dest="$2" sz inner
  sz="$(find_7z)"
  [ -n "$sz" ] || { echo "::error::7-Zip (7zz/7z/7za) not found" >&2; exit 1; }
  echo "==> Extracting $installer (7z: $sz)"
  "$sz" x -y -bd "-o${dest}" "$installer" >/dev/null 2>&1 || \
    "$sz" x -y -bd "-o${dest}" "$installer" || true
  while IFS= read -r -d '' inner; do
    "$sz" x -y -bd "-o${inner}.d" "$inner" >/dev/null 2>&1 || true
  done < <(find "$dest" -type f \( -iname '*.7z' -o -iname '*.zip' \) -print0 2>/dev/null)
}

extract_deb() {
  local pkg_abs="$1" work="$2" root="$3" data sz
  if command -v dpkg-deb >/dev/null 2>&1; then
    dpkg-deb -x "$pkg_abs" "$root"
  elif command -v ar >/dev/null 2>&1; then
    ( cd "$work" && ar x "$pkg_abs" )
    data="$(find "$work" -maxdepth 1 -name 'data.tar.*' | head -n1 || true)"
    [ -n "$data" ] || { echo "::error::no data.tar in deb" >&2; exit 1; }
    tar -xf "$data" -C "$root"
  else
    sz="$(find_7z)"
    [ -n "$sz" ] || { echo "::error::need dpkg-deb, ar, or 7-Zip to unpack .deb" >&2; exit 1; }
    "$sz" x -y "-o${work}/ar" "$pkg_abs" >/dev/null
    data="$(find "$work/ar" -maxdepth 1 -name 'data.tar.*' | head -n1 || true)"
    [ -n "$data" ] || { echo "::error::no data.tar in deb" >&2; exit 1; }
    tar -xf "$data" -C "$root"
  fi
}
