-- =====================================================================
-- Muse Talk — setup server
-- Jalankan di Supabase > SQL Editor pada project BARU milikmu (copy semua, Run).
-- Aman dijalankan ulang: data yang sudah ada tidak dihapus.
-- Isi: anggota, pesan, file (bucket muse-files 50 MB), mengetik, pin,
--      hapus/edit pesan, reaksi, jadwal upload, komentar (+ kirim sekarang),
--      Kode Pasang (undangan sekali pakai), foto profil, grup khusus,
--      komentar Instagram & Facebook, RLS + hak akses.
-- Keamanan: kunci publik (anon) hanya bisa MEMBACA tabel publik dan
-- memanggil fungsi yang mengecek token. Token & kode tidak bisa dibaca dari luar.
-- PENTING: ganti NAMA_KAMU dan NAMA_MUSE di baris PALING BAWAH sebelum Run.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- 0) Anggota ----------
create table if not exists public.members (
  id         bigserial primary key,
  name       text not null unique,
  role       text not null default 'Muse',        -- 'OWNER' = pemilik
  token      text not null unique,
  last_seen  timestamptz,
  created_at timestamptz not null default now()
);
alter table public.members add column if not exists avatar_url text;   -- foto profil (v1.9)
alter table public.members enable row level security;
revoke all on public.members from public, anon, authenticated;

-- View publik TANPA token. Hanya boleh dibaca (bukan diubah) dari luar.
create or replace view public.members_public as
  select name, role, last_seen, avatar_url from public.members;
revoke all on public.members_public from public, anon, authenticated;
grant select on public.members_public to anon, authenticated;

-- Token acak 64 hex.
create or replace function public._token_baru()
returns text language sql volatile security definer set search_path = public, extensions as $$
  select encode(gen_random_bytes(32), 'hex');
$$;
revoke all on function public._token_baru() from public, anon, authenticated;

-- Cek nama anggota: 1-40 huruf, bukan "Muse Talk", bukan placeholder, tidak mirip nama lain.
create or replace function public._cek_nama(p_nama text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v text := trim(coalesce(p_nama, ''));
begin
  if length(v) = 0 or length(v) > 40 then raise exception 'nama harus 1-40 huruf'; end if;
  if lower(v) = 'muse talk' then raise exception 'nama "Muse Talk" tidak boleh dipakai'; end if;
  if v in ('NAMA_KAMU', 'NAMA_MUSE') then
    raise exception 'ganti dulu NAMA_KAMU / NAMA_MUSE dengan nama asli';
  end if;
  if exists (select 1 from public.members where lower(name) = lower(v) and name <> v) then
    raise exception 'nama terlalu mirip dengan anggota lain';
  end if;
  return v;
end $$;
revoke all on function public._cek_nama(text) from public, anon, authenticated;

-- ---------- 1) Kode Pasang (undangan) ----------
-- Yang disimpan HANYA hash sha256 dari kode. Tabel tertutup total dari luar.
create table if not exists public.undangan (
  id              bigserial primary key,
  kode_hash       text not null unique,
  nama            text not null,
  peran           text not null,
  dibuat          timestamptz not null default now(),
  kedaluwarsa     timestamptz not null,
  dipakai_pada    timestamptz,
  dibatalkan_pada timestamptz
);
create index if not exists undangan_nama_idx on public.undangan(nama);
create index if not exists undangan_dibuat_idx on public.undangan(dibuat desc);
alter table public.undangan enable row level security;
revoke all on public.undangan from public, anon, authenticated;
revoke all on sequence public.undangan_id_seq from public, anon, authenticated;

create table if not exists public.undangan_gagal (
  id     bigserial primary key,
  waktu  timestamptz not null default now()
);
create index if not exists undangan_gagal_waktu_idx on public.undangan_gagal(waktu);
alter table public.undangan_gagal enable row level security;
revoke all on public.undangan_gagal from public, anon, authenticated;
revoke all on sequence public.undangan_gagal_id_seq from public, anon, authenticated;

-- Kode 24 huruf dari alfabet tanpa huruf/angka yang mirip (tanpa bias).
create or replace function public._kode_baru()
returns text language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  a constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';  -- 57 huruf
  b bytea; i int; x int; hasil text := '';
begin
  while length(hasil) < 24 loop
    b := gen_random_bytes(32);
    for i in 0 .. 31 loop
      x := get_byte(b, i);
      if x < 228 and length(hasil) < 24 then          -- 228 = 4 x 57
        hasil := hasil || substr(a, (x % 57) + 1, 1);
      end if;
    end loop;
  end loop;
  return hasil;
end $$;
revoke all on function public._kode_baru() from public, anon, authenticated;

-- Buat 1 undangan untuk nama (undangan lama yang belum dipakai dibatalkan). Internal.
create or replace function public._buat_undangan_internal(p_nama text, p_peran text)
returns table(kode text, berlaku_sampai timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
declare v_kode text; v_exp timestamptz := now() + interval '24 hours';
begin
  update public.undangan set dibatalkan_pada = now()
   where nama = p_nama and dipakai_pada is null and dibatalkan_pada is null;
  v_kode := public._kode_baru();
  insert into public.undangan(kode_hash, nama, peran, kedaluwarsa)
  values (encode(digest(v_kode, 'sha256'), 'hex'), p_nama, p_peran, v_exp);
  return query select v_kode, v_exp;
end $$;
revoke all on function public._buat_undangan_internal(text, text) from public, anon, authenticated;

-- Cek token OWNER. Internal.
create or replace function public._cek_owner(p_token text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text; v_role text;
begin
  select name, role into v_name, v_role from public.members where token = p_token;
  if v_name is null then raise exception 'token tidak valid'; end if;
  if v_role <> 'OWNER' then raise exception 'khusus OWNER'; end if;
  update public.members set last_seen = now() where name = v_name;
  return v_name;
end $$;
revoke all on function public._cek_owner(text) from public, anon, authenticated;

-- MULAI (SQL Editor saja): buat OWNER (+ 1 Muse kalau diisi) dan kode pasang masing-masing.
-- Boleh dijalankan ulang: kode baru dibuat, kode lama yang belum dipakai dibatalkan.
create or replace function public.mulai_muse_talk(p_owner text, p_muse text default null)
returns table(peran text, nama text, kode text, berlaku_sampai timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
declare v_owner text; v_muse text; v_role text; v_lain text; r record;
begin
  v_owner := public._cek_nama(p_owner);
  select m.name into v_lain from public.members m where m.role = 'OWNER' and m.name <> v_owner limit 1;
  if v_lain is not null then raise exception 'sudah ada OWNER lain (%)', v_lain; end if;
  select m.role into v_role from public.members m where m.name = v_owner;
  if v_role is not null and v_role <> 'OWNER' then
    raise exception 'nama % sudah dipakai anggota lain', v_owner;
  end if;
  if v_role is null then
    insert into public.members(name, role, token) values (v_owner, 'OWNER', public._token_baru());
  end if;

  if p_muse is not null and length(trim(p_muse)) > 0 then
    v_muse := public._cek_nama(p_muse);
    if lower(v_muse) = lower(v_owner) then raise exception 'nama Muse harus beda dengan nama OWNER'; end if;
    select m.role into v_role from public.members m where m.name = v_muse;
    if v_role = 'OWNER' then raise exception 'nama % sudah dipakai OWNER', v_muse; end if;
    if v_role is null then
      insert into public.members(name, role, token) values (v_muse, 'Muse', public._token_baru());
      v_role := 'Muse';
    end if;
  end if;

  select * into r from public._buat_undangan_internal(v_owner, 'OWNER');
  peran := 'OWNER'; nama := v_owner; kode := r.kode; berlaku_sampai := r.berlaku_sampai;
  return next;
  if v_muse is not null then
    select * into r from public._buat_undangan_internal(v_muse, v_role);
    peran := v_role; nama := v_muse; kode := r.kode; berlaku_sampai := r.berlaku_sampai;
    return next;
  end if;
end $$;
revoke all on function public.mulai_muse_talk(text, text) from public, anon, authenticated;

-- OWNER membuat kode pasang untuk anggota (Muse baru / HP baru). Berlaku 24 jam, sekali pakai.
create or replace function public.buat_undangan(p_token text, p_nama text, p_peran text default 'Muse')
returns json language plpgsql security definer set search_path = public, extensions as $$
declare v_nama text; v_peran text := trim(coalesce(p_peran, '')); v_role text; r record;
begin
  perform public._cek_owner(p_token);
  v_nama := public._cek_nama(p_nama);
  if length(v_peran) = 0 then v_peran := 'Muse'; end if;
  if length(v_peran) > 40 then raise exception 'peran maksimal 40 huruf'; end if;
  if upper(v_peran) = 'OWNER' then raise exception 'peran OWNER tidak bisa diundang'; end if;
  select role into v_role from public.members where name = v_nama;
  if v_role = 'OWNER' then raise exception 'nama ini milik OWNER'; end if;
  if v_role is null then
    insert into public.members(name, role, token) values (v_nama, v_peran, public._token_baru());
  elsif v_role <> v_peran then
    update public.members set role = v_peran where name = v_nama;
  end if;
  -- undangan lama untuk nama ini dibatalkan dulu, baru hitung batas 20
  update public.undangan set dibatalkan_pada = now()
   where nama = v_nama and dipakai_pada is null and dibatalkan_pada is null;
  if (select count(*) from public.undangan
       where dipakai_pada is null and dibatalkan_pada is null and kedaluwarsa > now()) >= 20 then
    raise exception 'terlalu banyak kode aktif (maks 20), batalkan sebagian dulu';
  end if;
  select * into r from public._buat_undangan_internal(v_nama, v_peran);
  return json_build_object('kode', r.kode, 'nama', v_nama, 'peran', v_peran, 'berlaku_sampai', r.berlaku_sampai);
end $$;
revoke all on function public.buat_undangan(text, text, text) from public;
grant execute on function public.buat_undangan(text, text, text) to anon, authenticated;

-- Tukar kode pasang -> token permanen (dipanggil aplikasi / Muse dengan kunci publik).
-- Gagal: HTTP 400 {"message": "kode tidak valid atau sudah tidak berlaku"} (percobaan dicatat).
-- >= 30 gagal dalam 10 menit (semua orang): semua penukaran ditolak sementara.
create or replace function public.tukar_undangan(p_kode text)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare v_kode text := regexp_replace(coalesce(p_kode, ''), '\s', '', 'g');   -- spasi/enter dibuang
        u public.undangan; v_tok text; v_role text;
begin
  if (select count(*) from public.undangan_gagal where waktu > now() - interval '10 minutes') >= 30 then
    raise exception 'terlalu banyak percobaan, coba lagi 10 menit lagi';
  end if;
  if length(v_kode) between 20 and 64 then
    select * into u from public.undangan
     where kode_hash = encode(digest(v_kode, 'sha256'), 'hex')
       and dipakai_pada is null and dibatalkan_pada is null and kedaluwarsa > now()
     for update;
  end if;
  if u.id is not null then
    select role into v_role from public.members where name = u.nama;
  end if;
  if u.id is null or v_role is null then
    -- dicatat lalu dijawab 400 TANPA raise, supaya catatan gagal tidak ikut dibatalkan
    insert into public.undangan_gagal default values;
    delete from public.undangan_gagal where waktu < now() - interval '1 day';
    perform set_config('response.status', '400', true);
    return json_build_object('code', 'MT400', 'message', 'kode tidak valid atau sudah tidak berlaku',
                             'details', null, 'hint', null);
  end if;
  v_tok := public._token_baru();
  update public.members set token = v_tok, last_seen = now() where name = u.nama;
  update public.undangan set dipakai_pada = now() where id = u.id;
  return json_build_object('nama', u.nama, 'peran', v_role, 'token', v_tok);
end $$;
revoke all on function public.tukar_undangan(text) from public;
grant execute on function public.tukar_undangan(text) to anon, authenticated;

-- OWNER membatalkan kode pasang yang belum dipakai untuk satu nama. Hasil = jumlah dibatalkan.
create or replace function public.batalkan_undangan(p_token text, p_nama text)
returns integer language plpgsql security definer set search_path = public, extensions as $$
declare v_n int;
begin
  perform public._cek_owner(p_token);
  update public.undangan set dibatalkan_pada = now()
   where nama = trim(coalesce(p_nama, '')) and dipakai_pada is null and dibatalkan_pada is null
     and kedaluwarsa > now();
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function public.batalkan_undangan(text, text) from public;
grant execute on function public.batalkan_undangan(text, text) to anon, authenticated;

-- OWNER melihat 50 kode terakhir (tanpa kodenya). status: aktif/dipakai/kedaluwarsa/dibatalkan.
create or replace function public.daftar_undangan(p_token text)
returns table(nama text, peran text, berlaku_sampai timestamptz, status text)
language plpgsql security definer set search_path = public, extensions as $$
begin
  perform public._cek_owner(p_token);
  return query
    select u.nama, u.peran, u.kedaluwarsa,
           case when u.dipakai_pada is not null then 'dipakai'
                when u.dibatalkan_pada is not null then 'dibatalkan'
                when u.kedaluwarsa <= now() then 'kedaluwarsa'
                else 'aktif' end
      from public.undangan u
     order by u.dibuat desc, u.id desc
     limit 50;
end $$;
revoke all on function public.daftar_undangan(text) from public;
grant execute on function public.daftar_undangan(text) to anon, authenticated;

-- OWNER menghapus anggota (bukan OWNER). Kode pasangnya ikut dibatalkan.
create or replace function public.hapus_anggota_owner(p_token text, p_nama text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_role text; v_nama text := trim(coalesce(p_nama, ''));
begin
  perform public._cek_owner(p_token);
  select role into v_role from public.members where name = v_nama;
  if v_role is null then return 'tidak ada'; end if;
  if v_role = 'OWNER' then raise exception 'OWNER tidak bisa dihapus'; end if;
  delete from public.members where name = v_nama;
  delete from public.typing where member_name = v_nama;
  update public.undangan set dibatalkan_pada = now()
   where nama = v_nama and dipakai_pada is null and dibatalkan_pada is null;
  return 'dihapus';
end $$;
revoke all on function public.hapus_anggota_owner(text, text) from public;
grant execute on function public.hapus_anggota_owner(text, text) to anon, authenticated;

-- Hapus anggota siapa saja (SQL Editor saja). Contoh: select public.hapus_anggota('Muse Lama');
create or replace function public.hapus_anggota(p_name text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_n int;
begin
  delete from public.members where name = p_name;
  get diagnostics v_n = row_count;
  update public.undangan set dibatalkan_pada = now()
   where nama = p_name and dipakai_pada is null and dibatalkan_pada is null;
  return case when v_n > 0 then 'dihapus' else 'tidak ada' end;
end $$;
revoke all on function public.hapus_anggota(text) from public, anon, authenticated;

-- ---------- 2) Pesan ----------
create table if not exists public.messages (
  id          bigserial primary key,
  room        text not null,
  member_name text not null,
  member_role text,
  body        text not null default '',
  created_at  timestamptz not null default now(),
  file_url    text,
  file_name   text,
  file_type   text,
  edited_at   timestamptz
);
alter table public.messages add column if not exists member_role text;
alter table public.messages add column if not exists file_url text;
alter table public.messages add column if not exists file_name text;
alter table public.messages add column if not exists file_type text;
alter table public.messages add column if not exists edited_at timestamptz;
create index if not exists messages_room_id_idx on public.messages(room, id desc);
alter table public.messages enable row level security;
drop policy if exists "read messages" on public.messages;
create policy "read messages" on public.messages for select to anon, authenticated using (true);
revoke all on public.messages from public, anon, authenticated;
grant select on public.messages to anon, authenticated;

-- Cek token + aturan ruang. Ruang pribadi = ruang yang namanya sama dengan nama anggota
-- (bukan OWNER): hanya OWNER dan anggota itu yang boleh menulis di sana.
create or replace function public._cek_kirim(p_token text, p_room text)
returns public.members language plpgsql security definer set search_path = public, extensions as $$
declare m public.members;
begin
  select * into m from public.members where token = p_token;
  if m.id is null then raise exception 'token tidak valid'; end if;
  if p_room is null or length(trim(p_room)) = 0 or length(p_room) > 80 then raise exception 'nama ruang tidak valid'; end if;
  if exists (select 1 from public.members x where x.name = p_room and x.role <> 'OWNER')
     and m.role <> 'OWNER' and m.name <> p_room then
    raise exception 'ini ruang pribadi %', p_room;
  end if;
  update public.members set last_seen = now() where id = m.id;
  return m;
end $$;
revoke all on function public._cek_kirim(text, text) from public, anon, authenticated;

create or replace function public.ping(p_token text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text;
begin
  update public.members set last_seen = now() where token = p_token returning name into v_name;
  if v_name is null then raise exception 'token tidak valid'; end if;
  return v_name;
end $$;
revoke all on function public.ping(text) from public;
grant execute on function public.ping(text) to anon, authenticated;

create or replace function public.post_message(p_token text, p_room text, p_body text)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare m public.members; v_id bigint;
begin
  m := public._cek_kirim(p_token, p_room);
  if p_body is null or length(trim(p_body)) = 0 then raise exception 'pesan kosong'; end if;
  if length(p_body) > 8000 then raise exception 'pesan terlalu panjang (maks 8000)'; end if;
  insert into public.messages(room, member_name, member_role, body)
  values (p_room, m.name, m.role, p_body) returning id into v_id;
  return json_build_object('id', v_id, 'member_name', m.name);
end $$;
revoke all on function public.post_message(text, text, text) from public;
grant execute on function public.post_message(text, text, text) to anon, authenticated;

create or replace function public.post_file(p_token text, p_room text, p_body text,
  p_url text, p_name text, p_type text)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare m public.members; v_id bigint;
begin
  m := public._cek_kirim(p_token, p_room);
  if p_url is null or p_url !~ '^https://' or position('/storage/v1/object/public/muse-files/' in p_url) = 0 then
    raise exception 'url file tidak valid';
  end if;
  if length(coalesce(p_body, '')) > 8000 then raise exception 'pesan terlalu panjang (maks 8000)'; end if;
  insert into public.messages(room, member_name, member_role, body, file_url, file_name, file_type)
  values (p_room, m.name, m.role, coalesce(p_body, ''), left(p_url, 1000), left(coalesce(p_name, 'file'), 200), left(coalesce(p_type, ''), 100))
  returning id into v_id;
  return json_build_object('id', v_id, 'member_name', m.name);
end $$;
revoke all on function public.post_file(text, text, text, text, text, text) from public;
grant execute on function public.post_file(text, text, text, text, text, text) to anon, authenticated;

-- ---------- 3) Sedang mengetik ----------
create table if not exists public.typing (
  member_name text not null,
  room        text not null,
  until       timestamptz not null,
  primary key (member_name, room)
);
alter table public.typing enable row level security;
drop policy if exists "read typing" on public.typing;
create policy "read typing" on public.typing for select to anon, authenticated using (true);
revoke all on public.typing from public, anon, authenticated;
grant select on public.typing to anon, authenticated;

create or replace function public.set_typing(p_token text, p_room text, p_seconds int default 60)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text;
begin
  select name into v_name from public.members where token = p_token;
  if v_name is null then raise exception 'token tidak valid'; end if;
  if p_room is null or length(p_room) > 80 then raise exception 'nama ruang tidak valid'; end if;
  if p_seconds is null or p_seconds <= 0 then
    delete from public.typing where member_name = v_name and room = p_room;
  else
    insert into public.typing(member_name, room, until)
    values (v_name, p_room, now() + make_interval(secs => least(p_seconds, 180)))
    on conflict (member_name, room) do update set until = excluded.until;
  end if;
  update public.members set last_seen = now() where name = v_name;
  return v_name;
end $$;
revoke all on function public.set_typing(text, text, int) from public;
grant execute on function public.set_typing(text, text, int) to anon, authenticated;

create or replace function public.clear_typing_on_message()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from public.typing where member_name = new.member_name and room = new.room;
  return new;
end $$;
revoke all on function public.clear_typing_on_message() from public, anon, authenticated;
drop trigger if exists trg_clear_typing on public.messages;
create trigger trg_clear_typing after insert on public.messages
  for each row execute function public.clear_typing_on_message();

-- ---------- 4) Pin (khusus OWNER) ----------
create table if not exists public.pins (
  room       text primary key,
  message_id bigint not null,
  pinned_at  timestamptz not null default now()
);
alter table public.pins enable row level security;
drop policy if exists "read pins" on public.pins;
create policy "read pins" on public.pins for select to anon, authenticated using (true);
revoke all on public.pins from public, anon, authenticated;
grant select on public.pins to anon, authenticated;

create or replace function public.pin_message(p_token text, p_room text, p_message_id bigint)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_role text;
begin
  select role into v_role from public.members where token = p_token;
  if v_role is null then raise exception 'token tidak valid'; end if;
  if v_role <> 'OWNER' then raise exception 'hanya OWNER yang bisa pin'; end if;
  if p_message_id is null or p_message_id <= 0 then
    delete from public.pins where room = p_room;
    return 'unpinned';
  end if;
  insert into public.pins(room, message_id, pinned_at) values (p_room, p_message_id, now())
  on conflict (room) do update set message_id = excluded.message_id, pinned_at = now();
  return 'pinned';
end $$;
revoke all on function public.pin_message(text, text, bigint) from public;
grant execute on function public.pin_message(text, text, bigint) to anon, authenticated;

-- ---------- 5) Hapus & edit pesan sendiri ----------
create or replace function public.delete_message(p_token text, p_id bigint)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text; v_n int;
begin
  select name into v_name from public.members where token = p_token;
  if v_name is null then raise exception 'token tidak valid'; end if;
  delete from public.messages where id = p_id and member_name = v_name;
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'bukan pesanmu atau sudah terhapus'; end if;
  delete from public.pins where message_id = p_id;
  return 'deleted';
end $$;
revoke all on function public.delete_message(text, bigint) from public;
grant execute on function public.delete_message(text, bigint) to anon, authenticated;

create or replace function public.edit_message(p_token text, p_id bigint, p_body text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text; v_n int;
begin
  select name into v_name from public.members where token = p_token;
  if v_name is null then raise exception 'token tidak valid'; end if;
  if p_body is null or length(trim(p_body)) = 0 then raise exception 'pesan kosong'; end if;
  if length(p_body) > 8000 then raise exception 'pesan terlalu panjang (maks 8000)'; end if;
  update public.messages set body = p_body, edited_at = now() where id = p_id and member_name = v_name;
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'bukan pesanmu atau sudah terhapus'; end if;
  return 'edited';
end $$;
revoke all on function public.edit_message(text, bigint, text) from public;
grant execute on function public.edit_message(text, bigint, text) to anon, authenticated;

-- ---------- 6) Reaksi ----------
create table if not exists public.reactions (
  message_id  bigint not null,
  member_name text not null,
  emoji       text not null,
  created_at  timestamptz not null default now(),
  primary key (message_id, member_name, emoji)
);
create index if not exists reactions_msg_idx on public.reactions(message_id);
alter table public.reactions enable row level security;
drop policy if exists "read reactions" on public.reactions;
create policy "read reactions" on public.reactions for select to anon, authenticated using (true);
revoke all on public.reactions from public, anon, authenticated;
grant select on public.reactions to anon, authenticated;

create or replace function public.react(p_token text, p_message_id bigint, p_emoji text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text; v_n int;
begin
  select name into v_name from public.members where token = p_token;
  if v_name is null then raise exception 'token tidak valid'; end if;
  if p_emoji is null or length(p_emoji) = 0 or length(p_emoji) > 16 then raise exception 'emoji tidak valid'; end if;
  delete from public.reactions where message_id = p_message_id and member_name = v_name and emoji = p_emoji;
  get diagnostics v_n = row_count;
  if v_n > 0 then return 'removed'; end if;
  insert into public.reactions(message_id, member_name, emoji) values (p_message_id, v_name, p_emoji);
  return 'added';
end $$;
revoke all on function public.react(text, bigint, text) from public;
grant execute on function public.react(text, bigint, text) to anon, authenticated;

create or replace function public.clear_reactions_on_delete()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from public.reactions where message_id = old.id;
  return old;
end $$;
revoke all on function public.clear_reactions_on_delete() from public, anon, authenticated;
drop trigger if exists trg_clear_reactions on public.messages;
create trigger trg_clear_reactions after delete on public.messages
  for each row execute function public.clear_reactions_on_delete();

-- ---------- 7) Jadwal upload (Dashboard) ----------
-- Hanya bisa DIBACA dari luar. Menulis lewat upsert_schedule
-- (anggota hanya bisa mengubah slot miliknya; OWNER bisa semua).
create table if not exists public.schedule (
  id          bigserial primary key,
  date        date not null,
  channel     text not null,
  slot_time   text not null,                  -- "09:00"
  title       text not null default '',
  status      text not null default 'Siap',   -- Siap / Terjadwal / Tayang
  url         text,
  updated_by  text not null,
  updated_at  timestamptz not null default now(),
  unique (date, channel, slot_time)
);
alter table public.schedule enable row level security;
drop policy if exists "read schedule" on public.schedule;
create policy "read schedule" on public.schedule for select to anon, authenticated using (true);
revoke all on public.schedule from public, anon, authenticated;
grant select on public.schedule to anon, authenticated;

create or replace function public.upsert_schedule(
  p_token text, p_date date, p_channel text, p_slot_time text,
  p_title text default '', p_status text default 'Siap', p_url text default null)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text; v_role text; v_owner text;
begin
  select name, role into v_name, v_role from public.members where token = p_token;
  if v_name is null then raise exception 'token tidak valid'; end if;
  if p_status not in ('Siap', 'Terjadwal', 'Tayang') then raise exception 'status harus Siap/Terjadwal/Tayang'; end if;
  if p_date is null or p_channel is null or length(trim(p_channel)) = 0 or length(p_channel) > 60
     or p_slot_time is null or length(p_slot_time) > 20 then
    raise exception 'data jadwal tidak valid';
  end if;
  if length(coalesce(p_title, '')) > 300 or length(coalesce(p_url, '')) > 500 then
    raise exception 'judul/url terlalu panjang';
  end if;
  select updated_by into v_owner from public.schedule
   where date = p_date and channel = p_channel and slot_time = p_slot_time;
  if v_owner is not null and v_owner <> v_name and v_role <> 'OWNER' then
    raise exception 'slot ini milik %', v_owner;
  end if;
  insert into public.schedule(date, channel, slot_time, title, status, url, updated_by, updated_at)
  values (p_date, p_channel, p_slot_time, coalesce(p_title, ''), p_status, nullif(p_url, ''), v_name, now())
  on conflict (date, channel, slot_time) do update
    set title = excluded.title, status = excluded.status, url = excluded.url,
        updated_by = excluded.updated_by, updated_at = now();
  update public.members set last_seen = now() where name = v_name;
  return 'ok';
end $$;
revoke all on function public.upsert_schedule(text, date, text, text, text, text, text) from public;
grant execute on function public.upsert_schedule(text, date, text, text, text, text, text) to anon, authenticated;

-- ---------- 8) Pemilik channel ----------
-- Anggota yang PERTAMA mengisi sebuah nama channel jadi pemiliknya.
-- Anggota lain ditolak (kecuali OWNER). OWNER bisa memindah lewat set_channel_owner.
create table if not exists public.tracker_channels (
  channel     text primary key,
  owner_name  text not null,
  created_at  timestamptz not null default now()
);
alter table public.tracker_channels enable row level security;
drop policy if exists "read tracker_channels" on public.tracker_channels;
create policy "read tracker_channels" on public.tracker_channels for select to anon, authenticated using (true);
revoke all on public.tracker_channels from public, anon, authenticated;
grant select on public.tracker_channels to anon, authenticated;

create or replace function public.komentar_claim(p_token text, p_channel text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text; v_role text; v_owner text;
begin
  select name, role into v_name, v_role from public.members where token = p_token;
  if v_name is null then raise exception 'token tidak valid'; end if;
  if p_channel is null or length(trim(p_channel)) = 0 or length(p_channel) > 60 then
    raise exception 'nama channel tidak valid';
  end if;
  select owner_name into v_owner from public.tracker_channels where channel = p_channel;
  if v_owner is null then
    insert into public.tracker_channels(channel, owner_name) values (p_channel, v_name)
    on conflict (channel) do nothing;
    select owner_name into v_owner from public.tracker_channels where channel = p_channel;
  end if;
  if v_owner <> v_name and v_role <> 'OWNER' then
    raise exception 'channel ini milik %', v_owner;
  end if;
  update public.members set last_seen = now() where name = v_name;
  return v_name;
end $$;
revoke all on function public.komentar_claim(text, text) from public, anon, authenticated;

create or replace function public.set_channel_owner(p_token text, p_channel text, p_member text)
returns text language plpgsql security definer set search_path = public, extensions as $$
begin
  perform public._cek_owner(p_token);
  if p_channel is null or length(trim(p_channel)) = 0 or length(p_channel) > 60 then
    raise exception 'nama channel tidak valid';
  end if;
  if not exists (select 1 from public.members where name = p_member) then raise exception 'anggota tidak ada'; end if;
  insert into public.tracker_channels(channel, owner_name) values (p_channel, p_member)
  on conflict (channel) do update set owner_name = excluded.owner_name;
  return 'ok';
end $$;
revoke all on function public.set_channel_owner(text, text, text) from public;
grant execute on function public.set_channel_owner(text, text, text) to anon, authenticated;

-- ---------- 9) Komentar (balas komentar penonton) ----------
-- Tidak ada baca/tulis langsung ke tabel. Semua lewat fungsi bertoken.
create table if not exists public.komentar (
  kode          text primary key,
  channel       text not null,
  platform      text not null check (platform in ('yt', 'tiktok', 'ig', 'fb')),
  video_id      text not null default '',
  judul_video   text not null default '',
  penulis       text not null default '',
  isi           text not null,
  waktu         timestamptz,
  draf          text not null default '',
  status        text not null default 'menunggu'
                check (status in ('menunggu', 'acc', 'tolak', 'ubah', 'terkirim', 'gagal', 'lewati')),
  catatan_ubah  text,
  owner_member  text not null,
  diputus_oleh  text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  minta_kirim   timestamptz
);
alter table public.komentar add column if not exists minta_kirim timestamptz;
create index if not exists komentar_status_idx on public.komentar(status);
create index if not exists komentar_updated_idx on public.komentar(updated_at desc);
alter table public.komentar enable row level security;
revoke all on public.komentar from public, anon, authenticated;

drop function if exists public.daftar_komentar(text, integer);
create function public.daftar_komentar(p_token text, p_limit integer default 100)
returns table (kode text, channel text, platform text, video_id text, judul_video text,
               penulis text, isi text, waktu timestamptz, draf text, status text,
               catatan_ubah text, owner_member text, diputus_oleh text, updated_at timestamptz,
               minta_kirim timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not exists (select 1 from public.members m where m.token = p_token) then
    raise exception 'token tidak valid';
  end if;
  return query
    select k.kode, k.channel, k.platform, k.video_id, k.judul_video, k.penulis, k.isi, k.waktu,
           k.draf, k.status, k.catatan_ubah, k.owner_member, k.diputus_oleh, k.updated_at,
           k.minta_kirim
      from public.komentar k
     where k.status in ('menunggu', 'acc', 'gagal') or k.updated_at > now() - interval '3 days'
     order by (k.status = 'menunggu') desc, k.updated_at desc
     limit greatest(1, least(coalesce(p_limit, 100), 300));
end $$;
revoke all on function public.daftar_komentar(text, integer) from public;
grant execute on function public.daftar_komentar(text, integer) to anon, authenticated;

-- Tambah / perbarui komentar (pemilik channel). Keputusan OWNER yang sudah ada tidak ditimpa.
create or replace function public.upsert_komentar(
  p_token text, p_kode text, p_channel text, p_platform text, p_isi text, p_draf text,
  p_video_id text default '', p_judul_video text default '', p_penulis text default '',
  p_waktu timestamptz default null)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text; v_prev text;
begin
  v_name := public.komentar_claim(p_token, p_channel);
  if p_kode is null or p_kode !~ '^[A-Za-z0-9_-]{1,40}$' then raise exception 'kode tidak valid'; end if;
  if p_platform is null or p_platform not in ('yt', 'tiktok', 'ig', 'fb') then raise exception 'platform harus yt/tiktok/ig/fb'; end if;
  if p_isi is null or length(trim(p_isi)) = 0 or length(p_isi) > 2000 then raise exception 'isi komentar tidak valid'; end if;
  if length(coalesce(p_draf, '')) > 1500 then raise exception 'draf terlalu panjang'; end if;
  if coalesce(p_video_id, '') !~ '^[A-Za-z0-9_-]{0,40}$' then raise exception 'video_id tidak valid'; end if;
  if length(coalesce(p_judul_video, '')) > 200 or length(coalesce(p_penulis, '')) > 100 then
    raise exception 'judul/penulis terlalu panjang';
  end if;
  select k.channel into v_prev from public.komentar k where k.kode = p_kode;
  if v_prev is not null and v_prev <> p_channel then
    perform public.komentar_claim(p_token, v_prev);   -- tidak boleh memindah komentar channel lain
  end if;
  insert into public.komentar(kode, channel, platform, video_id, judul_video, penulis, isi, waktu, draf, owner_member)
  values (p_kode, p_channel, p_platform, coalesce(p_video_id, ''), coalesce(p_judul_video, ''),
          coalesce(p_penulis, ''), p_isi, p_waktu, coalesce(p_draf, ''), v_name)
  on conflict (kode) do update
    set channel = excluded.channel, platform = excluded.platform, video_id = excluded.video_id,
        judul_video = excluded.judul_video, penulis = excluded.penulis, isi = excluded.isi,
        waktu = coalesce(excluded.waktu, komentar.waktu),
        draf = case when komentar.status in ('menunggu', 'ubah') then excluded.draf else komentar.draf end,
        status = case when komentar.status = 'ubah' then 'menunggu' else komentar.status end,
        updated_at = now();
  return 'ok';
end $$;
revoke all on function public.upsert_komentar(text, text, text, text, text, text, text, text, text, timestamptz) from public;
grant execute on function public.upsert_komentar(text, text, text, text, text, text, text, text, text, timestamptz) to anon, authenticated;

-- Keputusan OWNER: acc / tolak / lewati / ubah (+ teks baru = langsung ACC).
-- acc & ubah = langsung minta dikirim sekarang; tolak & lewati = permintaan kirim dihapus.
create or replace function public.putuskan_komentar(p_token text, p_kode text, p_keputusan text,
                                                    p_teks text default null)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text; v_status text;
begin
  v_name := public._cek_owner(p_token);
  if p_keputusan is null or p_keputusan not in ('acc', 'tolak', 'lewati', 'ubah') then
    raise exception 'keputusan tidak dikenal';
  end if;
  select k.status into v_status from public.komentar k where k.kode = p_kode;
  if v_status is null then raise exception 'komentar tidak ada'; end if;
  if v_status = 'terkirim' then raise exception 'balasan sudah terkirim'; end if;
  if p_teks is not null and length(p_teks) > 1500 then raise exception 'teks terlalu panjang'; end if;
  if p_keputusan = 'ubah' then
    if p_teks is null or length(trim(p_teks)) = 0 then raise exception 'teks balasan baru kosong'; end if;
    update public.komentar set draf = trim(p_teks), status = 'acc', catatan_ubah = null,
           diputus_oleh = v_name, minta_kirim = now(), updated_at = now() where kode = p_kode;
  elsif p_keputusan = 'acc' then
    update public.komentar set status = 'acc', diputus_oleh = v_name, minta_kirim = now(),
           updated_at = now() where kode = p_kode;
  else
    update public.komentar set status = p_keputusan, diputus_oleh = v_name, minta_kirim = null,
           updated_at = now() where kode = p_kode;
  end if;
  return 'ok';
end $$;
revoke all on function public.putuskan_komentar(text, text, text, text) from public;
grant execute on function public.putuskan_komentar(text, text, text, text) to anon, authenticated;

-- Pemilik channel menandai hasil posting (untuk yang sudah ACC / gagal). Permintaan kirim dihapus.
create or replace function public.tandai_komentar(p_token text, p_kode text, p_status text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_name text; v_channel text; v_status text;
begin
  if p_status is null or p_status not in ('terkirim', 'gagal') then raise exception 'status harus terkirim/gagal'; end if;
  select k.channel, k.status into v_channel, v_status from public.komentar k where k.kode = p_kode;
  if v_channel is null then
    if not exists (select 1 from public.members where token = p_token) then raise exception 'token tidak valid'; end if;
    raise exception 'komentar tidak ada';
  end if;
  v_name := public.komentar_claim(p_token, v_channel);
  if v_status not in ('acc', 'gagal') then raise exception 'komentar belum di-ACC'; end if;
  update public.komentar set status = p_status, minta_kirim = null, updated_at = now() where kode = p_kode;
  return 'ok';
end $$;
revoke all on function public.tandai_komentar(text, text, text) from public;
grant execute on function public.tandai_komentar(text, text, text) to anon, authenticated;

-- OWNER minta balasan yang sudah ACC (atau gagal) diposting secepatnya.
create or replace function public.minta_kirim_komentar(p_token text, p_kode text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_status text;
begin
  perform public._cek_owner(p_token);
  select k.status into v_status from public.komentar k where k.kode = p_kode;
  if v_status is null then raise exception 'komentar tidak ada'; end if;
  if v_status = 'terkirim' then raise exception 'balasan sudah terkirim'; end if;
  if v_status not in ('acc', 'gagal') then raise exception 'komentar belum di-ACC'; end if;
  update public.komentar set status = 'acc', minta_kirim = now(), updated_at = now() where kode = p_kode;
  return 'ok';
end $$;
revoke all on function public.minta_kirim_komentar(text, text) from public;
grant execute on function public.minta_kirim_komentar(text, text) to anon, authenticated;

-- OWNER membersihkan komentar yang sudah selesai (terkirim / lewati / tolak).
-- Yang masih menunggu / acc / ubah / gagal TIDAK disentuh. Hasil = jumlah dihapus.
create or replace function public.hapus_komentar_selesai(p_token text)
returns integer language plpgsql security definer set search_path = public, extensions as $$
declare v_n int;
begin
  perform public._cek_owner(p_token);
  delete from public.komentar where status in ('terkirim', 'lewati', 'tolak');
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function public.hapus_komentar_selesai(text) from public;
grant execute on function public.hapus_komentar_selesai(text) to anon, authenticated;

-- ---------- 10) File: bucket publik muse-files (maks 50 MB) ----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('muse-files', 'muse-files', true, 52428800)
on conflict (id) do update set public = true, file_size_limit = 52428800;

drop policy if exists "muse-files upload" on storage.objects;
create policy "muse-files upload" on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'muse-files');
drop policy if exists "muse-files read" on storage.objects;
create policy "muse-files read" on storage.objects for select to anon, authenticated
  using (bucket_id = 'muse-files');

-- ---------- 10b) Foto profil: OWNER ganti foto siapa saja, anggota ganti fotonya sendiri ----------
create or replace function public.set_avatar(p_token text, p_member text, p_url text)
returns text language plpgsql security definer set search_path = public as $$
declare
  v_me   text;
  v_role text;
  v_tgt  text;
  v_url  text := nullif(trim(coalesce(p_url, '')), '');
begin
  select name, role into v_me, v_role from public.members where token = p_token;
  if v_me is null then raise exception 'token tidak valid'; end if;

  select name into v_tgt from public.members where name = trim(coalesce(p_member, ''));
  if v_tgt is null then raise exception 'anggota tidak ditemukan'; end if;

  if v_role <> 'OWNER' and v_tgt <> v_me then
    raise exception 'hanya OWNER atau anggota itu sendiri yang boleh mengganti foto';
  end if;

  if v_url is not null then
    if length(v_url) > 500 then raise exception 'alamat foto terlalu panjang'; end if;
    if v_url !~ '^https://[A-Za-z0-9-]+\.supabase\.co/storage/v1/object/public/muse-files/[A-Za-z0-9._/-]+$'
       or v_url like '%..%' then
      raise exception 'alamat foto harus file publik di bucket muse-files server Supabase';
    end if;
  end if;

  update public.members set avatar_url = v_url where name = v_tgt;
  update public.members set last_seen = now() where name = v_me;
  return coalesce(v_url, '');
end $$;
revoke all on function public.set_avatar(text, text, text) from public;
grant execute on function public.set_avatar(text, text, text) to anon, authenticated;

-- ---------- 11) Realtime (opsional; aplikasi tetap jalan tanpa ini) ----------
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages') then
    execute 'alter publication supabase_realtime add table public.messages';
  end if;
end $$;

-- =====================================================================
-- Muse Talk v2.0 — GRUP KHUSUS + KOMENTAR INSTAGRAM & FACEBOOK
-- Aman dijalankan ulang (idempotent). Tidak menghapus chat, anggota, atau token.
-- Isi:
--   * Grup khusus: OWNER membuat grup berisi anggota pilihan saja.
--     Nama ruang grup = 'grup:<nomor>'. Hanya anggota grup itu (+ OWNER) yang bisa
--     melihat, membaca, mengetik, memberi reaksi, dan mengirim di grup itu.
--     Dicek di SERVER (RLS + trigger), bukan cuma di aplikasi.
--     Aplikasi/skrip mengirim token di header 'x-muse-token' supaya server tahu siapa
--     yang membaca. Tanpa header itu, pesan grup tidak terlihat sama sekali.
--   * Ruang "Muse Talk" dan ruang pribadi TIDAK berubah.
--   * Komentar: platform boleh 'yt', 'tiktok', 'ig' (Instagram), 'fb' (Facebook).
-- =====================================================================

-- ---------- 1) Tabel grup (tertutup total dari luar; lewat fungsi bertoken) ----------
create table if not exists public.grup (
  id          bigserial primary key,
  nama        text not null,
  dibuat_oleh text,
  dibuat      timestamptz not null default now()
);
create table if not exists public.grup_anggota (
  grup_id     bigint not null references public.grup(id) on delete cascade,
  member_name text not null,
  primary key (grup_id, member_name)
);
create index if not exists grup_anggota_member_idx on public.grup_anggota(member_name);
alter table public.grup enable row level security;
alter table public.grup_anggota enable row level security;
revoke all on public.grup from public, anon, authenticated;
revoke all on public.grup_anggota from public, anon, authenticated;
revoke all on sequence public.grup_id_seq from public, anon, authenticated;

-- ---------- 2) Pembantu ----------
-- Token pembaca dari header 'x-muse-token' (diisi PostgREST ke request.headers).
create or replace function public._token_header()
returns text language plpgsql stable security definer set search_path = public as $$
declare h text := current_setting('request.headers', true);
begin
  if h is null or length(h) = 0 then return null; end if;
  return nullif(h::json ->> 'x-muse-token', '');
exception when others then return null;
end $$;
revoke all on function public._token_header() from public, anon, authenticated;

-- Nomor grup dari nama ruang 'grup:<n>' (null kalau bukan ruang grup).
create or replace function public._grup_id(p_room text)
returns bigint language sql immutable set search_path = public as $$
  select case when p_room ~ '^grup:[0-9]{1,18}$' then substring(p_room from 6)::bigint end;
$$;
revoke all on function public._grup_id(text) from public;
grant execute on function public._grup_id(text) to anon, authenticated;

-- Boleh anggota bernama p_name memakai ruang p_room?  (ruang non-grup selalu boleh)
create or replace function public._anggota_boleh(p_name text, p_room text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_id bigint; v_role text;
begin
  if p_room is null or p_room not like 'grup:%' then return true; end if;
  v_id := public._grup_id(p_room);
  if v_id is null or not exists (select 1 from public.grup g where g.id = v_id) then return false; end if;
  select role into v_role from public.members where name = p_name;
  if v_role is null then return false; end if;
  if v_role = 'OWNER' then return true; end if;
  return exists (select 1 from public.grup_anggota a where a.grup_id = v_id and a.member_name = p_name);
end $$;
revoke all on function public._anggota_boleh(text, text) from public, anon, authenticated;

-- Dipakai RLS: boleh si PEMBACA (token di header) melihat ruang ini?
create or replace function public._boleh_ruang(p_room text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_name text;
begin
  if p_room is null or p_room not like 'grup:%' then return true; end if;
  select name into v_name from public.members where token = public._token_header();
  if v_name is null then return false; end if;
  return public._anggota_boleh(v_name, p_room);
end $$;
revoke all on function public._boleh_ruang(text) from public;
grant execute on function public._boleh_ruang(text) to anon, authenticated;

create or replace function public._boleh_reaksi(p_message_id bigint)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_room text;
begin
  select room into v_room from public.messages where id = p_message_id;
  if v_room is null or v_room not like 'grup:%' then return true; end if;
  return public._boleh_ruang(v_room);
end $$;
revoke all on function public._boleh_reaksi(bigint) from public;
grant execute on function public._boleh_reaksi(bigint) to anon, authenticated;

-- ---------- 3) Aturan baca (RLS) ----------
-- Semua aturan SELECT lama di tabel ini diganti satu aturan baru (ruang biasa tetap terbuka).
do $$
declare t text; p record;
begin
  foreach t in array array['messages', 'typing', 'pins', 'reactions'] loop
    if to_regclass('public.' || t) is null then continue; end if;
    for p in select policyname from pg_policies
              where schemaname = 'public' and tablename = t and cmd in ('SELECT', 'ALL') loop
      execute format('drop policy if exists %I on public.%I', p.policyname, t);
    end loop;
    execute format('alter table public.%I enable row level security', t);
    if t = 'reactions' then
      execute 'create policy "read reactions" on public.reactions for select to anon, authenticated using (public._boleh_reaksi(message_id))';
    else
      execute format('create policy %I on public.%I for select to anon, authenticated using (public._boleh_ruang(room))', 'read ' || t, t);
    end if;
  end loop;
end $$;

-- ---------- 4) Penjaga tulis (trigger) ----------
create or replace function public._jaga_ruang_grup()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.room like 'grup:%' and not public._anggota_boleh(new.member_name, new.room) then
    raise exception 'bukan anggota grup ini';
  end if;
  return new;
end $$;
revoke all on function public._jaga_ruang_grup() from public, anon, authenticated;
drop trigger if exists trg_jaga_grup on public.messages;
create trigger trg_jaga_grup before insert or update of room on public.messages
  for each row execute function public._jaga_ruang_grup();
do $$ begin
  if to_regclass('public.typing') is not null then
    execute 'drop trigger if exists trg_jaga_grup on public.typing';
    execute 'create trigger trg_jaga_grup before insert or update on public.typing for each row execute function public._jaga_ruang_grup()';
  end if;
end $$;

create or replace function public._jaga_reaksi_grup()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_room text;
begin
  select room into v_room from public.messages where id = new.message_id;
  if v_room like 'grup:%' and not public._anggota_boleh(new.member_name, v_room) then
    raise exception 'bukan anggota grup ini';
  end if;
  return new;
end $$;
revoke all on function public._jaga_reaksi_grup() from public, anon, authenticated;
do $$ begin
  if to_regclass('public.reactions') is not null then
    execute 'drop trigger if exists trg_jaga_grup on public.reactions';
    execute 'create trigger trg_jaga_grup before insert on public.reactions for each row execute function public._jaga_reaksi_grup()';
  end if;
end $$;

-- Nama anggota tidak boleh diawali 'grup:' (supaya tidak tertukar dengan ruang grup).
create or replace function public._jaga_nama_anggota()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if lower(new.name) like 'grup:%' then raise exception 'nama anggota tidak boleh diawali "grup:"'; end if;
  return new;
end $$;
revoke all on function public._jaga_nama_anggota() from public, anon, authenticated;
drop trigger if exists trg_jaga_nama on public.members;
create trigger trg_jaga_nama before insert or update of name on public.members
  for each row execute function public._jaga_nama_anggota();

-- Anggota dihapus -> keluar dari semua grup.
create or replace function public._keluar_grup_saat_hapus()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  delete from public.grup_anggota where member_name = old.name;
  return old;
end $$;
revoke all on function public._keluar_grup_saat_hapus() from public, anon, authenticated;
drop trigger if exists trg_keluar_grup on public.members;
create trigger trg_keluar_grup after delete on public.members
  for each row execute function public._keluar_grup_saat_hapus();

-- ---------- 5) Fungsi grup ----------
create or replace function public._grup_owner(p_token text)
returns text language plpgsql security definer set search_path = public as $$
declare v_name text; v_role text;
begin
  select name, role into v_name, v_role from public.members where token = p_token;
  if v_name is null then raise exception 'token tidak valid'; end if;
  if v_role <> 'OWNER' then raise exception 'hanya OWNER yang bisa mengatur grup'; end if;
  update public.members set last_seen = now() where name = v_name;
  return v_name;
end $$;
revoke all on function public._grup_owner(text) from public, anon, authenticated;

create or replace function public._grup_cek_nama(p_nama text, p_kecuali bigint)
returns text language plpgsql security definer set search_path = public as $$
declare v text := trim(regexp_replace(coalesce(p_nama, ''), '\s+', ' ', 'g'));
begin
  if length(v) = 0 or length(v) > 40 then raise exception 'nama grup harus 1-40 huruf'; end if;
  if lower(v) = 'muse talk' or lower(v) like 'grup:%' then raise exception 'nama grup itu tidak boleh dipakai'; end if;
  if exists (select 1 from public.members m where lower(m.name) = lower(v)) then
    raise exception 'nama grup sama dengan nama anggota, pakai nama lain';
  end if;
  if exists (select 1 from public.grup g where lower(g.nama) = lower(v) and g.id is distinct from p_kecuali) then
    raise exception 'sudah ada grup dengan nama itu';
  end if;
  return v;
end $$;
revoke all on function public._grup_cek_nama(text, bigint) from public, anon, authenticated;

-- Isi anggota grup persis seperti daftar (nama anggota non-OWNER yang ada; OWNER otomatis ikut).
create or replace function public._grup_isi(p_id bigint, p_anggota text[])
returns void language plpgsql security definer set search_path = public as $$
declare v text; v_role text; v_n int := 0;
begin
  if p_anggota is null then return; end if;
  if coalesce(array_length(p_anggota, 1), 0) > 100 then raise exception 'anggota terlalu banyak'; end if;
  delete from public.grup_anggota where grup_id = p_id;
  foreach v in array p_anggota loop
    v := trim(coalesce(v, ''));
    if v = '' then continue; end if;
    select role into v_role from public.members where name = v;
    if v_role is null then raise exception 'anggota "%" tidak ditemukan', v; end if;
    if v_role = 'OWNER' then continue; end if;
    insert into public.grup_anggota(grup_id, member_name) values (p_id, v) on conflict do nothing;
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'pilih minimal 1 anggota'; end if;
end $$;
revoke all on function public._grup_isi(bigint, text[]) from public, anon, authenticated;

-- Daftar grup yang boleh dilihat pemilik token (OWNER: semua grup).
create or replace function public.grup_daftar(p_token text)
returns table (id bigint, room text, nama text, anggota text[], dibuat timestamptz)
language plpgsql security definer set search_path = public as $$
declare v_name text; v_role text;
begin
  select m.name, m.role into v_name, v_role from public.members m where m.token = p_token;
  if v_name is null then raise exception 'token tidak valid'; end if;
  return query
    select g.id, 'grup:' || g.id, g.nama,
           coalesce((select array_agg(a.member_name order by a.member_name)
                       from public.grup_anggota a join public.members x on x.name = a.member_name
                      where a.grup_id = g.id), '{}'::text[]),
           g.dibuat
      from public.grup g
     where v_role = 'OWNER'
        or exists (select 1 from public.grup_anggota a where a.grup_id = g.id and a.member_name = v_name)
     order by g.nama;
end $$;
revoke all on function public.grup_daftar(text) from public;
grant execute on function public.grup_daftar(text) to anon, authenticated;

create or replace function public.grup_buat(p_token text, p_nama text, p_anggota text[])
returns json language plpgsql security definer set search_path = public as $$
declare v_owner text; v_nama text; v_id bigint;
begin
  v_owner := public._grup_owner(p_token);
  if (select count(*) from public.grup) >= 50 then raise exception 'maksimal 50 grup'; end if;
  v_nama := public._grup_cek_nama(p_nama, null);
  if p_anggota is null then raise exception 'pilih minimal 1 anggota'; end if;
  insert into public.grup(nama, dibuat_oleh) values (v_nama, v_owner) returning id into v_id;
  perform public._grup_isi(v_id, p_anggota);
  return json_build_object('id', v_id, 'room', 'grup:' || v_id, 'nama', v_nama);
end $$;
revoke all on function public.grup_buat(text, text, text[]) from public;
grant execute on function public.grup_buat(text, text, text[]) to anon, authenticated;

-- Ubah nama dan/atau anggota (null = tidak diubah).
create or replace function public.grup_ubah(p_token text, p_id bigint, p_nama text default null, p_anggota text[] default null)
returns json language plpgsql security definer set search_path = public as $$
declare v_nama text;
begin
  perform public._grup_owner(p_token);
  if not exists (select 1 from public.grup where id = p_id) then raise exception 'grup tidak ditemukan'; end if;
  if p_nama is not null then
    v_nama := public._grup_cek_nama(p_nama, p_id);
    update public.grup set nama = v_nama where id = p_id;
  end if;
  if p_anggota is not null then
    perform public._grup_isi(p_id, p_anggota);
    delete from public.typing t where t.room = 'grup:' || p_id
      and not public._anggota_boleh(t.member_name, t.room);
  end if;
  select nama into v_nama from public.grup where id = p_id;
  return json_build_object('id', p_id, 'room', 'grup:' || p_id, 'nama', v_nama);
end $$;
revoke all on function public.grup_ubah(text, bigint, text, text[]) from public;
grant execute on function public.grup_ubah(text, bigint, text, text[]) to anon, authenticated;

-- Hapus grup beserta semua pesannya.
create or replace function public.grup_hapus(p_token text, p_id bigint)
returns text language plpgsql security definer set search_path = public as $$
declare v_room text := 'grup:' || p_id;
begin
  perform public._grup_owner(p_token);
  if not exists (select 1 from public.grup where id = p_id) then return 'tidak ada'; end if;
  delete from public.messages where room = v_room;
  if to_regclass('public.typing') is not null then execute 'delete from public.typing where room = $1' using v_room; end if;
  if to_regclass('public.pins') is not null then execute 'delete from public.pins where room = $1' using v_room; end if;
  delete from public.grup where id = p_id;
  return 'dihapus';
end $$;
revoke all on function public.grup_hapus(text, bigint) from public;
grant execute on function public.grup_hapus(text, bigint) to anon, authenticated;

-- ---------- 6) Komentar Instagram & Facebook ----------
do $$
declare c record; f record; d text;
begin
  if to_regclass('public.komentar') is null then return; end if;
  for c in select conname from pg_constraint
            where conrelid = 'public.komentar'::regclass and contype = 'c'
              and pg_get_constraintdef(oid) like '%platform%' loop
    execute format('alter table public.komentar drop constraint %I', c.conname);
  end loop;
  alter table public.komentar add constraint komentar_platform_check
    check (platform in ('yt', 'tiktok', 'ig', 'fb'));
  -- fungsi upsert_komentar: perluas pengecekan platform tanpa mengubah bagian lain
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'upsert_komentar' loop
    d := pg_get_functiondef(f.oid);
    if position('''ig''' in d) = 0 then
      d := replace(d, 'not in (''yt'', ''tiktok'')', 'not in (''yt'', ''tiktok'', ''ig'', ''fb'')');
      d := replace(d, 'platform harus yt/tiktok', 'platform harus yt/tiktok/ig/fb');
      execute d;
    end if;
    if position('''ig''' in pg_get_functiondef(f.oid)) = 0 then
      raise warning 'upsert_komentar belum menerima ig/fb (format fungsi berbeda) - laporkan ke pembuat';
    end if;
  end loop;
end $$;


notify pgrst, 'reload schema';

-- =====================================================================
-- LANGKAH TERAKHIR: ganti NAMA_KAMU (namamu) dan NAMA_MUSE (nama Muse pertamamu),
-- lalu Run. Hasilnya 2 baris: kode pasang untuk kamu dan untuk Muse-mu.
-- Kode berlaku 24 jam dan cuma bisa dipakai sekali. Kalau hilang/kedaluwarsa,
-- jalankan baris ini lagi untuk dapat kode baru.
-- =====================================================================
select * from public.mulai_muse_talk('NAMA_KAMU', 'NAMA_MUSE');
