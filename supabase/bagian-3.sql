-- PRELOVED MARKET schema bagian 3 dari 5. Jalankan berurutan dari bagian 1.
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

