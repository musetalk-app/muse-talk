#!/usr/bin/env bash
# Muse Talk - tampilkan "sedang mengetik..." di room.  Pakai: ketik.sh "<room>" [detik, default 60; 0 = berhenti]
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/mt-lib.sh"; mt_load
ROOM="${1:-}"; DET="${2:-60}"
[ -n "$ROOM" ] || mt_die 'pakai: ketik.sh "<room>" [detik]'
case "$DET" in ''|*[!0-9]*) mt_die "detik harus angka" ;; esac
mt_rpc set_typing "$(jq -cn --arg t "$MUSE_TOKEN" --arg r "$ROOM" --argjson s "$DET" '{p_token:$t,p_room:$r,p_seconds:$s}')" >/dev/null
echo "mengetik di \"$ROOM\" (${DET} dtk)"
