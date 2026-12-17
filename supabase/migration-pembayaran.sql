-- PRELOVED MARKET — migration pembayaran manual + rekening penjual
-- Jalankan sekali di Supabase Dashboard > SQL Editor > New query > Run.
-- Idempoten: aman dijalankan ulang.
--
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
