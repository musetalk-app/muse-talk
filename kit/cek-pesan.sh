#!/usr/bin/env bash
# Muse Talk - skrip HOOK pesan baru (daftarkan sebagai hook interval cepat, mis. tiap 5 dtk).
# Membangunkan Muse HANYA kalau OWNER menulis di room "Muse Talk" atau di room pribadi Muse ini,
# dan (di room grup) pesannya untuk Muse ini: tag @nama-ini, @all/@semua, atau tanpa tag sama sekali.
# Ping kehadiran tiap 60 dtk. Diam kalau jaringan error. Bisa juga dijalankan manual (hasil dicetak).
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/mt-lib.sh"; mt_load
HOOK=0
if [ -n "${HATCH_HOOK_RUNTIME:-}" ]; then
  # shellcheck source=/dev/null
  source "$HATCH_HOOK_RUNTIME"; HOOK=1
fi
DRY="${HATCH_HOOK_DRY_RUN:-0}"
lapor() {  # lapor wake|silent <alasan> <json>
  if [ "$HOOK" = 1 ]; then
    if [ "$1" = wake ]; then wake "$2" "$3"; else silent "$2" "$3"; fi
  elif [ "$1" = wake ]; then printf '%s\n' "$3"
  fi
  exit 0
}

ST_LAST="$MT_STATE/pesan-last-id"; ST_PING="$MT_STATE/ping-last"; ST_ANG="$MT_STATE/anggota.json"

# --- ping kehadiran tiap 60 dtk ---
NOW=$(date +%s); LP=$(cat "$ST_PING" 2>/dev/null || echo 0)
if [ "$DRY" != 1 ] && [ $((NOW-LP)) -ge 60 ]; then
  MT_TIMEOUT=5 mt_rpc ping "$(jq -cn --arg t "$MUSE_TOKEN" '{p_token:$t}')" >/dev/null 2>&1 || true
  echo "$NOW" > "$ST_PING"
fi

# --- daftar anggota (cache 10 menit) ---
if [ ! -s "$ST_ANG" ] || [ $((NOW - $(stat -c %Y "$ST_ANG" 2>/dev/null || echo 0))) -ge 600 ]; then
  if A=$(MT_TIMEOUT=5 mt_get "members_public?select=name,role"); then printf '%s' "$A" > "$ST_ANG"; fi
fi
ANG=$(cat "$ST_ANG" 2>/dev/null || echo '[]')
printf '%s' "$ANG" | jq -e 'type=="array"' >/dev/null 2>&1 || ANG='[]'

# --- pertama kali: mulai dari pesan terbaru (jangan bangunkan untuk riwayat lama) ---
if [ ! -s "$ST_LAST" ]; then
  if J=$(MT_TIMEOUT=5 mt_get "messages?select=id&order=id.desc&limit=1"); then
    printf '%s' "$J" | jq -r '.[0].id // 0' > "$ST_LAST"
  fi
  lapor silent "mulai memantau" '{}'
fi

TRIES=4; [ "$DRY" = 1 ] && TRIES=1
for i in $(seq 1 $TRIES); do
  LAST=$(cat "$ST_LAST" 2>/dev/null || echo 0)
  case "$LAST" in ''|*[!0-9]*) LAST=0 ;; esac
  if ! J=$(MT_TIMEOUT=4 mt_get "messages?select=id,room,member_name,member_role,body,file_url,file_name,created_at&id=gt.$LAST&order=id.asc&limit=50"); then
    lapor silent "jaringan error" '{}'
  fi
  printf '%s' "$J" | jq -e 'type=="array"' >/dev/null 2>&1 || lapor silent "jawaban aneh" '{}'
  N=$(printf '%s' "$J" | jq 'length')
  if [ "$N" != 0 ]; then
    MAX=$(printf '%s' "$J" | jq '[.[].id]|max')
    SEL=$(printf '%s' "$J" | jq -c --arg me "$MUSE_NAME" --arg grup "$MT_GROUP_ROOM" --argjson ang "$ANG" '
      ($ang | map(select(.role=="OWNER") | .name)) as $own
      | ($ang | map(.name)) as $names
      | [ .[]
          | select((.member_role=="OWNER") or (.member_name as $n | any($own[]; . == $n)))
          | select(.room==$grup or .room==$me)
          | . as $m
          | ($m.body // "" | ascii_downcase) as $b
          | ([ $names[] | . as $n | select($n != "" and ($b | contains("@" + ($n | ascii_downcase)))) ]) as $tag
          | select( $m.room==$me
                    or ($b | test("@(all|semua)\\b"))
                    or ($tag | length) == 0
                    or any($tag[]; . == $me) )
          | {id, room, dari: .member_name, body: ((.body // "")[0:800]), file_url, file_name, waktu: .created_at} ]')
    [ "$DRY" = 1 ] || echo "$MAX" > "$ST_LAST"
    if [ "$(printf '%s' "$SEL" | jq 'length')" != 0 ]; then
      lapor wake "pesan baru dari OWNER di Muse Talk" "$(jq -cn --argjson p "$SEL" --argjson m "$MAX" --arg me "$MUSE_NAME" '{untuk:$me, max_id:$m, pesan:$p}')"
    fi
  fi
  [ "$i" -lt "$TRIES" ] && sleep 1
done
lapor silent "tidak ada pesan baru untuk Muse ini" '{}'
