-- PRELOVED MARKET — migration pengiriman & pengemasan
-- Jalankan sekali di Supabase Dashboard > SQL Editor > New query > Run.
-- Idempoten: aman dijalankan ulang. Tidak ada service-role key di sini.
-- Setelah migration ini, form Jual Barang, detail, pesanan, dan dashboard
-- memakai kolom pengiriman baru. Alamat jalan penjual disimpan privat.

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
