-- PRELOVED MARKET — skema Supabase
-- Jalankan seluruh file ini di Supabase Dashboard > SQL Editor > New query > Run.
-- Aman dijalankan ulang sebisa mungkin (idempoten). Tidak ada service-role key di sini.

create extension if not exists pgcrypto;

-- ============================================================
-- Tabel
-- ============================================================

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  phone text not null default '',
  city text not null default 'Serang',
  role text not null default 'user' check (role in ('user', 'admin')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.profiles(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 3 and 120),
  description text not null default '',
  category text not null check (category in (
    'Fashion', 'Elektronik', 'Rumah Tangga', 'Anak & Bayi',
    'Hobi & Olahraga', 'Kendaraan & Aksesori', 'Lainnya'
  )),
  price bigint not null check (price > 0),
  city text not null default 'Serang',
  status text not null default 'active'
    check (status in ('draft', 'active', 'sold', 'hidden')),
  -- Keadaan barang wajib: database menolak listing tanpa isian ini.
  condition_label text not null check (condition_label in (
    'Baru belum dipakai', 'Seperti baru', 'Bekas sangat baik',
    'Bekas baik', 'Bekas ada minus jelas'
  )),
  usage_duration text not null check (char_length(btrim(usage_duration)) >= 2),
  condition_description text not null check (char_length(btrim(condition_description)) >= 10),
  defects text not null check (char_length(btrim(defects)) >= 2),
  completeness text not null check (char_length(btrim(completeness)) >= 2),
  honesty_statement boolean not null check (honesty_statement = true),
  photo_urls text[] not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.favorites (
  user_id uuid not null references public.profiles(id) on delete cascade,
  listing_id uuid not null references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  buyer_id uuid not null references public.profiles(id) on delete cascade,
  seller_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  check (buyer_id <> seller_id),
  unique (listing_id, buyer_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);

create table if not exists public.offers (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  buyer_id uuid not null references public.profiles(id) on delete cascade,
  amount bigint not null check (amount > 0),
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'rejected', 'withdrawn')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete restrict,
  buyer_id uuid not null references public.profiles(id) on delete restrict,
  seller_id uuid not null references public.profiles(id) on delete restrict,
  -- Diisi trigger server-side. Klien tidak boleh menentukan angka ini.
  item_price bigint not null default 0 check (item_price >= 0),
  commission_amount bigint not null default 0 check (commission_amount >= 0),
  seller_amount bigint not null default 0 check (seller_amount >= 0),
  shipping_amount bigint not null default 0 check (shipping_amount >= 0),
  status text not null default 'menunggu_konfirmasi_manual'
    check (status in (
      'menunggu_konfirmasi_manual', 'dibayar_manual', 'selesai',
      'dibatalkan', 'refund'
    )),
  payment_status text not null default 'manual_pending'
    check (payment_status in ('manual_pending', 'manual_confirmed', 'cancelled', 'refunded')),
  payout_status text not null default 'pending'
    check (payout_status in ('pending', 'paid', 'cancelled', 'reversed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (buyer_id <> seller_id)
);

create table if not exists public.commission_ledger (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  entry_type text not null check (entry_type in ('accrual', 'reversal')),
  amount bigint not null,
  note text not null default '',
  created_at timestamptz not null default now(),
  unique (order_id, entry_type)
);

create index if not exists listings_status_created_idx
  on public.listings (status, created_at desc);
create index if not exists listings_seller_idx on public.listings (seller_id);
create index if not exists listings_category_idx on public.listings (category);
create index if not exists messages_conversation_created_idx
  on public.messages (conversation_id, created_at);
create index if not exists orders_buyer_idx on public.orders (buyer_id, created_at desc);
create index if not exists orders_seller_idx on public.orders (seller_id, created_at desc);

-- ============================================================
-- Fungsi bantu dan trigger
-- ============================================================

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;

create or replace function public.touch_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists profiles_touch_updated_at on public.profiles;
create trigger profiles_touch_updated_at
before update on public.profiles
for each row execute function public.touch_updated_at();

drop trigger if exists listings_touch_updated_at on public.listings;
create trigger listings_touch_updated_at
before update on public.listings
for each row execute function public.touch_updated_at();

drop trigger if exists offers_touch_updated_at on public.offers;
create trigger offers_touch_updated_at
before update on public.offers
for each row execute function public.touch_updated_at();

drop trigger if exists orders_touch_updated_at on public.orders;
create trigger orders_touch_updated_at
before update on public.orders
for each row execute function public.touch_updated_at();

-- Profil otomatis saat pengguna mendaftar.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'display_name', split_part(new.email, '@', 1))
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

-- Pengguna biasa tidak boleh mengangkat dirinya menjadi admin lewat update profil.
create or replace function public.protect_profile_role()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.role is distinct from old.role
     and auth.uid() is not null
     and coalesce(auth.role(), '') <> 'service_role'
     and not public.is_admin() then
    raise exception 'Role hanya boleh diubah admin atau lewat SQL Editor.';
  end if;
  return new;
end;
$$;

drop trigger if exists profiles_protect_role on public.profiles;
create trigger profiles_protect_role
before update on public.profiles
for each row execute function public.protect_profile_role();

-- Status hidden hanya untuk moderasi admin.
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
     and not public.is_admin() then
    raise exception 'Hanya admin yang boleh menyembunyikan listing.';
  end if;
  return new;
end;
$$;

drop trigger if exists listings_protect_moderation on public.listings;
create trigger listings_protect_moderation
before update on public.listings
for each row execute function public.protect_listing_moderation();

-- Komisi selalu dihitung database: 10% harga barang, penjual 90%, ongkir tidak dipotong.
-- Pesanan langsung dari klien memakai harga listing. Harga penawaran yang diterima
-- hanya masuk lewat fungsi accept_offer() yang memvalidasi penjual.
create or replace function public.prepare_order_amounts()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_listing public.listings%rowtype;
begin
  select * into v_listing
  from public.listings
  where id = new.listing_id;

  if not found then
    raise exception 'Listing tidak ditemukan.';
  end if;

  if v_listing.status <> 'active' then
    raise exception 'Listing tidak aktif.';
  end if;

  new.seller_id = v_listing.seller_id;

  if new.buyer_id = new.seller_id then
    raise exception 'Penjual tidak boleh membeli barangnya sendiri.';
  end if;

  if coalesce(new.item_price, 0) <= 0 then
    new.item_price = v_listing.price;
  end if;

  new.commission_amount = round(new.item_price * 0.10)::bigint;
  new.seller_amount = new.item_price - new.commission_amount;
  new.shipping_amount = coalesce(new.shipping_amount, 0);
  return new;
end;
$$;

drop trigger if exists orders_prepare_amounts on public.orders;
create trigger orders_prepare_amounts
before insert on public.orders
for each row execute function public.prepare_order_amounts();

create or replace function public.write_commission_ledger()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.commission_ledger (order_id, entry_type, amount, note)
    values (new.id, 'accrual', new.commission_amount,
            'Komisi pemilik 10% dari harga barang; pembayaran masih manual.')
    on conflict (order_id, entry_type) do nothing;
    return new;
  end if;

  if tg_op = 'UPDATE'
     and new.payment_status in ('cancelled', 'refunded')
     and old.payment_status not in ('cancelled', 'refunded') then
    insert into public.commission_ledger (order_id, entry_type, amount, note)
    values (new.id, 'reversal', -new.commission_amount,
            'Pembalikan komisi karena pesanan batal/refund.')
    on conflict (order_id, entry_type) do nothing;
    new.payout_status = 'reversed';
  end if;

  return new;
end;
$$;

drop trigger if exists orders_commission_accrual on public.orders;
create trigger orders_commission_accrual
after insert on public.orders
for each row execute function public.write_commission_ledger();

drop trigger if exists orders_commission_reversal on public.orders;
create trigger orders_commission_reversal
before update of payment_status on public.orders
for each row execute function public.write_commission_ledger();

-- Penjual menerima penawaran: membuat pesanan server-side pada harga penawaran.
create or replace function public.accept_offer(p_offer_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_offer public.offers%rowtype;
  v_conversation public.conversations%rowtype;
  v_order_id uuid;
begin
  select * into v_offer from public.offers where id = p_offer_id for update;
  if not found then
    raise exception 'Penawaran tidak ditemukan.';
  end if;

  select * into v_conversation
  from public.conversations
  where id = v_offer.conversation_id;

  if v_conversation.seller_id <> auth.uid() and not public.is_admin() then
    raise exception 'Hanya penjual yang boleh menerima penawaran ini.';
  end if;

  if v_offer.status <> 'pending' then
    raise exception 'Penawaran sudah tidak menunggu.';
  end if;

  insert into public.orders (listing_id, buyer_id, seller_id, item_price)
  values (
    v_conversation.listing_id,
    v_conversation.buyer_id,
    v_conversation.seller_id,
    v_offer.amount
  )
  returning id into v_order_id;

  perform set_config('preloved.accepting_offer', 'on', true);

  update public.offers
  set status = 'accepted', updated_at = now()
  where id = p_offer_id;

  update public.listings
  set status = 'sold', updated_at = now()
  where id = v_conversation.listing_id;

  return v_order_id;
end;
$$;


-- Transisi penawaran: pembeli hanya menarik, penjual hanya menolak.
-- Status accepted hanya boleh dibuat accept_offer().
create or replace function public.protect_offer_transition()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_seller_id uuid;
begin
  if new.status is not distinct from old.status then
    return new;
  end if;

  if auth.uid() is null
     or coalesce(auth.role(), '') = 'service_role'
     or public.is_admin() then
    return new;
  end if;

  if old.status <> 'pending' then
    raise exception 'Penawaran yang sudah selesai tidak bisa diubah.';
  end if;

  select seller_id into v_seller_id
  from public.conversations
  where id = old.conversation_id;

  if new.status = 'withdrawn' and auth.uid() = old.buyer_id then
    return new;
  end if;

  if new.status = 'rejected' and auth.uid() = v_seller_id then
    return new;
  end if;

  if new.status = 'accepted'
     and current_setting('preloved.accepting_offer', true) = 'on' then
    return new;
  end if;

  raise exception 'Perubahan status penawaran tidak diizinkan.';
end;
$$;

drop trigger if exists offers_protect_transition on public.offers;
create trigger offers_protect_transition
before update of status on public.offers
for each row execute function public.protect_offer_transition();

-- Transisi pesanan manual: hanya penjual mengonfirmasi pembayaran manual,
-- payout hanya admin, pembeli menandai selesai.
create or replace function public.protect_order_transition()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null
     or coalesce(auth.role(), '') = 'service_role'
     or public.is_admin() then
    return new;
  end if;

  if new.payout_status is distinct from old.payout_status
     and not (
       old.payout_status = 'pending'
       and new.payout_status in ('cancelled', 'reversed')
       and new.payment_status in ('cancelled', 'refunded')
     ) then
    raise exception 'Status payout hanya boleh diubah admin.';
  end if;

  if new.payment_status = 'manual_confirmed'
     and old.payment_status is distinct from 'manual_confirmed'
     and auth.uid() <> old.seller_id then
    raise exception 'Hanya penjual yang boleh mengonfirmasi pembayaran manual.';
  end if;

  if new.payment_status = 'refunded'
     and old.payment_status is distinct from 'refunded' then
    raise exception 'Refund hanya boleh dicatat admin.';
  end if;

  if new.status = 'selesai'
     and old.status is distinct from 'selesai'
     and auth.uid() <> old.buyer_id then
    raise exception 'Hanya pembeli yang boleh menandai barang diterima.';
  end if;

  return new;
end;
$$;

drop trigger if exists orders_protect_transition on public.orders;
create trigger orders_protect_transition
before update on public.orders
for each row execute function public.protect_order_transition();

-- ============================================================
-- Hak akses kolom: cegah klien mengubah angka/role sensitif
-- ============================================================

revoke all on public.profiles from anon, authenticated;
revoke all on public.listings from anon, authenticated;
revoke all on public.favorites from anon, authenticated;
revoke all on public.conversations from anon, authenticated;
revoke all on public.messages from anon, authenticated;
revoke all on public.offers from anon, authenticated;
revoke all on public.orders from anon, authenticated;
revoke all on public.commission_ledger from anon, authenticated;

grant select on public.profiles to anon, authenticated;
grant insert (id, display_name, phone, city) on public.profiles to authenticated;
grant update (display_name, phone, city) on public.profiles to authenticated;

grant select on public.listings to anon, authenticated;
grant insert, update, delete on public.listings to authenticated;

grant select, insert, delete on public.favorites to authenticated;
grant select, insert on public.conversations to authenticated;
grant select, insert on public.messages to authenticated;
grant select, insert on public.offers to authenticated;
grant update (status) on public.offers to authenticated;

grant select on public.orders to authenticated;
-- Klien hanya boleh membuat pesanan dari listing + buyer dirinya.
-- Harga, komisi, dan penerimaan penjual diisi trigger.
grant insert (listing_id, buyer_id) on public.orders to authenticated;
grant update (status, payment_status, payout_status) on public.orders to authenticated;

grant select on public.commission_ledger to authenticated;

revoke all on function public.accept_offer(uuid) from public, anon;
grant execute on function public.accept_offer(uuid) to authenticated;
grant execute on function public.is_admin() to anon, authenticated;

-- ============================================================
-- Row Level Security
-- ============================================================

alter table public.profiles enable row level security;
alter table public.listings enable row level security;
alter table public.favorites enable row level security;
alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.offers enable row level security;
alter table public.orders enable row level security;
alter table public.commission_ledger enable row level security;

drop policy if exists "profil dapat dibaca publik" on public.profiles;
create policy "profil dapat dibaca publik"
on public.profiles for select
using (true);

drop policy if exists "pengguna membuat profil sendiri" on public.profiles;
create policy "pengguna membuat profil sendiri"
on public.profiles for insert
with check (auth.uid() = id and role = 'user');

drop policy if exists "pengguna mengubah profil sendiri" on public.profiles;
create policy "pengguna mengubah profil sendiri"
on public.profiles for update
using (auth.uid() = id)
with check (auth.uid() = id);

drop policy if exists "admin mengubah profil" on public.profiles;
create policy "admin mengubah profil"
on public.profiles for update
using (public.is_admin())
with check (public.is_admin());

drop policy if exists "listing aktif dibaca publik" on public.listings;
create policy "listing aktif dibaca publik"
on public.listings for select
using (status = 'active' or seller_id = auth.uid() or public.is_admin());

drop policy if exists "penjual membuat listing sendiri" on public.listings;
create policy "penjual membuat listing sendiri"
on public.listings for insert
with check (
  seller_id = auth.uid()
  and status in ('draft', 'active')
);

drop policy if exists "penjual mengubah listing sendiri" on public.listings;
create policy "penjual mengubah listing sendiri"
on public.listings for update
using (seller_id = auth.uid())
with check (seller_id = auth.uid());

drop policy if exists "admin moderasi listing" on public.listings;
create policy "admin moderasi listing"
on public.listings for update
using (public.is_admin())
with check (public.is_admin());

drop policy if exists "penjual menghapus listing sendiri" on public.listings;
create policy "penjual menghapus listing sendiri"
on public.listings for delete
using (seller_id = auth.uid() or public.is_admin());

drop policy if exists "favorit milik sendiri" on public.favorites;
create policy "favorit milik sendiri"
on public.favorites for all
using (user_id = auth.uid())
with check (user_id = auth.uid());

drop policy if exists "chat hanya peserta" on public.conversations;
create policy "chat hanya peserta"
on public.conversations for select
using (buyer_id = auth.uid() or seller_id = auth.uid() or public.is_admin());

drop policy if exists "pembeli membuka chat" on public.conversations;
create policy "pembeli membuka chat"
on public.conversations for insert
with check (
  buyer_id = auth.uid()
  and buyer_id <> seller_id
  and exists (
    select 1 from public.listings
    where id = listing_id and seller_id = conversations.seller_id and status = 'active'
  )
);

drop policy if exists "pesan hanya peserta" on public.messages;
create policy "pesan hanya peserta"
on public.messages for select
using (
  exists (
    select 1 from public.conversations c
    where c.id = conversation_id
      and (c.buyer_id = auth.uid() or c.seller_id = auth.uid())
  )
  or public.is_admin()
);

drop policy if exists "peserta mengirim pesan" on public.messages;
create policy "peserta mengirim pesan"
on public.messages for insert
with check (
  sender_id = auth.uid()
  and exists (
    select 1 from public.conversations c
    where c.id = conversation_id
      and (c.buyer_id = auth.uid() or c.seller_id = auth.uid())
  )
);

drop policy if exists "penawaran hanya peserta" on public.offers;
create policy "penawaran hanya peserta"
on public.offers for select
using (
  exists (
    select 1 from public.conversations c
    where c.id = conversation_id
      and (c.buyer_id = auth.uid() or c.seller_id = auth.uid())
  )
  or public.is_admin()
);

drop policy if exists "pembeli membuat penawaran" on public.offers;
create policy "pembeli membuat penawaran"
on public.offers for insert
with check (
  buyer_id = auth.uid()
  and status = 'pending'
  and exists (
    select 1 from public.conversations c
    where c.id = conversation_id and c.buyer_id = auth.uid()
  )
);

drop policy if exists "peserta mengubah status penawaran" on public.offers;
create policy "peserta mengubah status penawaran"
on public.offers for update
using (
  exists (
    select 1 from public.conversations c
    where c.id = conversation_id
      and (c.buyer_id = auth.uid() or c.seller_id = auth.uid())
  )
)
with check (
  exists (
    select 1 from public.conversations c
    where c.id = conversation_id
      and (c.buyer_id = auth.uid() or c.seller_id = auth.uid())
  )
);

drop policy if exists "pesanan hanya pembeli penjual admin" on public.orders;
create policy "pesanan hanya pembeli penjual admin"
on public.orders for select
using (buyer_id = auth.uid() or seller_id = auth.uid() or public.is_admin());

drop policy if exists "pembeli membuat pesanan manual" on public.orders;
create policy "pembeli membuat pesanan manual"
on public.orders for insert
with check (buyer_id = auth.uid());

drop policy if exists "peserta memperbarui status pesanan" on public.orders;
create policy "peserta memperbarui status pesanan"
on public.orders for update
using (buyer_id = auth.uid() or seller_id = auth.uid() or public.is_admin())
with check (buyer_id = auth.uid() or seller_id = auth.uid() or public.is_admin());

drop policy if exists "buku besar hanya admin" on public.commission_ledger;
create policy "buku besar hanya admin"
on public.commission_ledger for select
using (public.is_admin());

-- ============================================================
-- Storage foto listing
-- ============================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('listing-photos', 'listing-photos', true, 5242880, array['image/jpeg', 'image/png', 'image/webp', 'image/gif'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "foto listing dibaca publik" on storage.objects;
create policy "foto listing dibaca publik"
on storage.objects for select
using (bucket_id = 'listing-photos');

drop policy if exists "pengguna unggah foto ke folder sendiri" on storage.objects;
create policy "pengguna unggah foto ke folder sendiri"
on storage.objects for insert
with check (
  bucket_id = 'listing-photos'
  and auth.uid() is not null
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists "pengguna mengubah foto sendiri" on storage.objects;
create policy "pengguna mengubah foto sendiri"
on storage.objects for update
using (
  bucket_id = 'listing-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
)
with check (
  bucket_id = 'listing-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists "pengguna menghapus foto sendiri" on storage.objects;
create policy "pengguna menghapus foto sendiri"
on storage.objects for delete
using (
  bucket_id = 'listing-photos'
  and (
    (storage.foldername(name))[1] = auth.uid()::text
    or public.is_admin()
  )
);

-- ============================================================
-- Admin pertama (jalankan terpisah SETELAH Budi mendaftar akun):
--
-- update public.profiles
-- set role = 'admin'
-- where id = (
--   select id from auth.users where email = 'EMAIL_BUDI_DI_SINI'
-- );
--
-- Perintah itu dijalankan di SQL Editor Supabase (akses pemilik proyek),
-- bukan dari frontend dan tanpa menaruh service-role key di website.
-- ============================================================
