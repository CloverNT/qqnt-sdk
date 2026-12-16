#!/usr/bin/env bash
set -euo pipefail

URL="${1:?download URL required}"
OUT="${2:?output path required}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/common.sh"

SIGN_RPC="https://im.qq.com/http2rpc/gotrpc/noauth/trpc.qqntv2.urlsign.UrlSign/GetSign"
X_OIDB='{"uint32_command":"0x9b8e","uint32_service_type":1}'

parse_signed_url() {
  if command -v jq >/dev/null 2>&1; then
    jq -er 'if .retcode==0 and (.data.url|type=="string") and (.data.url|length>0) then .data.url else error("GetSign retcode=\(.retcode)") end'
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import sys,json; d=json.load(sys.stdin); u=(d.get("data") or {}).get("url"); sys.exit("GetSign retcode="+str(d.get("retcode"))) if d.get("retcode")!=0 or not u else print(u)'
  elif command -v node >/dev/null 2>&1; then
    node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const d=JSON.parse(s);const u=d?.data?.url;if(d?.retcode!==0||!u)process.exit(1);console.log(u);})'
  else
    local raw url
    raw="$(cat)"
    printf '%s' "$raw" | grep -qE '"retcode"[[:space:]]*:[[:space:]]*0([^0-9]|$)' || return 1
    url="$(printf '%s' "$raw" | grep -oE '"url"[[:space:]]*:[[:space:]]*"[^"]+"' | head -n1 \
      | sed -E 's/.*"url"[[:space:]]*:[[:space:]]*"//; s/"$//; s#\\/#/#g')"
    [ -n "$url" ] || return 1
    printf '%s\n' "$url"
  fi
}

mkdir -p "$(dirname "$OUT")"
DOWNLOAD_URL="$URL"

if printf '%s' "$URL" | grep -qiE '^https://([a-z0-9.-]+\.)?(qq\.com|gtimg\.cn)/'; then
  echo "==> resolving signed URL for: $URL"
  escaped="${URL//\\/\\\\}"
  escaped="${escaped//\"/\\\"}"
  if resp="$(curl -fsS --max-time 30 --retry 3 --retry-all-errors --retry-delay 2 -X POST "$SIGN_RPC" \
    -H 'Content-Type: application/json' \
    -H "x-oidb: ${X_OIDB}" \
    --data "{\"url\":\"${escaped}\"}")" && \
    SIGNED="$(printf '%s' "$resp" | parse_signed_url)" && [ -n "$SIGNED" ]; then
    DOWNLOAD_URL="$SIGNED"
    if [[ "$DOWNLOAD_URL" == *sign=* && "$DOWNLOAD_URL" == *t=* ]]; then
      echo "==> signed URL obtained (sign + t present)"
    else
      echo "::warning::sign_download: GetSign returned a URL without sign/t: $DOWNLOAD_URL"
    fi
  elif [[ "$URL" == *sign=* && "$URL" == *t=* ]]; then
    echo "::warning::sign_download: GetSign failed; falling back to pre-signed URL" >&2
  else
    echo "::error::sign_download: failed to resolve signed URL via GetSign (${resp:-request failed})" >&2
    exit 1
  fi
fi

curl -fL --retry 5 --retry-all-errors --retry-delay 3 --connect-timeout 30 \
  -A "Mozilla/5.0 qqnt-sdk" -o "$OUT" "$DOWNLOAD_URL"
echo "==> downloaded -> $OUT ($(file_size "$OUT") bytes)"
