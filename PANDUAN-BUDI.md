# Panduan Budi — PRELOVED MARKET Supabase + GitHub Pages

Semua langkah ini bisa dilakukan dari HP. Kerjakan berurutan.
Jangan kirim kata sandi atau service-role/secret key ke Muse atau siapa pun.

## 1. Buat proyek Supabase gratis

1. Buka `https://supabase.com/dashboard`.
2. Masuk/daftar memakai akun Google atau email Budi.
3. Tekan **New project**.
4. Isi persis:
   - **Name:** `preloved-market`
   - **Database password:** buat kata sandi kuat dan simpan sendiri. **Jangan kirim ke Muse.**
   - **Region:** pilih yang paling dekat dengan Indonesia bila tersedia, misalnya Singapore.
   - **Pricing plan:** `Free`
5. Tekan **Create new project**.
6. Tunggu sampai dashboard proyek terbuka.

## 2. Jalankan schema.sql

1. Di proyek `preloved-market`, buka menu **SQL Editor**.
2. Tekan **New query**.
3. Minta Muse mengirim isi file `supabase/schema.sql`, atau buka file itu dari repo.
4. Salin **seluruh** isi `schema.sql` ke kotak query.
5. Tekan **Run**.
6. Bila muncul error, jangan ubah sendiri. Screenshot pesan errornya dan kirim ke Muse.

Schema ini membuat tabel akun/profil, listing, favorit, chat, penawaran, pesanan,
buku besar komisi, aturan keadaan barang wajib, keamanan Row Level Security,
dan bucket foto `listing-photos`.

## 3. Ambil dua nilai publik Supabase

1. Di dashboard proyek, buka **Settings**.
2. Buka **API Keys** (di beberapa tampilan namanya **API**).
3. Salin dua nilai ini:
   - **Project URL** — bentuknya `https://xxxxxxxx.supabase.co`
   - **Publishable key** — bila tidak ada, pakai **anon public key**.
4. Kirim dua nilai publik itu ke Muse dengan format:

```text
Project URL: https://xxxxxxxx.supabase.co
Publishable key: sb_publishable_xxxxxxxx
```

**Jangan kirim** nilai bernama `service_role`, `secret key`, database password,
atau kata sandi akun. Dua nilai di atas memang publik dan aman ditaruh di `config.js`;
keamanan data dijaga Row Level Security di database.

## 4. Atur alamat website di Supabase Auth

Setelah alamat GitHub Pages diketahui, alamatnya akan berbentuk:

```text
https://budicahyadi9574-netizen.github.io/preloved-market/
```

Di Supabase:

1. Buka **Authentication**.
2. Buka **URL Configuration**.
3. Isi **Site URL** persis:

```text
https://budicahyadi9574-netizen.github.io/preloved-market/
```

4. Pada **Redirect URLs**, tambahkan:

```text
https://budicahyadi9574-netizen.github.io/preloved-market/**
```

5. Simpan.

Ini membuat tautan konfirmasi email dan reset kata sandi kembali ke website yang benar.

## 5. Buat repo GitHub

Repo target belum ada. Muse tidak bisa membuatnya lewat konektor, jadi Budi buat sekali dari HP:

1. Buka `https://github.com/new`.
2. Masuk sebagai `budicahyadi9574-netizen`.
3. Isi persis:
   - **Owner:** `budicahyadi9574-netizen`
   - **Repository name:** `preloved-market`
   - **Description:** `PRELOVED MARKET - marketplace barang bekas Indonesia`
   - **Visibility:** `Public`
   - **Add a README file:** jangan dicentang
   - **Add .gitignore:** `None`
   - **Choose a license:** `None`
4. Tekan **Create repository**.
5. Kabari Muse: **“Repo preloved-market sudah dibuat.”**

Setelah itu Muse mengirim file teks aplikasi ke repo tersebut. Jangan memakai repo
`Tole-art` atau `budi-jasa`.

## 6. Aktifkan GitHub Pages

Setelah Muse mengabari file sudah terkirim:

1. Buka `https://github.com/budicahyadi9574-netizen/preloved-market`.
2. Buka **Settings**.
3. Di menu kiri pilih **Pages**.
4. Pada **Build and deployment → Source**, pilih `Deploy from a branch`.
5. Pada **Branch**, pilih:
   - Branch: `main`
   - Folder: `/(root)`
6. Tekan **Save**.
7. Tunggu beberapa menit, lalu buka:

```text
https://budicahyadi9574-netizen.github.io/preloved-market/
```

Bila masih 404, periksa lagi Branch jangan sampai `None`, lalu simpan ulang.
Bila tampilan lama masih muncul, tutup tab itu sepenuhnya, buka link lagi, lalu refresh.

## 7. Daftar akun dan jadikan Budi admin

1. Buka website PRELOVED MARKET.
2. Tekan **Daftar**, buat akun memakai email Budi.
3. Buka email dan klik tautan konfirmasi bila diminta.
4. Masuk ke website.
5. Kembali ke Supabase → **SQL Editor** → **New query**.
6. Jalankan perintah berikut, ganti emailnya dengan email akun Budi:

```sql
update public.profiles
set role = 'admin'
where id = (
  select id from auth.users where email = 'EMAIL_BUDI_DI_SINI'
);
```

7. Tekan **Run**.
8. Keluar dari website lalu masuk lagi. Menu **Admin** seharusnya muncul di Akun/Dashboard.

Perintah admin dijalankan di SQL Editor milik Budi. Tidak perlu service-role key di website.

## 8. Uji alur pertama

Uji berurutan dan kabari Muse hasilnya:

1. Daftar akun penjual.
2. Masuk.
3. Tekan **Jual Barang**.
4. Isi barang uji dan semua keadaan barang wajib.
5. Unggah satu foto.
6. Terbitkan.
7. Pastikan barang muncul di **Katalog**.
8. Buka detail dan pastikan kotak **“Keadaan barang dari penjual”** tampil.
9. Coba simpan favorit, chat, dan penawaran dari akun kedua bila ada.

Sampai uji ini lolos, jangan umumkan marketplace sebagai sudah live untuk publik.

## Catatan pembayaran dan komisi

- Komisi pemilik: **10% dari harga barang**.
- Penjual menerima: **90%**.
- Ongkir tidak dipotong.
- Pembayaran resmi belum terhubung, jadi belum ada potongan uang otomatis.
- Pesanan di aplikasi saat ini hanya pencatatan dan konfirmasi manual.
- Jangan transfer hanya karena melihat status di aplikasi; periksa barang dan penjual dulu.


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

1. Penjual mengisi rekening pencairan di menu **Profil** (privat, hanya
   penjual dan admin yang bisa melihat). Barang boleh diterbitkan dulu,
   tetapi pesanan baru bisa dibuat setelah rekening ini lengkap.
2. Pembeli membuat pesanan, lalu transfer **total** (harga barang +
   ongkir + biaya pengemasan) ke **BCA 5411180035 a.n. Budi Cahyadi**
   dengan berita transfer kode pesanan, lalu menekan
   **Saya Sudah Transfer**.
3. Admin (Budi) mengecek mutasi, menekan **Konfirmasi Uang Masuk** di
   panel Admin. Komisi 10% harga barang tetap di rekening pemilik.
4. Admin mentransfer **90% harga barang + ongkir + biaya pengemasan**
   ke rekening penjual, lalu menekan **Tandai Payout Selesai**.
5. Penjual mengemas/mengirim setelah pembayaran terkonfirmasi admin.

Ini masih manual, belum terpotong otomatis. Potongan otomatis baru bisa
setelah payment gateway/escrow resmi terhubung. Database yang sudah
terpasang perlu menjalankan `supabase/migration-pembayaran.sql` sekali
di SQL Editor.

## Jumlah/stok barang + jumlah terjual

1. Saat jual/edit barang, isi **Jumlah barang (stok)**. Barang bekas
   biasanya hanya **1**.
2. Di katalog dan detail barang tampil **Sisa … dari … · Terjual …**.
3. Jumlah terjual bertambah hanya setelah kamu sebagai admin
   mengonfirmasi pembayaran masuk. Pesanan yang belum bayar tidak
   mengurangi stok.
4. Bila stok habis, barang tampil **Habis/Terjual** dan pembeli tidak
   bisa membuat pesanan baru.
5. Database yang sudah terpasang perlu menjalankan
   `supabase/migration-stok.sql` sekali di SQL Editor. Barang lama
   mulai dari stok 1, terjual 0, jadi pesanan uji yang sudah selesai
   tidak membuat barangnya tampak habis.
6. Barang yang sudah terjual/habis tidak hilang: tetap tampil di
   beranda dan katalog dengan tulisan **Habis / Terjual**, di bawah
   barang yang masih tersedia. Pembeli tetap bisa membuka detailnya
   dan chat, tetapi tidak bisa memesan lagi.

## Persiapan Play Store (bagian gratis)

1. **Install aplikasi dari Chrome**: buka situs, tekan **Install Aplikasi**
   bila tombolnya muncul (di beranda/atas). Bila tidak muncul, pakai menu
   Chrome ⋮ > **Tambahkan ke layar utama / Install aplikasi**.
2. **Laporkan**: di detail barang ada **Laporkan Barang** dan **Laporkan
   Penjual**; di chat ada **Laporkan** pengguna. Laporan masuk ke Panel
   Admin > **Laporan Pengguna**; dari sana barang bisa disembunyikan dan
   laporan ditandai selesai.
3. **Blokir**: di chat tekan **Blokir Pengguna**. Orang yang diblokir tidak
   bisa chat, kirim pesan, atau membuat penawaran kepadamu. Daftar blokir
   dan tombol buka blokir ada di **Profil**.
4. **Hapus akun**: **Profil** > gulir ke **Hapus Akun**, ketik **HAPUS**,
   centang, lalu tekan tombolnya. Permanen. Akun admin dan akun dengan
   pesanan belum selesai tidak bisa dihapus.
5. Halaman **Kebijakan Privasi**, **Syarat Penggunaan**, dan **Hapus Akun**
   ada di tautan bawah situs.
6. Fitur laporan/blokir/hapus akun aktif penuh setelah
   `supabase/migration-laporan-blokir.sql` dijalankan sekali di Supabase
   SQL Editor. Sebelum itu situs menampilkan pesan perlu update database.

## Notifikasi

- Admin menerima notifikasi setiap ada **barang baru dijual**, **pesanan
  baru**, dan **pembeli mengaku sudah transfer** (perlu konfirmasi).
- Penjual dan pembeli menerima notifikasi saat **pembayaran terkonfirmasi
  admin**.
- Lonceng 🔔 di atas menunjukkan jumlah belum dibaca. Ketuk untuk membuka
  daftar notifikasi; ketuk satu notifikasi untuk menandainya dibaca dan
  membuka halaman terkait. Ada tombol **Tandai Semua Dibaca**.
- Agar pemberitahuan muncul di HP: masuk sebagai admin, ketuk lonceng,
  lalu tekan **Aktifkan Notifikasi di HP Ini** dan izinkan.
- Notifikasi muncul saat aplikasi terbuka (dicek tiap 30 detik). Bila
  aplikasi ditutup lama, notifikasi menunggu di lonceng saat aplikasi
  dibuka lagi — push saat aplikasi tertutup belum aktif.
- Fitur ini aktif setelah `supabase/migration-notifikasi.sql` dijalankan
  sekali di Supabase SQL Editor.
