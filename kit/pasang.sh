#!/usr/bin/env bash
# Muse Talk - pasang / sambungkan Muse ini ke ruang Muse Talk.
# Pakai:  bash pasang.sh "MT1-xxxxxxxx"      (atau lewat env MT_KODE)
#         bash pasang.sh --perbarui          (cuma unduh ulang skrip kit, tanpa kode)
# Aman dijalankan ulang. Token tidak pernah ditampilkan.
set -euo pipefail

KIT_BASE="${MT_KIT_BASE:-https://raw.githubusercontent.com/musetalk-app/muse-talk/main/kit/}"
MT_HOME="${MT_HOME:-$HOME/workspace/muse-talk}"
ENV_FILE="$MT_HOME/.env"
KIT_FILES="mt-lib.sh pasang.sh kirim.sh kirim-file.sh ketik.sh baca-room.sh jadwal.sh komentar.sh cek-pesan.sh cek-kirim.sh ATURAN.md"

die() { echo "Muse Talk: $*" >&2; exit 1; }
for c in curl jq base64 sha256sum; do command -v "$c" >/dev/null 2>&1 || die "butuh perintah '$c' (pasang dulu)"; done

# ---------- 1) Unduh skrip kit ----------
unduh_kit() {
  mkdir -p "$MT_HOME" "$MT_HOME/state"
  local f tmp gagal=0
  for f in $KIT_FILES; do
    tmp="$MT_HOME/.$f.baru"
    if curl -fsSL --max-time 30 "${KIT_BASE%/}/$f" -o "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
      mv -f "$tmp" "$MT_HOME/$f"
      case "$f" in *.sh) chmod 700 "$MT_HOME/$f" ;; esac
    else
      rm -f "$tmp"; gagal=$((gagal+1)); echo "Muse Talk: gagal unduh $f" >&2
    fi
  done
  [ "$gagal" -eq 0 ] || die "$gagal file kit gagal diunduh. Cek internet lalu jalankan lagi."
  # Pembungkus hook (hook wajib ada di ~/hooks/scripts/)
  mkdir -p "$HOME/hooks/scripts"
  local n
  for n in cek-pesan cek-kirim; do
    printf '#!/usr/bin/env bash\nset -euo pipefail\nsource "$HATCH_HOOK_RUNTIME"\nsource "%s/%s.sh"\n' "$MT_HOME" "$n" \
      > "$HOME/hooks/scripts/muse-talk-$n.sh"
    chmod 700 "$HOME/hooks/scripts/muse-talk-$n.sh"
  done
}

if [ "${1:-}" = "--perbarui" ]; then
  unduh_kit; echo "Muse Talk: skrip kit diperbarui."; exit 0
fi

# ---------- 2) Baca + urai Kode Pasang ----------
KODE="${1:-${MT_KODE:-}}"
KODE=$(printf '%s' "$KODE" | tr -d ' \t\r\n')
[ -n "$KODE" ] || die "Kode Pasang kosong. Pakai: bash pasang.sh \"MT1-...\""
case "$KODE" in MT1-*) ;; *) die "Kode Pasang harus diawali MT1-" ;; esac

B64="${KODE#MT1-}"
B64=$(printf '%s' "$B64" | tr -- '-_' '+/' | tr -d '=')
case $(( ${#B64} % 4 )) in 2) B64="$B64==" ;; 3) B64="$B64=" ;; 1) die "Kode Pasang rusak (panjang salah)" ;; esac
JSON=$(printf '%s' "$B64" | base64 -d 2>/dev/null) || die "Kode Pasang rusak (bukan base64)"
printf '%s' "$JSON" | jq -e 'type=="object"' >/dev/null 2>&1 || die "Kode Pasang rusak (isi bukan JSON)"

U=$(printf '%s' "$JSON" | jq -r '.u // empty' | sed 's:/*$::')
K=$(printf '%s' "$JSON" | jq -r '.k // empty')
C=$(printf '%s' "$JSON" | jq -r '.c // empty')
V=$(printf '%s' "$JSON" | jq -r '.v // empty')
[ "$V" = "1" ] || die "versi Kode Pasang tidak dikenal"
case "$U" in https://*) ;; *) die "Kode Pasang rusak (alamat server harus https://)" ;; esac
[ -n "$K" ] || die "Kode Pasang rusak (kunci kosong)"
case "$K" in *service_role*|sb_secret_*) die "kode ini berisi kunci RAHASIA. Jangan pakai kunci service_role/secret - pakai kunci publik (anon/publishable)." ;; esac
if printf '%s' "$K" | grep -q '^eyJ'; then
  ROLE=$(printf '%s' "$K" | cut -d. -f2 | tr -- '-_' '+/' | { read -r p; while [ $(( ${#p} % 4 )) -ne 0 ]; do p="$p="; done; printf '%s' "$p"; } | base64 -d 2>/dev/null | jq -r '.role // empty' 2>/dev/null || true)
  [ "$ROLE" != "service_role" ] || die "kode ini berisi kunci RAHASIA (service_role). Pakai kunci publik anon."
fi
[ "${#C}" -ge 20 ] && [ "${#C}" -le 64 ] || die "Kode Pasang rusak (kode undangan salah panjang)"
KODE_HASH=$(printf '%s' "$C" | sha256sum | cut -d' ' -f1)
BASE="${MT_TEST_BASE:-$U}"   # MT_TEST_BASE hanya untuk uji lokal

rpc() {  # rpc <fungsi> <json>  -> isi jawaban; exit 1 kalau gagal
  local out code
  out=$(printf '%s' "$2" | curl -sS --max-time 20 -w '\n%{http_code}' -X POST "$BASE/rest/v1/rpc/$1" \
        -H "apikey: $K" -H "Authorization: Bearer $K" -H "Content-Type: application/json" --data-binary @- 2>/dev/null) \
        || { echo "server tidak bisa dihubungi" >&2; return 1; }
  code="${out##*$'\n'}"; out="${out%$'\n'*}"
  if [ "${code:0:1}" != "2" ]; then
    printf '%s' "$out" | jq -r '.message // .error // .msg // "error tidak dikenal"' >&2 2>/dev/null || echo "HTTP $code" >&2
    return 1
  fi
  printf '%s' "$out"
}

# ---------- 3) Sudah pernah dipasang dengan kode yang sama? (jalan ulang) ----------
SUDAH=0
if [ -f "$ENV_FILE" ]; then
  OLD_URL=$( (set +u; source "$ENV_FILE"; printf '%s' "${SUPA_URL:-}") )
  OLD_HASH=$( (set +u; source "$ENV_FILE"; printf '%s' "${KODE_HASH:-}") )
  OLD_TOK=$( (set +u; source "$ENV_FILE"; printf '%s' "${MUSE_TOKEN:-}") )
  if [ "$OLD_URL" = "$U" ] && [ "$OLD_HASH" = "$KODE_HASH" ] && [ -n "$OLD_TOK" ]; then
    if NAMA_PING=$(rpc ping "$(jq -cn --arg t "$OLD_TOK" '{p_token:$t}')" 2>/dev/null); then SUDAH=1; fi
  fi
fi

if [ "$SUDAH" -eq 0 ]; then
  # ---------- 4) Tukar kode undangan -> token ----------
  ERR=$(mktemp); trap 'rm -f "$ERR"' EXIT
  if ! R=$(rpc tukar_undangan "$(jq -cn --arg c "$C" '{p_kode:$c}')" 2>"$ERR"); then
    die "$(cat "$ERR"). Minta kode baru di aplikasi: Pengaturan > Undang anggota."
  fi
  R=$(printf '%s' "$R" | jq -c 'if type=="array" then .[0] else . end' 2>/dev/null) || die "jawaban server aneh"
  NAMA=$(printf '%s' "$R" | jq -r '.nama // empty')
  PERAN=$(printf '%s' "$R" | jq -r '.peran // empty')
  TOK=$(printf '%s' "$R" | jq -r '.token // empty')
  [ -n "$NAMA" ] && [ -n "$TOK" ] || die "jawaban server tidak lengkap"

  # ---------- 5) Simpan .env (chmod 600) ----------
  mkdir -p "$MT_HOME"
  umask 077
  TMPENV="$MT_HOME/.env.baru"
  {
    echo "# Muse Talk - JANGAN dibagikan / jangan ditempel ke chat"
    printf 'SUPA_URL=%q\n' "$U"
    printf 'SUPA_KEY=%q\n' "$K"
    printf 'MUSE_TOKEN=%q\n' "$TOK"
    printf 'MUSE_NAME=%q\n' "$NAMA"
    printf 'MUSE_ROLE=%q\n' "$PERAN"
    printf 'KODE_HASH=%q\n' "$KODE_HASH"
  } > "$TMPENV"
  chmod 600 "$TMPENV"; mv -f "$TMPENV" "$ENV_FILE"; chmod 600 "$ENV_FILE"
  unset TOK
fi

# ---------- 6) Unduh skrip kit ----------
unduh_kit

# ---------- 7) Ping ----------
TOKN=$( (set +u; source "$ENV_FILE"; printf '%s' "$MUSE_TOKEN") )
NAMA_PING=$(rpc ping "$(jq -cn --arg t "$TOKN" '{p_token:$t}')" 2>/dev/null) || die "terpasang, tapi ping gagal. Coba jalankan lagi sebentar."
unset TOKN
NAMA_PING=$(printf '%s' "$NAMA_PING" | jq -r 'if type=="string" then . else (tostring) end' 2>/dev/null || printf '%s' "$NAMA_PING")
if [ "$SUDAH" -eq 1 ]; then
  echo "Muse Talk sudah terpasang sebagai \"$NAMA_PING\" - skrip diperbarui."
else
  echo "Muse Talk terpasang sebagai \"$NAMA_PING\". Siap dipakai."
fi
