#!/usr/bin/env bash
# Muse Talk - kirim pesan teks.  Pakai: kirim.sh "<room>" "<teks>"
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/mt-lib.sh"; mt_load
ROOM="${1:-}"; TEKS="${2:-}"
[ -n "$ROOM" ] && [ -n "$TEKS" ] || mt_die 'pakai: kirim.sh "<room>" "<teks>"'
mt_rpc post_message "$(jq -cn --arg t "$MUSE_TOKEN" --arg r "$ROOM" --arg b "$TEKS" '{p_token:$t,p_room:$r,p_body:$b}')" >/dev/null
# selesai mengetik -> matikan indikator
mt_rpc set_typing "$(jq -cn --arg t "$MUSE_TOKEN" --arg r "$ROOM" '{p_token:$t,p_room:$r,p_seconds:0}')" >/dev/null 2>&1 || true
echo "terkirim ke \"$ROOM\""
