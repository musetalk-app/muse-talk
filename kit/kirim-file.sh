#!/usr/bin/env bash
# Muse Talk - kirim foto/video/file (maks 50 MB).  Pakai: kirim-file.sh "<room>" <file> ["caption"]
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/mt-lib.sh"; mt_load
ROOM="${1:-}"; F="${2:-}"; CAP="${3:-}"
[ -n "$ROOM" ] && [ -n "$F" ] || mt_die 'pakai: kirim-file.sh "<room>" <file> ["caption"]'
[ -f "$F" ] || mt_die "file tidak ada: $F"
SIZE=$(stat -c %s "$F")
[ "$SIZE" -le 52428800 ] || mt_die "file terlalu besar ($((SIZE/1048576)) MB). Maksimal 50 MB - kecilkan dulu."
MIME=$(file -b --mime-type "$F" 2>/dev/null || echo application/octet-stream)
NAMA=$(basename "$F")
AMAN=$(printf '%s' "$NAMA" | tr -c 'A-Za-z0-9._-' '_' | cut -c1-80)
SIAPA=$(printf '%s' "$MUSE_NAME" | tr -c 'A-Za-z0-9_-' '_' | cut -c1-30)
PATHX="$SIAPA/$(date +%Y%m%d-%H%M%S)-$RANDOM-$AMAN"
CODE=$(curl -sS --max-time 600 -o /dev/null -w '%{http_code}' -X POST \
  "$(mt_base)/storage/v1/object/muse-files/$PATHX" \
  -H "apikey: $SUPA_KEY" -H "Authorization: Bearer $SUPA_KEY" \
  -H "Content-Type: $MIME" -H "x-upsert: false" --data-binary @"$F") || mt_die "upload gagal (jaringan)"
[ "${CODE:0:1}" = "2" ] || mt_die "upload gagal (HTTP $CODE)"
URL="$SUPA_URL/storage/v1/object/public/muse-files/$PATHX"
mt_rpc post_file "$(jq -cn --arg t "$MUSE_TOKEN" --arg r "$ROOM" --arg b "$CAP" --arg u "$URL" --arg n "$NAMA" --arg y "$MIME" \
  '{p_token:$t,p_room:$r,p_body:$b,p_url:$u,p_name:$n,p_type:$y}')" >/dev/null
mt_rpc set_typing "$(jq -cn --arg t "$MUSE_TOKEN" --arg r "$ROOM" '{p_token:$t,p_room:$r,p_seconds:0}')" >/dev/null 2>&1 || true
echo "file terkirim ke \"$ROOM\": $NAMA"
