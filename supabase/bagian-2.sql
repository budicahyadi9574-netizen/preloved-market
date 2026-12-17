-- PRELOVED MARKET schema bagian 2 dari 5. Jalankan berurutan dari bagian 1.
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

