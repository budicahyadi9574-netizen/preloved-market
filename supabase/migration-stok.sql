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
