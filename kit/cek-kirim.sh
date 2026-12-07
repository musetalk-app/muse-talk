#!/usr/bin/env bash
# Muse Talk - cari balasan komentar yang sudah di-ACC OWNER dan diminta kirim (milik channel Muse ini).
# Daftarkan sebagai hook/job tiap 5 menit. Kalau ada -> Muse memposting balasan PERSIS sekali,
# lalu: komentar.sh tandai <kode> terkirim (atau gagal). Bisa juga dijalankan manual (hasil dicetak).
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/mt-lib.sh"; mt_load
HOOK=0
if [ -n "${HATCH_HOOK_RUNTIME:-}" ]; then
  # shellcheck source=/dev/null
  source "$HATCH_HOOK_RUNTIME"; HOOK=1
fi
DRY="${HATCH_HOOK_DRY_RUN:-0}"
lapor() {
  if [ "$HOOK" = 1 ]; then
    if [ "$1" = wake ]; then wake "$2" "$3"; else silent "$2" "$3"; fi
  elif [ "$1" = wake ]; then printf '%s\n' "$3" | jq .
  else echo "tidak ada balasan yang perlu dikirim"
  fi
  exit 0
}
J=$(MT_TIMEOUT=15 mt_rpc daftar_komentar "$(jq -cn --arg t "$MUSE_TOKEN" '{p_token:$t,p_limit:300}')" 2>/dev/null) || lapor silent "jaringan error" '{}'
printf '%s' "$J" | jq -e 'type=="array"' >/dev/null 2>&1 || lapor silent "jawaban aneh" '{}'
SIAP=$(printf '%s' "$J" | jq -c --arg me "$MUSE_NAME" '[.[] | select(.owner_member==$me and .status=="acc" and .minta_kirim != null)
        | {kode, platform, channel, video_id, judul_video, penulis, isi, balasan: .draf, minta_kirim}]')
# Jangan bangunkan dua kali untuk permintaan yang sama selama 30 menit (cegah balasan dobel).
NOW=$(date +%s); BARU='[]'
while IFS= read -r row; do
  [ -n "$row" ] || continue
  KD=$(printf '%s' "$row" | jq -r .kode); MK=$(printf '%s' "$row" | jq -r .minta_kirim)
  F="$MT_STATE/kirim-$(printf '%s' "$KD" | tr -c 'A-Za-z0-9_-' '_')"
  if [ -f "$F" ] && [ "$(head -1 "$F")" = "$MK" ] && [ $((NOW - $(stat -c %Y "$F"))) -lt 1800 ]; then continue; fi
  [ "$DRY" = 1 ] || printf '%s\n' "$MK" > "$F"
  BARU=$(printf '%s' "$BARU" | jq -c --argjson r "$row" '. + [$r]')
done < <(printf '%s' "$SIAP" | jq -c '.[]')
if [ "$(printf '%s' "$BARU" | jq length)" != 0 ]; then
  lapor wake "ada balasan komentar ACC yang harus diposting" "$(jq -cn --argjson b "$BARU" '{kirim:$b, catatan:"posting tiap balasan PERSIS sekali, lalu komentar.sh tandai <kode> terkirim|gagal"}')"
fi
lapor silent "tidak ada balasan ACC baru" '{}'
