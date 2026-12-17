-- PRELOVED MARKET — migration laporan, blokir, persetujuan syarat, hapus akun
-- Jalankan sekali di Supabase Dashboard > SQL Editor > New query > Run.
-- Idempoten: aman dijalankan ulang. Tidak ada service-role key di sini.
-- Prasyarat: schema.sql + migration-pengiriman.sql + migration-pembayaran.sql
-- + migration-stok.sql + migration-barang-terjual.sql sudah dijalankan.
--
-- Isi:
-- 1. Persetujuan Syarat Penggunaan tercatat di profil (terms_accepted_at).
-- 2. Tabel reports: pengguna masuk bisa melapor; hanya pelapor + admin
--    yang bisa membaca; hanya admin yang mengubah status laporan.
-- 3. Tabel blocks: blokir ditegakkan database — pengguna yang diblokir
--    tidak bisa membuka chat, mengirim pesan, atau membuat penawaran
--    ke pemblokir (policy + trigger, bukan hanya tampilan).
-- 4. delete_my_account(): pengguna menghapus akunnya sendiri tanpa
--    service-role di frontend. Data pribadi dihapus/dianonimkan;
--    catatan transaksi selesai yang wajib disimpan untuk pihak lain
--    dan buku komisi dipertahankan tanpa nama/alamat/rekening.

-- ============================================================
-- 1. Persetujuan syarat di profil
-- ============================================================

alter table public.profiles
  add column if not exists terms_accepted_at timestamptz,
  add column if not exists terms_version text not null default '';

-- Profil otomatis saat mendaftar ikut mencatat persetujuan dari metadata
-- pendaftaran (checkbox wajib di formulir daftar).
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, display_name, terms_accepted_at, terms_version)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'display_name', split_part(new.email, '@', 1)),
    case
      when coalesce(new.raw_user_meta_data ->> 'terms_accepted', '') = 'true'
        then now()
      else null
    end,
    coalesce(new.raw_user_meta_data ->> 'terms_version', '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

-- Pengguna lama mencatat persetujuan lewat RPC ini; waktunya dari server,
-- klien tidak bisa mengarang tanggal persetujuan.
create or replace function public.accept_terms(p_version text)
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  v_at timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Harus masuk dulu.';
  end if;
  update public.profiles
  set terms_accepted_at = coalesce(terms_accepted_at, now()),
      terms_version = left(coalesce(nullif(btrim(p_version), ''), terms_version), 40)
  where id = auth.uid()
  returning terms_accepted_at into v_at;
  if v_at is null then
    raise exception 'Profil tidak ditemukan.';
  end if;
  return v_at;
end;
$$;
revoke all on function public.accept_terms(text) from public, anon;
grant execute on function public.accept_terms(text) to authenticated;

-- ============================================================
-- 2. Laporan barang / pengguna
-- ============================================================

create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid references public.profiles(id) on delete set null,
  reported_user_id uuid references public.profiles(id) on delete set null,
  listing_id uuid references public.listings(id) on delete set null,
  reason text not null check (reason in (
    'penipuan', 'barang_ilegal', 'keterangan_tidak_jujur',
    'pelecehan', 'spam', 'lainnya'
  )),
  note text not null default '' check (char_length(note) <= 1000),
  status text not null default 'baru'
    check (status in ('baru', 'ditinjau', 'selesai', 'ditolak')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (reported_user_id is not null or listing_id is not null),
  check (reporter_id is distinct from reported_user_id)
);

create index if not exists reports_status_created_idx
  on public.reports (status, created_at desc);
create index if not exists reports_reporter_idx on public.reports (reporter_id);
create index if not exists reports_listing_idx on public.reports (listing_id);

drop trigger if exists reports_touch_updated_at on public.reports;
create trigger reports_touch_updated_at
before update on public.reports
for each row execute function public.touch_updated_at();

revoke all on public.reports from anon, authenticated;
grant select on public.reports to authenticated;
grant insert (reporter_id, reported_user_id, listing_id, reason, note)
  on public.reports to authenticated;
-- Hanya status yang boleh diubah, dan RLS di bawah membatasi ke admin.
grant update (status) on public.reports to authenticated;

alter table public.reports enable row level security;

drop policy if exists "laporan dibuat pengguna masuk" on public.reports;
create policy "laporan dibuat pengguna masuk"
on public.reports for insert
with check (
  reporter_id = auth.uid()
  and status = 'baru'
);

drop policy if exists "laporan dibaca pelapor admin" on public.reports;
create policy "laporan dibaca pelapor admin"
on public.reports for select
using (reporter_id = auth.uid() or public.is_admin());

drop policy if exists "laporan diubah admin" on public.reports;
create policy "laporan diubah admin"
on public.reports for update
using (public.is_admin())
with check (public.is_admin());

-- ============================================================
-- 3. Blokir pengguna
-- ============================================================

create table if not exists public.blocks (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);

create index if not exists blocks_blocked_idx on public.blocks (blocked_id);

revoke all on public.blocks from anon, authenticated;
grant select, insert, delete on public.blocks to authenticated;

alter table public.blocks enable row level security;

-- Daftar blokir hanya terlihat pemiliknya. Orang yang diblokir tidak
-- bisa membaca baris blokir tentang dirinya dari tabel ini.
drop policy if exists "blokir milik sendiri" on public.blocks;
create policy "blokir milik sendiri"
on public.blocks for all
using (blocker_id = auth.uid())
with check (blocker_id = auth.uid() and blocked_id <> auth.uid());

-- Pemeriksaan blokir untuk policy chat/pesan/penawaran. SECURITY DEFINER
-- karena baris blokir milik penerima tidak terbaca pengirim lewat RLS.
-- Hanya menjawab untuk diri sendiri (atau admin) agar tidak jadi alat
-- mengintip daftar blokir orang lain.
create or replace function public.is_blocked_by(p_blocker uuid, p_blocked uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select (auth.uid() = p_blocked or public.is_admin())
     and exists (
       select 1 from public.blocks
       where blocker_id = p_blocker and blocked_id = p_blocked
     );
$$;
revoke all on function public.is_blocked_by(uuid, uuid) from public, anon;
grant execute on function public.is_blocked_by(uuid, uuid) to authenticated;

-- Chat baru tidak bisa dibuka ke penjual yang memblokir pembeli.
drop policy if exists "pembeli membuka chat" on public.conversations;
create policy "pembeli membuka chat"
on public.conversations for insert
with check (
  buyer_id = auth.uid()
  and buyer_id <> seller_id
  and not public.is_blocked_by(seller_id, buyer_id)
  and exists (
    select 1 from public.listings
    where id = listing_id and seller_id = conversations.seller_id and status = 'active'
  )
);

-- Pesan hanya dari peserta, dan tidak ke orang yang memblokir pengirim.
drop policy if exists "peserta mengirim pesan" on public.messages;
create policy "peserta mengirim pesan"
on public.messages for insert
with check (
  sender_id = auth.uid()
  and exists (
    select 1 from public.conversations c
    where c.id = conversation_id
      and (c.buyer_id = auth.uid() or c.seller_id = auth.uid())
      and not public.is_blocked_by(
        case when c.buyer_id = auth.uid() then c.seller_id else c.buyer_id end,
        auth.uid()
      )
  )
);

-- Penawaran juga berhenti bila penjual memblokir pembeli.
drop policy if exists "pembeli membuat penawaran" on public.offers;
create policy "pembeli membuat penawaran"
on public.offers for insert
with check (
  buyer_id = auth.uid()
  and status = 'pending'
  and exists (
    select 1 from public.conversations c
    where c.id = conversation_id and c.buyer_id = auth.uid()
      and not public.is_blocked_by(c.seller_id, auth.uid())
  )
);

-- Pesan yang ditolak blokir memberi alasan yang jelas, bukan error RLS mentah.
create or replace function public.reject_message_if_blocked()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_recipient uuid;
begin
  select case when c.buyer_id = new.sender_id then c.seller_id else c.buyer_id end
  into v_recipient
  from public.conversations c
  where c.id = new.conversation_id;

  if v_recipient is not null and exists (
    select 1 from public.blocks
    where blocker_id = v_recipient and blocked_id = new.sender_id
  ) then
    raise exception 'Pesan tidak bisa dikirim. Pengguna ini tidak menerima pesan darimu.';
  end if;
  return new;
end;
$$;

drop trigger if exists messages_reject_if_blocked on public.messages;
create trigger messages_reject_if_blocked
before insert on public.messages
for each row execute function public.reject_message_if_blocked();

-- ============================================================
-- 4. Hapus akun sendiri
-- ============================================================

-- Catatan transaksi yang sudah selesai dipertahankan untuk pihak lain
-- dan buku komisi, tetapi tanpa menahan akun: relasi ke profil yang
-- dihapus menjadi null.
alter table public.orders alter column buyer_id drop not null;
alter table public.orders alter column seller_id drop not null;
alter table public.orders drop constraint if exists orders_buyer_id_fkey;
alter table public.orders add constraint orders_buyer_id_fkey
  foreign key (buyer_id) references public.profiles(id) on delete set null;
alter table public.orders drop constraint if exists orders_seller_id_fkey;
alter table public.orders add constraint orders_seller_id_fkey
  foreign key (seller_id) references public.profiles(id) on delete set null;
alter table public.orders drop constraint if exists orders_payment_confirmed_by_fkey;
alter table public.orders add constraint orders_payment_confirmed_by_fkey
  foreign key (payment_confirmed_by) references public.profiles(id) on delete set null;
alter table public.orders drop constraint if exists orders_payout_paid_by_fkey;
alter table public.orders add constraint orders_payout_paid_by_fkey
  foreign key (payout_paid_by) references public.profiles(id) on delete set null;

alter table public.listings alter column seller_id drop not null;
alter table public.listings drop constraint if exists listings_seller_id_fkey;
alter table public.listings add constraint listings_seller_id_fkey
  foreign key (seller_id) references public.profiles(id) on delete set null;

-- Trigger moderasi: admin, atau pemilik yang sedang menghapus akunnya
-- sendiri lewat delete_my_account() (ditandai set_config di fungsi itu).
create or replace function public.protect_listing_moderation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status = 'hidden'
     and old.status is distinct from 'hidden'
     and auth.uid() is not null
     and coalesce(auth.role(), '') <> 'service_role'
     and not public.is_admin()
     and not (
       coalesce(current_setting('preloved.deleting_account', true), '') = 'on'
       and old.seller_id = auth.uid()
     ) then
    raise exception 'Hanya admin yang boleh menyembunyikan listing.';
  end if;
  return new;
end;
$$;

drop trigger if exists listings_protect_moderation on public.listings;
create trigger listings_protect_moderation
before update on public.listings
for each row execute function public.protect_listing_moderation();

create or replace function public.delete_my_account()
returns boolean
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Harus masuk dulu untuk menghapus akun.';
  end if;

  if exists (select 1 from public.profiles where id = v_uid and role = 'admin') then
    raise exception 'Akun admin tidak bisa dihapus sendiri. Tetapkan admin pengganti dulu lewat SQL Editor.';
  end if;

  -- Pesanan yang belum tuntas menahan penghapusan agar uang/barang
  -- pihak lain tidak menggantung.
  if exists (
    select 1 from public.orders
    where (buyer_id = v_uid or seller_id = v_uid)
      and payment_status not in ('cancelled', 'refunded')
      and not (shipping_status = 'diterima' and payout_status = 'paid')
  ) then
    raise exception 'Akun belum bisa dihapus karena masih ada pesanan yang belum selesai. Selesaikan atau batalkan pesanan itu dulu, atau hubungi admin.';
  end if;

  -- Izinkan penyembunyian listing sendiri khusus di dalam fungsi ini
  -- (trigger moderasi biasanya hanya mengizinkan admin).
  perform set_config('preloved.deleting_account', 'on', true);

  -- Foto listing milik pengguna di storage.
  delete from storage.objects
  where bucket_id = 'listing-photos'
    and (storage.foldername(name))[1] = v_uid::text;

  -- Listing tanpa catatan pesanan dihapus. Listing yang pernah dipesan
  -- disembunyikan dan dikosongkan isinya; judulnya tinggal di catatan
  -- transaksi pihak lain.
  update public.listings
  set status = 'hidden', description = '', photo_urls = '{}',
      condition_description = 'Akun penjual sudah dihapus.',
      defects = 'Akun dihapus', completeness = 'Akun dihapus'
  where seller_id = v_uid
    and exists (select 1 from public.orders o where o.listing_id = listings.id);

  delete from public.listings
  where seller_id = v_uid
    and not exists (select 1 from public.orders o where o.listing_id = listings.id);

  -- Alamat tujuan pada pesanan selesai dianonimkan.
  update public.orders
  set recipient_name = '', recipient_phone = '', destination_address = '',
      destination_city = '', destination_district = '', postal_code = '',
      delivery_note = '', payment_proof_note = ''
  where buyer_id = v_uid;

  -- Menghapus auth user meng-cascade profil, favorit, chat, pesan,
  -- penawaran, rekening pencairan, alamat asal privat, dan blokir.
  -- Laporan tentang pengguna ini tetap ada untuk admin tanpa identitasnya.
  delete from auth.users where id = v_uid;

  return true;
end;
$$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- Muat ulang cache skema PostgREST agar tabel/fungsi terbaru terbaca API.
notify pgrst, 'reload schema';
