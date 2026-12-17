-- PRELOVED MARKET schema bagian 5 dari 5. Jalankan berurutan dari bagian 1.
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
