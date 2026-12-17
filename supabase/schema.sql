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
using (
  status in ('active', 'sold')
  or seller_id = auth.uid()
  or public.is_admin()
);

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
-- Pengiriman & pengemasan (migration-pengiriman.sql)
-- Alamat jalan penjual TIDAK disimpan di listings (publik),
-- melainkan di listing_shipping_private yang hanya dibaca
-- penjual pemilik dan admin. Publik hanya melihat kota/kecamatan.
-- ============================================================

alter table public.listings
  add column if not exists origin_district text not null default '',
  add column if not exists shipping_methods text[] not null default '{}',
  add column if not exists weight_grams integer check (weight_grams is null or weight_grams > 0),
  add column if not exists length_cm numeric check (length_cm is null or length_cm > 0),
  add column if not exists width_cm numeric check (width_cm is null or width_cm > 0),
  add column if not exists height_cm numeric check (height_cm is null or height_cm > 0),
  add column if not exists packaging_description text not null default '',
  add column if not exists packaging_fee bigint not null default 0 check (packaging_fee >= 0),
  add column if not exists processing_time text not null default '',
  add column if not exists shipping_payer text not null default 'buyer'
    check (shipping_payer in ('buyer', 'seller', 'negotiable'));

create table if not exists public.listing_shipping_private (
  listing_id uuid primary key references public.listings(id) on delete cascade,
  seller_id uuid not null references public.profiles(id) on delete cascade,
  origin_address text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.orders
  add column if not exists recipient_name text not null default '',
  add column if not exists recipient_phone text not null default '',
  add column if not exists destination_address text not null default '',
  add column if not exists destination_city text not null default '',
  add column if not exists destination_district text not null default '',
  add column if not exists postal_code text not null default '',
  add column if not exists delivery_note text not null default '',
  add column if not exists shipping_method text not null default '',
  add column if not exists packaging_fee bigint not null default 0 check (packaging_fee >= 0),
  add column if not exists total_amount bigint not null default 0 check (total_amount >= 0),
  add column if not exists shipping_status text not null default 'menunggu_dikemas'
    check (shipping_status in ('menunggu_dikemas', 'dikemas', 'dikirim', 'diterima')),
  add column if not exists tracking_number text not null default '',
  add column if not exists shipped_at timestamptz;

-- Biaya pengemasan selalu dari listing, ongkir manual dari pembeli
-- (0 bila penjual menanggung), total dihitung database.
-- Komisi tetap 10% harga barang saja.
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
  new.packaging_fee = coalesce(v_listing.packaging_fee, 0);
  new.shipping_amount = greatest(coalesce(new.shipping_amount, 0), 0);
  if coalesce(v_listing.shipping_payer, 'buyer') = 'seller' then
    new.shipping_amount = 0;
  end if;
  new.total_amount = new.item_price + new.shipping_amount + new.packaging_fee;
  return new;
end;
$$;

-- Transisi pesanan + pengiriman: penjual mengemas/mengirim + resi,
-- pembeli menandai diterima dan hanya pembeli mengisi alamat tujuan
-- sebelum barang dikirim. Angka uang tidak bisa diubah klien.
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

  if new.item_price is distinct from old.item_price
     or new.commission_amount is distinct from old.commission_amount
     or new.seller_amount is distinct from old.seller_amount
     or new.shipping_amount is distinct from old.shipping_amount
     or new.packaging_fee is distinct from old.packaging_fee
     or new.total_amount is distinct from old.total_amount then
    raise exception 'Rincian uang pesanan tidak boleh diubah.';
  end if;

  if (new.recipient_name is distinct from old.recipient_name
      or new.recipient_phone is distinct from old.recipient_phone
      or new.destination_address is distinct from old.destination_address
      or new.destination_city is distinct from old.destination_city
      or new.destination_district is distinct from old.destination_district
      or new.postal_code is distinct from old.postal_code
      or new.delivery_note is distinct from old.delivery_note
      or new.shipping_method is distinct from old.shipping_method)
     and (auth.uid() <> old.buyer_id or old.shipping_status = 'dikirim') then
    raise exception 'Alamat tujuan hanya boleh diisi pembeli sebelum barang dikirim.';
  end if;

  if new.shipping_status is distinct from old.shipping_status then
    if new.shipping_status in ('dikemas', 'dikirim')
       and auth.uid() <> old.seller_id then
      raise exception 'Hanya penjual yang boleh menandai dikemas/dikirim.';
    end if;
    if new.shipping_status = 'diterima' and auth.uid() <> old.buyer_id then
      raise exception 'Hanya pembeli yang boleh menandai barang diterima.';
    end if;
    if new.shipping_status = 'dikirim' then
      new.shipped_at = coalesce(new.shipped_at, now());
      new.status = 'dikirim';
    end if;
    if new.shipping_status = 'diterima' then
      new.status = 'selesai';
    end if;
  end if;

  if new.tracking_number is distinct from old.tracking_number
     and auth.uid() <> old.seller_id then
    raise exception 'Hanya penjual yang boleh mengisi nomor resi.';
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

-- Status pesanan kini juga mengenal dikirim.
alter table public.orders drop constraint if exists orders_status_check;
alter table public.orders add constraint orders_status_check
  check (status in (
    'menunggu_konfirmasi_manual', 'dibayar_manual', 'dikirim', 'selesai',
    'dibatalkan', 'refund'
  ));

-- Hak akses kolom pengiriman.
revoke all on public.listing_shipping_private from anon, authenticated;
grant select, insert, update, delete on public.listing_shipping_private to authenticated;

revoke insert on public.orders from authenticated;
grant insert (
  listing_id, buyer_id, recipient_name, recipient_phone,
  destination_address, destination_city, destination_district,
  postal_code, delivery_note, shipping_method, shipping_amount
) on public.orders to authenticated;
revoke update on public.orders from authenticated;
grant update (
  status, payment_status, payout_status, shipping_status, tracking_number,
  recipient_name, recipient_phone, destination_address, destination_city,
  destination_district, postal_code, delivery_note, shipping_method
) on public.orders to authenticated;

alter table public.listing_shipping_private enable row level security;

drop policy if exists "alamat asal hanya penjual admin" on public.listing_shipping_private;
create policy "alamat asal hanya penjual admin"
on public.listing_shipping_private for select
using (seller_id = auth.uid() or public.is_admin());

drop policy if exists "penjual menyimpan alamat asal sendiri" on public.listing_shipping_private;
create policy "penjual menyimpan alamat asal sendiri"
on public.listing_shipping_private for insert
with check (
  seller_id = auth.uid()
  and exists (
    select 1 from public.listings
    where id = listing_id and seller_id = auth.uid()
  )
);

drop policy if exists "penjual mengubah alamat asal sendiri" on public.listing_shipping_private;
create policy "penjual mengubah alamat asal sendiri"
on public.listing_shipping_private for update
using (seller_id = auth.uid() or public.is_admin())
with check (seller_id = auth.uid() or public.is_admin());

drop policy if exists "penjual menghapus alamat asal sendiri" on public.listing_shipping_private;
create policy "penjual menghapus alamat asal sendiri"
on public.listing_shipping_private for delete
using (seller_id = auth.uid() or public.is_admin());

drop trigger if exists listing_shipping_private_touch_updated_at
  on public.listing_shipping_private;
create trigger listing_shipping_private_touch_updated_at
before update on public.listing_shipping_private
for each row execute function public.touch_updated_at();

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

-- ============================================================
-- Pembayaran manual + rekening penjual (migration-pembayaran.sql)
-- ============================================================

-- Alur jujur saat ini (belum ada payment gateway/escrow resmi):
-- pembeli transfer TOTAL ke rekening pemilik, admin mengonfirmasi,
-- komisi 10% harga barang menjadi bagian pemilik, lalu admin
-- meneruskan 90% harga barang + ongkir + biaya pengemasan ke
-- rekening penjual dan menandai payout selesai. Tidak ada potongan
-- otomatis dari transfer bank manual.

-- Rekening pencairan penjual: PRIVAT, hanya pemilik + admin.
create table if not exists public.seller_payout_accounts (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  bank_name text not null check (char_length(btrim(bank_name)) between 2 and 60),
  account_number text not null
    check (account_number ~ '^[0-9]{5,30}$'),
  account_holder text not null
    check (char_length(btrim(account_holder)) between 2 and 100),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.orders
  add column if not exists payout_amount bigint not null default 0
    check (payout_amount >= 0),
  add column if not exists transfer_reference text not null default '',
  add column if not exists payment_proof_note text not null default '',
  add column if not exists buyer_marked_paid_at timestamptz,
  add column if not exists payment_confirmed_at timestamptz,
  add column if not exists payment_confirmed_by uuid references public.profiles(id),
  add column if not exists payout_paid_at timestamptz,
  add column if not exists payout_paid_by uuid references public.profiles(id);

-- Status pembayaran baru; status lama tetap terbaca.
alter table public.orders drop constraint if exists orders_payment_status_check;
alter table public.orders add constraint orders_payment_status_check
  check (payment_status in (
    'menunggu_transfer', 'menunggu_konfirmasi_admin', 'terkonfirmasi',
    'manual_pending', 'manual_confirmed', 'cancelled', 'refunded'
  ));
alter table public.orders
  alter column payment_status set default 'menunggu_transfer';

-- Pesanan lama: isi payout dan referensi transfer bila masih kosong.
update public.orders
set payout_amount = seller_amount + shipping_amount + coalesce(packaging_fee, 0)
where payout_amount = 0;
update public.orders
set transfer_reference = 'PM-' || upper(substr(replace(id::text, '-', ''), 1, 8))
where transfer_reference = '';

-- Apakah penjual sudah siap menerima payout? Hanya boolean yang
-- dibuka ke pengguna masuk; nomor rekeningnya tetap privat.
create or replace function public.seller_ready_for_payment(p_seller_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.seller_payout_accounts where user_id = p_seller_id
  );
$$;
revoke all on function public.seller_ready_for_payment(uuid) from public, anon;
grant execute on function public.seller_ready_for_payment(uuid) to authenticated;

-- Angka pesanan: komisi 10% harga barang, payout penjual =
-- 90% harga barang + ongkir + biaya pengemasan. Pesanan baru hanya
-- bisa dibuat bila penjual sudah mengisi rekening pencairan.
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

  if not exists (
    select 1 from public.seller_payout_accounts
    where user_id = new.seller_id
  ) then
    raise exception 'Penjual belum mengisi rekening pencairan. Minta penjual melengkapinya di menu Profil sebelum pesanan dibuat.';
  end if;

  if coalesce(new.item_price, 0) <= 0 then
    new.item_price = v_listing.price;
  end if;

  new.commission_amount = round(new.item_price * 0.10)::bigint;
  new.seller_amount = new.item_price - new.commission_amount;
  new.packaging_fee = coalesce(v_listing.packaging_fee, 0);
  new.shipping_amount = greatest(coalesce(new.shipping_amount, 0), 0);
  if coalesce(v_listing.shipping_payer, 'buyer') = 'seller' then
    new.shipping_amount = 0;
  end if;
  new.total_amount = new.item_price + new.shipping_amount + new.packaging_fee;
  new.payout_amount = new.seller_amount + new.shipping_amount + new.packaging_fee;
  new.payment_status = 'menunggu_transfer';
  new.payout_status = 'pending';
  new.status = 'menunggu_konfirmasi_manual';
  new.transfer_reference =
    'PM-' || upper(substr(replace(new.id::text, '-', ''), 1, 8));
  return new;
end;
$$;

-- Transisi pesanan + pembayaran + pengiriman.
-- Pembeli menandai sudah transfer; HANYA admin mengonfirmasi
-- pembayaran dan payout; penjual tidak lagi mengonfirmasi sendiri.
create or replace function public.protect_order_transition()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_is_admin boolean := public.is_admin();
  v_paid boolean := old.payment_status in ('terkonfirmasi', 'manual_confirmed');
begin
  if auth.uid() is null or coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;

  -- Catat siapa/kapan untuk konfirmasi admin dan payout.
  if v_is_admin then
    if new.payment_status in ('terkonfirmasi', 'manual_confirmed')
       and old.payment_status not in ('terkonfirmasi', 'manual_confirmed') then
      new.payment_confirmed_at = coalesce(new.payment_confirmed_at, now());
      new.payment_confirmed_by = auth.uid();
      new.status = 'dibayar_manual';
    end if;
    if new.payout_status = 'paid' and old.payout_status is distinct from 'paid' then
      if old.payment_status not in ('terkonfirmasi', 'manual_confirmed')
         and new.payment_status not in ('terkonfirmasi', 'manual_confirmed') then
        raise exception 'Payout hanya setelah pembayaran terkonfirmasi admin.';
      end if;
      new.payout_paid_at = coalesce(new.payout_paid_at, now());
      new.payout_paid_by = auth.uid();
    end if;
    return new;
  end if;

  if new.item_price is distinct from old.item_price
     or new.commission_amount is distinct from old.commission_amount
     or new.seller_amount is distinct from old.seller_amount
     or new.shipping_amount is distinct from old.shipping_amount
     or new.packaging_fee is distinct from old.packaging_fee
     or new.total_amount is distinct from old.total_amount
     or new.payout_amount is distinct from old.payout_amount
     or new.transfer_reference is distinct from old.transfer_reference then
    raise exception 'Rincian uang pesanan tidak boleh diubah.';
  end if;

  if (new.recipient_name is distinct from old.recipient_name
      or new.recipient_phone is distinct from old.recipient_phone
      or new.destination_address is distinct from old.destination_address
      or new.destination_city is distinct from old.destination_city
      or new.destination_district is distinct from old.destination_district
      or new.postal_code is distinct from old.postal_code
      or new.delivery_note is distinct from old.delivery_note
      or new.shipping_method is distinct from old.shipping_method)
     and (auth.uid() <> old.buyer_id or old.shipping_status = 'dikirim') then
    raise exception 'Alamat tujuan hanya boleh diisi pembeli sebelum barang dikirim.';
  end if;

  -- Pembayaran: pembeli hanya menandai sudah transfer.
  if new.payment_status is distinct from old.payment_status then
    if new.payment_status = 'menunggu_konfirmasi_admin'
       and old.payment_status in ('menunggu_transfer', 'manual_pending')
       and auth.uid() = old.buyer_id then
      new.buyer_marked_paid_at = coalesce(new.buyer_marked_paid_at, now());
    elsif new.payment_status = 'cancelled'
       and old.payment_status in (
         'menunggu_transfer', 'menunggu_konfirmasi_admin', 'manual_pending')
       and auth.uid() in (old.buyer_id, old.seller_id)
       and old.shipping_status <> 'dikirim' then
      new.status = 'dibatalkan';
    else
      raise exception 'Konfirmasi pembayaran hanya boleh dilakukan admin setelah transfer masuk ke rekening pemilik.';
    end if;
  end if;

  if new.payment_proof_note is distinct from old.payment_proof_note
     and auth.uid() <> old.buyer_id then
    raise exception 'Catatan bukti transfer hanya boleh diisi pembeli.';
  end if;

  if new.payout_status is distinct from old.payout_status
     and not (
       old.payout_status = 'pending'
       and new.payout_status in ('cancelled', 'reversed')
       and new.payment_status in ('cancelled', 'refunded')
     ) then
    raise exception 'Status payout hanya boleh diubah admin.';
  end if;

  if new.shipping_status is distinct from old.shipping_status then
    if new.shipping_status in ('dikemas', 'dikirim')
       and auth.uid() <> old.seller_id then
      raise exception 'Hanya penjual yang boleh menandai dikemas/dikirim.';
    end if;
    if new.shipping_status in ('dikemas', 'dikirim') and not v_paid then
      raise exception 'Barang baru dikemas/dikirim setelah admin mengonfirmasi pembayaran.';
    end if;
    if new.shipping_status = 'diterima' and auth.uid() <> old.buyer_id then
      raise exception 'Hanya pembeli yang boleh menandai barang diterima.';
    end if;
    if new.shipping_status = 'dikirim' then
      new.shipped_at = coalesce(new.shipped_at, now());
      new.status = 'dikirim';
    end if;
    if new.shipping_status = 'diterima' then
      new.status = 'selesai';
    end if;
  end if;

  if new.tracking_number is distinct from old.tracking_number
     and auth.uid() <> old.seller_id then
    raise exception 'Hanya penjual yang boleh mengisi nomor resi.';
  end if;

  if new.status is distinct from old.status
     and not (
       (new.status = 'dibatalkan' and new.payment_status = 'cancelled')
       or (new.status = 'dikirim' and new.shipping_status = 'dikirim')
       or (new.status = 'selesai' and auth.uid() = old.buyer_id)
     ) then
    raise exception 'Perubahan status pesanan tidak diizinkan.';
  end if;

  return new;
end;
$$;

-- Hak akses: rekening penjual privat, catatan bukti transfer pembeli.
revoke all on public.seller_payout_accounts from anon, authenticated;
grant select, insert, update, delete
  on public.seller_payout_accounts to authenticated;

revoke update on public.orders from authenticated;
grant update (
  status, payment_status, payout_status, shipping_status, tracking_number,
  recipient_name, recipient_phone, destination_address, destination_city,
  destination_district, postal_code, delivery_note, shipping_method,
  payment_proof_note
) on public.orders to authenticated;

alter table public.seller_payout_accounts enable row level security;

drop policy if exists "rekening hanya pemilik admin" on public.seller_payout_accounts;
create policy "rekening hanya pemilik admin"
on public.seller_payout_accounts for select
using (user_id = auth.uid() or public.is_admin());

drop policy if exists "penjual menyimpan rekening sendiri" on public.seller_payout_accounts;
create policy "penjual menyimpan rekening sendiri"
on public.seller_payout_accounts for insert
with check (user_id = auth.uid());

drop policy if exists "penjual mengubah rekening sendiri" on public.seller_payout_accounts;
create policy "penjual mengubah rekening sendiri"
on public.seller_payout_accounts for update
using (user_id = auth.uid())
with check (user_id = auth.uid());

drop policy if exists "penjual menghapus rekening sendiri" on public.seller_payout_accounts;
create policy "penjual menghapus rekening sendiri"
on public.seller_payout_accounts for delete
using (user_id = auth.uid());

drop trigger if exists seller_payout_accounts_touch_updated_at
  on public.seller_payout_accounts;
create trigger seller_payout_accounts_touch_updated_at
before update on public.seller_payout_accounts
for each row execute function public.touch_updated_at();

-- ============================================================
-- Jumlah/stok barang + jumlah terjual (migration-stok.sql)
-- ============================================================

-- PRELOVED MARKET — migration jumlah/stok barang + jumlah terjual
-- Jalankan sekali di Supabase Dashboard > SQL Editor > New query > Run.
-- Idempoten: aman dijalankan ulang.
--
-- Desain:
-- - stock_quantity = jumlah barang yang dijual penjual (diisi di form,
--   minimal 1; barang bekas biasanya 1).
-- - sold_count = jumlah yang sudah terjual. Kolom ini HANYA diubah
--   trigger database, tidak bisa diisi/diubah klien.
-- - sold_count bertambah hanya saat pembayaran dikonfirmasi admin
--   (payment_status menjadi 'terkonfirmasi'/'manual_confirmed'),
--   bukan saat pesanan dibuat, jadi pesanan belum bayar tidak
--   mengunci stok. Batal/refund setelah terkonfirmasi menguranginya.
-- - Sisa stok = stock_quantity - sold_count. Pesanan baru ditolak
--   bila sisa 0, dan konfirmasi pembayaran juga ditolak bila sisa
--   sudah habis (mencegah dua pembeli membayar barang terakhir).
--
-- Listing lama mendapat stock_quantity = 1 dan sold_count = 0.
-- Pesanan lama yang sudah terkonfirmasi TIDAK dihitung mundur,
-- jadi pesanan uji yang sudah selesai tidak membuat barangnya
-- tampak habis/terjual. Jumlah terjual mulai dihitung dari
-- konfirmasi pembayaran setelah migration ini dijalankan.

alter table public.listings
  add column if not exists stock_quantity integer not null default 1,
  add column if not exists sold_count integer not null default 0;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'listings_stock_quantity_check'
      and conrelid = 'public.listings'::regclass
  ) then
    alter table public.listings
      add constraint listings_stock_quantity_check
      check (stock_quantity >= 1);
  end if;
  if not exists (
    select 1 from pg_constraint
    where conname = 'listings_sold_count_check'
      and conrelid = 'public.listings'::regclass
  ) then
    alter table public.listings
      add constraint listings_sold_count_check
      check (sold_count >= 0 and sold_count <= stock_quantity);
  end if;
end $$;

-- Klien tidak boleh memalsukan jumlah terjual, dan stok tidak boleh
-- diturunkan di bawah jumlah yang sudah terjual.
create or replace function public.protect_listing_stock()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    if auth.uid() is not null
       and coalesce(auth.role(), '') <> 'service_role' then
      new.sold_count = 0;
    end if;
  elsif new.sold_count is distinct from old.sold_count
     and coalesce(current_setting('preloved.updating_stock', true), '') <> 'on'
     and auth.uid() is not null
     and coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Jumlah terjual hanya diubah sistem setelah pembayaran terkonfirmasi admin.';
  end if;

  if coalesce(new.stock_quantity, 0) < 1 then
    raise exception 'Jumlah barang (stok) minimal 1.';
  end if;
  if new.stock_quantity < coalesce(new.sold_count, 0) then
    raise exception 'Stok tidak boleh lebih kecil dari jumlah yang sudah terjual (%).',
      new.sold_count;
  end if;
  return new;
end;
$$;

drop trigger if exists listings_protect_stock on public.listings;
create trigger listings_protect_stock
before insert or update on public.listings
for each row execute function public.protect_listing_stock();

-- Jumlah terjual mengikuti status pembayaran pesanan.
create or replace function public.update_listing_sold_count()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_was_counted boolean :=
    old.payment_status in ('terkonfirmasi', 'manual_confirmed');
  v_is_counted boolean :=
    new.payment_status in ('terkonfirmasi', 'manual_confirmed');
  v_listing public.listings%rowtype;
begin
  if v_was_counted = v_is_counted then
    return new;
  end if;

  select * into v_listing
  from public.listings
  where id = new.listing_id
  for update;

  if not found then
    return new;
  end if;

  perform set_config('preloved.updating_stock', 'on', true);
  if v_is_counted then
    if v_listing.sold_count >= v_listing.stock_quantity then
      perform set_config('preloved.updating_stock', 'off', true);
      raise exception 'Stok barang sudah habis. Pembayaran pesanan ini tidak bisa dikonfirmasi; batalkan/refund pesanan ini.';
    end if;
    update public.listings
    set sold_count = sold_count + 1
    where id = new.listing_id;
  else
    -- Batal/refund (atau konfirmasi dibatalkan admin): stok kembali.
    -- greatest(...,0) menjaga pesanan lama sebelum migration
    -- (yang tidak pernah menambah sold_count) tidak membuatnya negatif.
    update public.listings
    set sold_count = greatest(sold_count - 1, 0)
    where id = new.listing_id;
  end if;
  perform set_config('preloved.updating_stock', 'off', true);
  return new;
end;
$$;

drop trigger if exists orders_update_sold_count on public.orders;
create trigger orders_update_sold_count
before update of payment_status on public.orders
for each row execute function public.update_listing_sold_count();

-- Pesanan baru ditolak bila stok habis. Sisanya sama dengan versi
-- pembayaran: komisi 10% harga barang, payout 90% + ongkir + kemas,
-- pesanan hanya bisa dibuat bila penjual sudah mengisi rekening.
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
  where id = new.listing_id
  for update;

  if not found then
    raise exception 'Listing tidak ditemukan.';
  end if;

  if v_listing.status <> 'active' then
    raise exception 'Listing tidak aktif.';
  end if;

  if coalesce(v_listing.sold_count, 0) >= coalesce(v_listing.stock_quantity, 1) then
    raise exception 'Stok barang sudah habis/terjual.';
  end if;

  new.seller_id = v_listing.seller_id;

  if new.buyer_id = new.seller_id then
    raise exception 'Penjual tidak boleh membeli barangnya sendiri.';
  end if;

  if not exists (
    select 1 from public.seller_payout_accounts
    where user_id = new.seller_id
  ) then
    raise exception 'Penjual belum mengisi rekening pencairan. Minta penjual melengkapinya di menu Profil sebelum pesanan dibuat.';
  end if;

  if coalesce(new.item_price, 0) <= 0 then
    new.item_price = v_listing.price;
  end if;

  new.commission_amount = round(new.item_price * 0.10)::bigint;
  new.seller_amount = new.item_price - new.commission_amount;
  new.packaging_fee = coalesce(v_listing.packaging_fee, 0);
  new.shipping_amount = greatest(coalesce(new.shipping_amount, 0), 0);
  if coalesce(v_listing.shipping_payer, 'buyer') = 'seller' then
    new.shipping_amount = 0;
  end if;
  new.total_amount = new.item_price + new.shipping_amount + new.packaging_fee;
  new.payout_amount = new.seller_amount + new.shipping_amount + new.packaging_fee;
  new.payment_status = 'menunggu_transfer';
  new.payout_status = 'pending';
  new.status = 'menunggu_konfirmasi_manual';
  new.transfer_reference =
    'PM-' || upper(substr(replace(new.id::text, '-', ''), 1, 8));
  return new;
end;
$$;

-- Penawaran diterima tidak lagi langsung menandai listing 'sold':
-- stok bisa lebih dari 1 dan barang baru terhitung terjual setelah
-- pembayaran dikonfirmasi admin. Pesanan dari penawaran tetap
-- melewati prepare_order_amounts(), jadi stok habis tetap ditolak.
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

  return v_order_id;
end;
$$;

-- Hak akses kolom listing: penjual boleh mengisi stok, tetapi
-- sold_count, id, dan waktu dibuat/diubah tidak bisa disentuh klien.
revoke insert, update on public.listings from authenticated;
grant insert (
  seller_id, title, description, category, price, city, status,
  condition_label, usage_duration, condition_description, defects,
  completeness, honesty_statement, photo_urls,
  origin_district, shipping_methods, weight_grams,
  length_cm, width_cm, height_cm,
  packaging_description, packaging_fee, processing_time, shipping_payer,
  stock_quantity
) on public.listings to authenticated;
grant update (
  title, description, category, price, city, status,
  condition_label, usage_duration, condition_description, defects,
  completeness, honesty_statement, photo_urls,
  origin_district, shipping_methods, weight_grams,
  length_cm, width_cm, height_cm,
  packaging_description, packaging_fee, processing_time, shipping_payer,
  stock_quantity
) on public.listings to authenticated;

-- PRELOVED MARKET — migration barang terjual tetap terlihat publik
-- Jalankan sekali di Supabase Dashboard > SQL Editor > New query > Run.
-- Idempoten: aman dijalankan ulang.
--
-- Barang berstatus 'sold' (sudah terjual/habis) tetap bisa dibaca publik
-- agar tampil di beranda dan katalog dengan tulisan Habis/Terjual,
-- bukan hilang. Status 'draft' dan 'hidden' tetap privat: hanya
-- penjual pemilik dan admin yang bisa membacanya.
-- Hak mengubah tidak dilonggarkan: tetap hanya penjual pemilik
-- (policy "penjual mengubah listing sendiri") dan admin moderasi.

drop policy if exists "listing aktif dibaca publik" on public.listings;
create policy "listing aktif dibaca publik"
on public.listings for select
using (
  status in ('active', 'sold')
  or seller_id = auth.uid()
  or public.is_admin()
);

-- Muat ulang cache skema PostgREST agar policy/kolom terbaru terbaca API.
notify pgrst, 'reload schema';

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
