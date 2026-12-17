# PRELOVED MARKET — Supabase + GitHub Pages

Marketplace barang bekas Indonesia untuk Budi. Slogan: **“Barang Tak Terpakai, Jadi Rezeki!”**
Mulai lokal dari Serang/Banten, mobile-first, Bahasa Indonesia, putih/emerald/orange.

Versi ini adalah aplikasi web statis untuk GitHub Pages dengan backend Supabase:

- katalog publik, pencarian, dan filter kategori;
- detail barang dengan kotak **“Keadaan barang dari penjual”**;
- daftar, masuk, lupa kata sandi, dan profil;
- jual/edit/hapus barang milik sendiri, unggah foto ke Supabase Storage;
- keadaan barang wajib: kondisi, lama pemakaian, deskripsi keadaan, minus/cacat,
  kelengkapan, dan pernyataan kejujuran;
- simulasi komisi pemilik 10% dari harga barang, penjual menerima 90%, ongkir tidak dipotong;
- dashboard penjual, favorit, chat, penawaran, pesanan manual, panel admin,
  moderasi listing, dan buku besar komisi.

## Keadaan saat ini

`config.js` sengaja masih kosong. Selama kosong, halaman menampilkan peringatan
**“Belum terhubung ke Supabase”**, katalog kosong, dan tidak ada data palsu.

Marketplace sungguhan baru bisa dipakai setelah:

1. proyek Supabase Budi dibuat;
2. `supabase/schema.sql` dijalankan di SQL Editor;
3. Project URL dan publishable/anon key publik dimasukkan ke `config.js`;
4. alur daftar → masuk → jual → barang tampil di katalog diuji.

## Pembayaran

Penyedia pembayaran resmi belum terhubung. Aplikasi **tidak** mempunyai tombol bayar,
saldo, checkout, escrow, atau potongan uang otomatis. Pesanan hanya mencatat harga,
komisi 10%, penerimaan penjual 90%, dan status konfirmasi manual. Transfer manual atau
di luar aplikasi tidak bisa dipotong oleh sistem.

Komisi dan buku besar dihitung/dicatat oleh trigger database. Pembatalan/refund membuat
catatan pembalikan. Pemotongan uang sungguhan memerlukan penyedia pembayaran marketplace
resmi yang disetujui, misalnya jalur split payment/escrow dari penyedia pembayaran.

## File

- `index.html` — halaman utama GitHub Pages.
- `styles.css` — tampilan mobile-first.
- `app.js` — aplikasi frontend dan Supabase JS client.
- `config.js` — Project URL dan publishable/anon key publik Supabase.
- `logo.svg` — logo asli Budi yang dioptimalkan menjadi WebP 640x640 lalu disematkan sebagai data URI agar tetap file teks.
- `supabase/schema.sql` — tabel, constraint, trigger komisi, RLS, dan policy Storage.
- `PANDUAN-BUDI.md` — langkah persis dari HP.

Logo asli Budi berbentuk JPG 1254x1254. Salinannya dioptimalkan tanpa mengubah desain
menjadi WebP 640x640 dan disematkan di `logo.svg`, karena snapshot-push GitHub Muse
hanya menerima file teks UTF-8.

## Keamanan

- Hanya Project URL dan publishable/anon key yang boleh masuk `config.js`.
- **Jangan pernah** menaruh service-role/secret key atau kata sandi di repo/frontend/chat.
- Row Level Security aktif di semua tabel aplikasi.
- Publik hanya membaca listing aktif.
- Penjual hanya mengubah listing miliknya.
- Chat dan penawaran hanya untuk peserta percakapan.
- Buku besar komisi hanya dibaca admin.
- Klien tidak dapat menentukan harga pesanan, komisi, atau penerimaan penjual;
  angka itu diisi trigger database.
- Admin pertama ditetapkan lewat SQL Editor Supabase setelah akun Budi terdaftar,
  seperti dijelaskan di akhir `supabase/schema.sql` dan `PANDUAN-BUDI.md`.

## Menjalankan lokal

Karena memakai module JavaScript, buka lewat server statis lokal, bukan `file://`.
Contoh:

```bash
python3 -m http.server 8000
```

Lalu buka `http://localhost:8000/`.


## Pengiriman & pengemasan

Form Jual Barang kini memuat alamat asal penjual (kota/kecamatan tampil
publik, alamat jalan privat), metode pengiriman, berat/dimensi,
pengemasan + biayanya, waktu proses, dan penanggung ongkir. Pembeli
mengisi alamat tujuan saat membuat pesanan manual; ongkir diisi manual
(belum ada hitung ongkir otomatis dan pembayaran resmi belum terhubung).
Komisi tetap 10% harga barang saja.

Database yang sudah terpasang perlu menjalankan
`supabase/migration-pengiriman.sql` sekali di SQL Editor.

## Pembayaran manual + rekening penjual

Pembeli transfer total (harga barang + ongkir + biaya pengemasan) ke
rekening pemilik BCA 5411180035 a.n. Budi Cahyadi dengan berita kode
pesanan, menandai sudah transfer, admin mengonfirmasi uang masuk,
komisi 10% harga barang menjadi bagian pemilik, lalu admin meneruskan
90% harga barang + ongkir + biaya pengemasan ke rekening pencairan
penjual (privat, hanya pemilik + admin) dan menandai payout selesai.
Ini manual, bukan potongan otomatis; otomatis baru bisa setelah
payment gateway/escrow resmi terhubung. Database lama perlu menjalankan
`supabase/migration-pembayaran.sql` sekali di SQL Editor.

## Jumlah/stok barang + jumlah terjual

Form Jual/Edit Barang memuat **Jumlah barang (stok)** (wajib, minimal 1;
barang bekas biasanya 1). Katalog, detail, dashboard penjual, dan panel
admin menampilkan `Sisa X dari Y · Terjual Z`. Jumlah terjual hanya
bertambah setelah pembayaran dikonfirmasi admin, bukan saat pesanan
dibuat; batal/refund mengembalikannya. Bila sisa 0 barang tampil
**Habis/Terjual**, tombol pesan nonaktif, dan database menolak pesanan
baru maupun konfirmasi pembayaran yang melebihi stok. Jumlah terjual
tidak bisa diisi klien. Listing lama mulai dari stok 1, terjual 0;
pesanan lama yang sudah terkonfirmasi tidak dihitung mundur. Database
yang sudah terpasang perlu menjalankan `supabase/migration-stok.sql`
sekali di SQL Editor.

Barang yang sudah terjual/habis (status `sold` atau sisa stok 0) tetap
tampil di beranda dan katalog dengan badge **Habis / Terjual** dan
`Sisa 0 · Terjual Z`; barang tersedia tampil lebih dulu. Detailnya tetap
bisa dibuka publik, tombol pesan nonaktif, chat/favorit tetap bisa.
Draft/hidden tetap privat. Database yang sudah terpasang perlu
menjalankan `supabase/migration-barang-terjual.sql` sekali di SQL
Editor agar listing `sold` bisa dibaca publik.

## Persiapan Play Store (bagian gratis)

- **PWA**: `manifest.webmanifest` (start_url/scope relatif, jalan di subpath
  GitHub Pages maupun domain nanti), ikon 192/512 + maskable dari logo asli
  (`icons/*.svg` untuk situs; `icons/*.png` salinan lokal untuk paket Play
  nanti), `sw.js` network-first untuk HTML/JS/CSS dan tidak meng-cache data
  Supabase/API, tombol **Install Aplikasi** bila browser mendukung.
- **Halaman legal**: `#/privasi`, `#/syarat`, `#/hapus-akun`, tautan di footer.
- **Laporan & blokir**: tombol Laporkan di detail barang dan chat, tombol
  Blokir/Buka Blokir di chat, daftar blokir di Profil, daftar laporan di
  Panel Admin (sembunyikan barang, tandai ditinjau/selesai). Blokir
  ditegakkan policy + trigger database.
- **Persetujuan syarat**: checkbox wajib saat daftar; pengguna lama diminta
  menyetujui sebelum pertama menjual/chat; waktu persetujuan dicatat server
  di `profiles.terms_accepted_at`.
- **Hapus akun**: Profil > Hapus Akun (ketik HAPUS + centang) lewat RPC
  `delete_my_account()`; pesanan belum selesai dan akun admin ditahan.
  Catatan transaksi selesai dipertahankan teranonimkan.
- Database yang sudah terpasang perlu menjalankan
  `supabase/migration-laporan-blokir.sql` sekali di SQL Editor. Sebelum itu
  frontend menampilkan pesan perlu update database, bukan error mentah.

## Notifikasi dalam aplikasi

Jalankan `supabase/migration-notifikasi.sql` sekali di SQL Editor.
Trigger database membuat notifikasi: listing diterbitkan -> admin;
pesanan baru -> admin + penjual; pembeli mengaku transfer -> admin;
pembayaran terkonfirmasi -> penjual + pembeli. RLS: pengguna hanya
membaca/menandai notifikasinya sendiri; klien tidak bisa insert.
Frontend: lonceng + badge, halaman `#/notifikasi`, polling 30 detik,
toast, dan Notification API (izin pengguna) saat aplikasi terbuka.
Belum ada Web Push/VAPID, jadi tidak ada push saat aplikasi tertutup.
Service worker network-only (tanpa cache halaman/aset) untuk install
PWA dan notifikasi sistem Android.
