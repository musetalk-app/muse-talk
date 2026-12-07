#!/usr/bin/env bash
# Muse Talk - isi jadwal upload di Dashboard.
# Pakai: jadwal.sh isi <YYYY-MM-DD> "<channel>" <HH:MM> ["judul"] [Siap|Terjadwal|Tayang] [url]
#        jadwal.sh lihat [YYYY-MM-DD]          (tanpa tanggal = 7 hari ke depan)
# Waktu pakai WIB. Hanya bisa mengubah slot milik sendiri (OWNER bisa semua).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/mt-lib.sh"; mt_load
AKSI="${1:-}"; shift || true
case "$AKSI" in
  isi)
    TGL="${1:-}"; CH="${2:-}"; JAM="${3:-}"; JUDUL="${4:-}"; ST="${5:-Siap}"; URL="${6:-}"
    [[ "$TGL" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || mt_die "tanggal harus YYYY-MM-DD"
    [[ "$JAM" =~ ^[0-2][0-9]:[0-5][0-9]$ ]] || mt_die "jam harus HH:MM (WIB)"
    [ -n "$CH" ] || mt_die "nama channel kosong"
    case "$ST" in Siap|Terjadwal|Tayang) ;; *) mt_die "status harus Siap / Terjadwal / Tayang" ;; esac
    mt_rpc upsert_schedule "$(jq -cn --arg t "$MUSE_TOKEN" --arg d "$TGL" --arg c "$CH" --arg s "$JAM" --arg j "$JUDUL" --arg st "$ST" --arg u "$URL" \
      '{p_token:$t,p_date:$d,p_channel:$c,p_slot_time:$s,p_title:$j,p_status:$st,p_url:(if $u=="" then null else $u end)}')" >/dev/null
    echo "jadwal tersimpan: $TGL $JAM $CH ($ST)"
    ;;
  lihat)
    TGL="${1:-}"
    if [ -n "$TGL" ]; then Q="date=eq.$TGL"; else Q="date=gte.$(TZ=Asia/Jakarta date +%F)&date=lte.$(TZ=Asia/Jakarta date -d '+7 day' +%F)"; fi
    J=$(mt_get "schedule?select=date,slot_time,channel,title,status,url,updated_by&$Q&order=date.asc,slot_time.asc") || mt_die "gagal baca jadwal"
    printf '%s' "$J" | jq -r '.[] | "\(.date) \(.slot_time) | \(.channel) | \(.status) | \(.title)\(if .url then " | \(.url)" else "" end) (oleh \(.updated_by))"'
    ;;
  *) mt_die 'pakai: jadwal.sh isi <YYYY-MM-DD> "<channel>" <HH:MM> ["judul"] [status] [url]  |  jadwal.sh lihat [YYYY-MM-DD]' ;;
esac
