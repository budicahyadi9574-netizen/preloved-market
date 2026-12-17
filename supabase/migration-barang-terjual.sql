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
