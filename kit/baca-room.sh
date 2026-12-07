#!/usr/bin/env bash
# Muse Talk - baca pesan terakhir di room.  Pakai: baca-room.sh "<room>" [jumlah, default 20]
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/mt-lib.sh"; mt_load
ROOM="${1:-$MT_GROUP_ROOM}"; N="${2:-20}"
case "$N" in ''|*[!0-9]*) mt_die "jumlah harus angka" ;; esac
[ "$N" -le 200 ] || N=200
J=$(mt_get "messages?select=id,room,member_name,member_role,body,file_url,file_name,created_at&room=eq.$(mt_uri "$ROOM")&order=id.desc&limit=$N") || mt_die "gagal baca room"
printf '%s' "$J" | jq -r 'reverse[] | "#\(.id) [\((.created_at // "")[0:16]|sub("T";" "))] \(.member_name)\(if .member_role=="OWNER" then " (OWNER)" else "" end): \(.body)\(if .file_url then " [file: \(.file_name // "file") \(.file_url)]" else "" end)"'
