-- PRELOVED MARKET schema bagian 1 dari 5. Jalankan berurutan dari bagian 1.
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

