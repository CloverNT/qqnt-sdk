#!/usr/bin/env bash
set -euo pipefail

# Download a QQ installer from Tencent's CDN, resolving the required signed URL first.
#
#   sign_download.sh <bare-qq-url> <output-path>
#
# QQ installer URLs on qqdl.gtimg.cn carry a time-limited anti-leech signature
# (?sign=<md5>&t=<unix>). The bare URL (as published in QQ's pcConfig.json) returns HTTP 403;
# the signature is what authorizes the download, independent of client IP / Referer / TLS.
#
# The signing key is server-side. QQ's own download page turns a bare URL into a signed one via
# a public, auth-less RPC (trpc.qqntv2.urlsign.UrlSign/GetSign); we call the same endpoint. This
# is robust (always-valid, time-fresh signatures) and needs no reverse-engineered key.

BARE="${1:?bare QQ download URL required}"
OUT="${2:?output path required}"

SIGN_RPC="https://im.qq.com/http2rpc/gotrpc/noauth/trpc.qqntv2.urlsign.UrlSign/GetSign"
X_OIDB='{"uint32_command":"0x9b8e","uint32_service_type":1}'

parse_signed_url() {
  # stdin: GetSign JSON response -> stdout: data.url (fails non-zero if retcode!=0 / missing)
  if command -v jq >/dev/null 2>&1; then
    jq -er 'if .retcode==0 and (.data.url|type=="string") then .data.url else error("GetSign retcode=\(.retcode)") end'
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import sys,json; d=json.load(sys.stdin); u=(d.get("data") or {}).get("url"); sys.exit("GetSign retcode="+str(d.get("retcode"))) if d.get("retcode")!=0 or not u else print(u)'
  else
    # Pure-shell fallback (no jq/python, e.g. Windows Git Bash): pull "url":"..." and unescape \/.
    local raw
    raw="$(cat)"
    printf '%s' "$raw" | grep -oE '"url"[[:space:]]*:[[:space:]]*"[^"]*"' | head -n1 \
      | sed -E 's/.*"url"[[:space:]]*:[[:space:]]*"//; s/"$//; s#\\/#/#g'
  fi
}

echo "==> resolving signed URL for: $BARE"
resp="$(curl -fsS --max-time 30 --retry 3 --retry-all-errors --retry-delay 2 -X POST "$SIGN_RPC" \
  -H 'Content-Type: application/json' \
  -H "x-oidb: ${X_OIDB}" \
  --data "{\"url\":\"${BARE}\"}")" || {
    echo "::error::sign_download: GetSign request failed (is im.qq.com reachable from here?)" >&2
    exit 1
  }

SIGNED="$(printf '%s' "$resp" | parse_signed_url)" || {
  echo "::error::sign_download: could not parse a signed URL from GetSign response: $resp" >&2
  exit 1
}
case "$SIGNED" in
  *sign=*t=*) echo "==> signed URL obtained (sign + t present)" ;;
  *)          echo "::warning::sign_download: GetSign returned a URL without sign/t: $SIGNED" ;;
esac

curl -fL --retry 5 --retry-all-errors --retry-delay 3 --connect-timeout 30 -o "$OUT" "$SIGNED"
echo "==> downloaded -> $OUT ($(wc -c <"$OUT" | tr -d ' ') bytes)"
