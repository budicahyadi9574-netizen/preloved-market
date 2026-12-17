-- PRELOVED MARKET schema bagian 4 dari 5. Jalankan berurutan dari bagian 1.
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

