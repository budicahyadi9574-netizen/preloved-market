// PRELOVED MARKET — service worker KILL SWITCH (sementara).
//
// Service worker versi lama menyajikan index/app lama dari Cache Storage
// di HP pengguna, sehingga banner "Koneksi ke server belum siap" terus
// muncul walau server sudah terhubung dan cache Chrome biasa dihapus
// (menghapus cache Chrome tidak menghapus Cache Storage service worker).
//
// File ini membunuh service worker lama begitu browser mengecek update:
// install langsung skipWaiting, activate menghapus SEMUA cache tanpa
// kecuali, mengambil alih halaman, lalu unregister dirinya sendiri.
// Fetch handler network-only: tidak pernah membaca/menulis cache.
//
// Halaman (app.js) untuk sementara TIDAK mendaftarkan service worker
// baru; manifest tetap ada. Install PWA mungkin menunggu sampai service
// worker sehat dipasang lagi nanti — diterima demi banner hilang.

self.addEventListener("install", (event) => {
  event.waitUntil(self.skipWaiting());
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.map((key) => caches.delete(key)));
    await self.clients.claim();
    await self.registration.unregister();
  })());
});

self.addEventListener("fetch", (event) => {
  // Network-only: teruskan ke jaringan, jangan sentuh cache sama sekali.
  event.respondWith(fetch(event.request));
});
