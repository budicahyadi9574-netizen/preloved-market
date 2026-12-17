-- PRELOVED MARKET — migrasi notifikasi dalam aplikasi
-- Jalankan di Supabase Dashboard > SQL Editor > New query > Run.
-- Idempoten: aman dijalankan ulang.
--
-- Isi:
-- 1. Tabel public.notifications. Pengguna hanya bisa membaca dan
--    menandai notifikasinya sendiri (RLS). Klien TIDAK bisa insert
--    notifikasi bebas; baris hanya dibuat trigger SECURITY DEFINER.
-- 2. Trigger listing diterbitkan (status menjadi 'active')
--    -> notifikasi ke semua admin (kecuali bila admin itu penjualnya).
-- 3. Trigger pesanan baru -> notifikasi ke semua admin dan ke penjual.
-- 4. Trigger pembeli menandai sudah transfer
--    (payment_status menjadi 'menunggu_konfirmasi_admin')
--    -> notifikasi ke admin agar segera memeriksa mutasi.
-- 5. Trigger pembayaran terkonfirmasi admin
--    (payment_status menjadi 'terkonfirmasi'/'manual_confirmed')
--    -> notifikasi ke penjual DAN pembeli.
-- Anti-duplikat: kolom dedupe_key unik per pengguna; update berulang
-- yang tidak mengubah status tidak membuat notifikasi baru.

create extension if not exists pgcrypto;

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  type text not null check (type in (
    'listing_published',
    'order_new',
    'payment_pending_admin',
    'payment_confirmed'
  )),
  title text not null,
  body text not null default '',
  link text not null default '',
  listing_id uuid references public.listings(id) on delete set null,
  order_id uuid references public.orders(id) on delete set null,
  dedupe_key text,
  is_read boolean not null default false,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists notifications_user_created_idx
  on public.notifications (user_id, created_at desc);
create index if not exists notifications_user_unread_idx
  on public.notifications (user_id) where is_read = false;
create unique index if not exists notifications_user_dedupe_idx
  on public.notifications (user_id, dedupe_key)
  where dedupe_key is not null;

alter table public.notifications enable row level security;

-- Hak akses kolom: klien hanya membaca dan mengubah status baca
-- notifikasinya sendiri. Tidak ada hak insert/delete untuk klien.
revoke all on public.notifications from anon, authenticated;
grant select on public.notifications to authenticated;
grant update (is_read, read_at) on public.notifications to authenticated;

drop policy if exists "notifikasi dibaca pemilik" on public.notifications;
create policy "notifikasi dibaca pemilik"
  on public.notifications for select to authenticated
  using (user_id = auth.uid());

drop policy if exists "notifikasi ditandai pemilik" on public.notifications;
create policy "notifikasi ditandai pemilik"
  on public.notifications for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- ============================================================
-- Fungsi pembantu (hanya dipanggil trigger, bukan klien)
-- ============================================================

create or replace function public.format_rupiah(p_amount bigint)
returns text
language sql
immutable
set search_path = public
as $$
  select 'Rp' || replace(to_char(coalesce(p_amount, 0), 'FM999G999G999G999'), ',', '.');
$$;

-- 1. Listing baru diterbitkan -> semua admin (selain penjualnya sendiri)
create or replace function public.notify_admins_listing_published()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_seller_name text;
begin
  if new.status <> 'active' then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.status = 'active' then
    return new;
  end if;

  select coalesce(nullif(btrim(display_name), ''), 'Penjual')
    into v_seller_name
    from public.profiles where id = new.seller_id;

  insert into public.notifications
    (user_id, type, title, body, link, listing_id, dedupe_key)
  select
    p.id,
    'listing_published',
    'Barang baru dijual',
    coalesce(v_seller_name, 'Penjual') || ' menjual "' || new.title
      || '" seharga ' || public.format_rupiah(new.price) || '.',
    '#/barang/' || new.id::text,
    new.id,
    'listing:' || new.id::text || ':published'
  from public.profiles p
  where p.role = 'admin'
    and p.id <> new.seller_id
  on conflict (user_id, dedupe_key) where dedupe_key is not null
  do nothing;

  return new;
end;
$$;

drop trigger if exists listings_notify_admins_published on public.listings;
create trigger listings_notify_admins_published
  after insert or update of status on public.listings
  for each row execute function public.notify_admins_listing_published();

-- 2. Pesanan baru -> semua admin + penjual
create or replace function public.notify_order_created()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_title text;
  v_buyer_name text;
  v_total bigint;
begin
  select title into v_title from public.listings where id = new.listing_id;
  select coalesce(nullif(btrim(display_name), ''), 'Pembeli')
    into v_buyer_name
    from public.profiles where id = new.buyer_id;
  v_total := coalesce(new.item_price, 0)
    + coalesce(new.shipping_amount, 0)
    + coalesce(new.packaging_fee, 0);

  -- Ke admin (kecuali admin yang menjadi pembeli/penjual pesanan ini)
  insert into public.notifications
    (user_id, type, title, body, link, listing_id, order_id, dedupe_key)
  select
    p.id,
    'order_new',
    'Pesanan baru masuk',
    coalesce(v_buyer_name, 'Pembeli') || ' memesan "'
      || coalesce(v_title, 'barang') || '" total '
      || public.format_rupiah(v_total)
      || '. Menunggu transfer pembeli.',
    '#/admin',
    new.listing_id,
    new.id,
    'order:' || new.id::text || ':created:admin'
  from public.profiles p
  where p.role = 'admin'
    and p.id <> new.buyer_id
    and p.id <> new.seller_id
  on conflict (user_id, dedupe_key) where dedupe_key is not null
  do nothing;

  -- Ke penjual
  insert into public.notifications
    (user_id, type, title, body, link, listing_id, order_id, dedupe_key)
  values (
    new.seller_id,
    'order_new',
    'Pesanan baru untuk barangmu',
    coalesce(v_buyer_name, 'Pembeli') || ' memesan "'
      || coalesce(v_title, 'barangmu') || '" total '
      || public.format_rupiah(v_total)
      || '. Jangan kirim dulu sebelum pembayaran terkonfirmasi admin.',
    '#/pesanan',
    new.listing_id,
    new.id,
    'order:' || new.id::text || ':created:seller'
  )
  on conflict (user_id, dedupe_key) where dedupe_key is not null
  do nothing;

  return new;
end;
$$;

drop trigger if exists orders_notify_created on public.orders;
create trigger orders_notify_created
  after insert on public.orders
  for each row execute function public.notify_order_created();

-- 3+4. Perubahan payment_status:
--   -> 'menunggu_konfirmasi_admin' : admin diminta memeriksa mutasi
--   -> 'terkonfirmasi'/'manual_confirmed' : penjual + pembeli diberi tahu
create or replace function public.notify_order_payment_status()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_title text;
begin
  if new.payment_status is not distinct from old.payment_status then
    return new;
  end if;

  select title into v_title from public.listings where id = new.listing_id;

  if new.payment_status = 'menunggu_konfirmasi_admin'
     and old.payment_status in ('menunggu_transfer', 'manual_pending') then
    insert into public.notifications
      (user_id, type, title, body, link, listing_id, order_id, dedupe_key)
    select
      p.id,
      'payment_pending_admin',
      'Pembeli mengaku sudah transfer',
      'Pesanan "' || coalesce(v_title, 'barang')
        || '" menunggu konfirmasimu. Periksa mutasi rekening pemilik, '
        || 'lalu konfirmasi di Panel Admin.',
      '#/admin',
      new.listing_id,
      new.id,
      'order:' || new.id::text || ':payment_pending_admin'
    from public.profiles p
    where p.role = 'admin'
      and p.id <> new.buyer_id
      and p.id <> new.seller_id
    on conflict (user_id, dedupe_key) where dedupe_key is not null
    do nothing;
  end if;

  if new.payment_status in ('terkonfirmasi', 'manual_confirmed')
     and old.payment_status not in ('terkonfirmasi', 'manual_confirmed') then
    -- Ke penjual
    insert into public.notifications
      (user_id, type, title, body, link, listing_id, order_id, dedupe_key)
    values (
      new.seller_id,
      'payment_confirmed',
      'Pembayaran terkonfirmasi admin',
      'Jual-beli "' || coalesce(v_title, 'barangmu')
        || '" sudah terkonfirmasi. Bagianmu '
        || public.format_rupiah(
             coalesce(new.seller_amount, 0)
             + coalesce(new.shipping_amount, 0)
             + coalesce(new.packaging_fee, 0))
        || ' diteruskan admin. Silakan kemas dan kirim barangnya.',
      '#/pesanan',
      new.listing_id,
      new.id,
      'order:' || new.id::text || ':payment_confirmed:seller'
    )
    on conflict (user_id, dedupe_key) where dedupe_key is not null
    do nothing;

    -- Ke pembeli
    insert into public.notifications
      (user_id, type, title, body, link, listing_id, order_id, dedupe_key)
    values (
      new.buyer_id,
      'payment_confirmed',
      'Pembayaranmu terkonfirmasi admin',
      'Jual-beli "' || coalesce(v_title, 'barang')
        || '" sudah terkonfirmasi. Penjual akan mengemas dan '
        || 'mengirim barangnya.',
      '#/pesanan',
      new.listing_id,
      new.id,
      'order:' || new.id::text || ':payment_confirmed:buyer'
    )
    on conflict (user_id, dedupe_key) where dedupe_key is not null
    do nothing;
  end if;

  return new;
end;
$$;

drop trigger if exists orders_notify_payment_status on public.orders;
create trigger orders_notify_payment_status
  after update of payment_status on public.orders
  for each row execute function public.notify_order_payment_status();

-- Fungsi trigger tidak boleh dipanggil langsung oleh klien.
revoke all on function public.notify_admins_listing_published() from public, anon, authenticated;
revoke all on function public.notify_order_created() from public, anon, authenticated;
revoke all on function public.notify_order_payment_status() from public, anon, authenticated;
revoke all on function public.format_rupiah(bigint) from public, anon, authenticated;
