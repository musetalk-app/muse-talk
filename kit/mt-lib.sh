#!/usr/bin/env bash
# Muse Talk - pustaka bersama untuk skrip kit. Dipakai lewat: source mt-lib.sh
# Tidak pernah mencetak token.

MT_HOME="${MT_HOME:-$HOME/workspace/muse-talk}"
MT_ENV="$MT_HOME/.env"
MT_STATE="$MT_HOME/state"
MT_GROUP_ROOM="Muse Talk"

mt_die() { echo "Muse Talk: $*" >&2; exit 1; }

mt_need() {
  local c
  for c in "$@"; do command -v "$c" >/dev/null 2>&1 || mt_die "butuh perintah '$c' (pasang dulu)"; done
}

mt_load() {
  mt_need curl jq
  [ -f "$MT_ENV" ] || mt_die "belum terpasang. Jalankan pasang.sh dulu."
  # shellcheck disable=SC1090
  source "$MT_ENV"
  [ -n "${SUPA_URL:-}" ] && [ -n "${SUPA_KEY:-}" ] && [ -n "${MUSE_TOKEN:-}" ] || mt_die "file .env tidak lengkap. Jalankan pasang.sh lagi."
  mkdir -p "$MT_STATE"
}

# Alamat yang benar-benar dihubungi (MT_TEST_BASE hanya untuk uji lokal).
mt_base() { printf '%s' "${MT_TEST_BASE:-$SUPA_URL}"; }

# mt_rpc <nama_fungsi> <json_body>  -> cetak isi jawaban; gagal = exit code 1 + pesan ke stderr
mt_rpc() {
  local fn="$1" body="$2" out code
  out=$(printf '%s' "$body" | curl -sS --max-time "${MT_TIMEOUT:-20}" -w '\n%{http_code}' \
        -X POST "$(mt_base)/rest/v1/rpc/$fn" \
        -H "apikey: $SUPA_KEY" -H "Authorization: Bearer $SUPA_KEY" \
        -H "Content-Type: application/json" --data-binary @- 2>/dev/null) || { echo "jaringan gagal ($fn)" >&2; return 1; }
  code="${out##*$'\n'}"; out="${out%$'\n'*}"
  if [ "${code:0:1}" != "2" ]; then
    local msg
    msg=$(printf '%s' "$out" | jq -r '.message // .error // .msg // empty' 2>/dev/null)
    echo "gagal ($fn, HTTP $code): ${msg:-$out}" >&2
    return 1
  fi
  printf '%s' "$out"
}

# mt_get <path_dan_query>  (GET ke /rest/v1/...)
mt_get() {
  curl -sS --fail --max-time "${MT_TIMEOUT:-20}" "$(mt_base)/rest/v1/$1" \
       -H "apikey: $SUPA_KEY" -H "Authorization: Bearer $SUPA_KEY" 2>/dev/null
}

mt_uri() { jq -rn --arg s "$1" '$s|@uri'; }
