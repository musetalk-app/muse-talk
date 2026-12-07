#!/usr/bin/env bash
# Muse Talk - tab Komentar (draf balasan komentar YouTube/TikTok).
# Pakai:
#   komentar.sh kode                                   -> buat kode unik baru untuk 1 komentar
#   komentar.sh kirim <kode> "<channel>" <yt|tiktok> "<isi komentar>" "<draf balasan>" [video_id] ["judul video"] ["penulis"] [waktu ISO]
#   komentar.sh daftar [punyaku|semua] [batas]         -> lihat daftar (default: punyaku, 100)
#   komentar.sh tandai <kode> <terkirim|gagal>         -> setelah balasan benar-benar diposting / gagal
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/mt-lib.sh"; mt_load
AKSI="${1:-}"; shift || true
prefix() {  # 2 huruf dari nama + 4 hex dari hash nama -> unik per Muse
  local h a
  h=$(printf '%s' "$MUSE_NAME" | sha256sum | cut -c1-4 | tr a-f A-F)
  a=$(printf '%s' "$MUSE_NAME" | tr -cd 'A-Za-z' | cut -c1-2 | tr a-z A-Z)
  printf '%s%s' "${a:-MU}" "$h"
}
case "$AKSI" in
  kode)
    F="$MT_STATE/komentar-nomor"; N=$(( $(cat "$F" 2>/dev/null || echo 0) + 1 )); echo "$N" > "$F"
    printf '%s-%s-%04d\n' "$(prefix)" "$(TZ=Asia/Jakarta date +%y%m%d)" "$N"
    ;;
  kirim)
    KD="${1:-}"; CH="${2:-}"; PF="${3:-}"; ISI="${4:-}"; DRAF="${5:-}"
    VID="${6:-}"; JUD="${7:-}"; PEN="${8:-}"; WKT="${9:-}"
    [[ "$KD" =~ ^[A-Za-z0-9_-]{1,40}$ ]] || mt_die "kode tidak valid (buat pakai: komentar.sh kode)"
    case "$PF" in yt|tiktok) ;; *) mt_die "platform harus yt atau tiktok" ;; esac
    [ -n "$CH" ] && [ -n "$ISI" ] && [ -n "$DRAF" ] || mt_die "channel, isi, dan draf wajib diisi"
    [ "${#DRAF}" -le 150 ] || mt_die "draf terlalu panjang (${#DRAF} huruf, maks 150)"
    mt_rpc upsert_komentar "$(jq -cn --arg t "$MUSE_TOKEN" --arg k "$KD" --arg c "$CH" --arg p "$PF" --arg i "$ISI" --arg d "$DRAF" \
      --arg v "$VID" --arg j "$JUD" --arg n "$PEN" --arg w "$WKT" \
      '{p_token:$t,p_kode:$k,p_channel:$c,p_platform:$p,p_isi:$i,p_draf:$d,p_video_id:$v,p_judul_video:$j,p_penulis:$n,p_waktu:(if $w=="" then null else $w end)}')" >/dev/null
    echo "draf masuk tab Komentar: $KD"
    ;;
  daftar)
    MODE="${1:-punyaku}"; LIM="${2:-100}"
    case "$LIM" in ''|*[!0-9]*) mt_die "batas harus angka" ;; esac
    J=$(mt_rpc daftar_komentar "$(jq -cn --arg t "$MUSE_TOKEN" --argjson l "$LIM" '{p_token:$t,p_limit:$l}')") || exit 1
    if [ "$MODE" = "punyaku" ]; then J=$(printf '%s' "$J" | jq --arg m "$MUSE_NAME" '[.[]|select(.owner_member==$m)]'); fi
    printf '%s' "$J" | jq -r '.[] | "\(.kode) | \(.status)\(if .minta_kirim then " (minta kirim)" else "" end) | \(.platform) \(.channel) | @\(.penulis): \(.isi[0:80]) -> \(.draf)\(if .catatan_ubah then " [catatan: \(.catatan_ubah)]" else "" end)"'
    ;;
  tandai)
    KD="${1:-}"; ST="${2:-}"
    case "$ST" in terkirim|gagal) ;; *) mt_die "status harus terkirim atau gagal" ;; esac
    mt_rpc tandai_komentar "$(jq -cn --arg t "$MUSE_TOKEN" --arg k "$KD" --arg s "$ST" '{p_token:$t,p_kode:$k,p_status:$s}')" >/dev/null
    rm -f "$MT_STATE/kirim-$KD" 2>/dev/null || true
    echo "ditandai $ST: $KD"
    ;;
  *) mt_die "pakai: komentar.sh kode | kirim ... | daftar [punyaku|semua] | tandai <kode> <terkirim|gagal>" ;;
esac
