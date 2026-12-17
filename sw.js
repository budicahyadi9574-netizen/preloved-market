// PRELOVED MARKET — service worker sehat (network-only).
//
// Riwayat: service worker lama menyajikan index/app basi dari Cache
// Storage sehingga banner "Koneksi ke server belum siap" terus muncul.
// Versi ini TIDAK PERNAH membaca/menulis cache untuk halaman dan aset:
// semua permintaan diteruskan ke jaringan apa adanya, jadi tidak ada
// versi basi yang bisa tersaji. Cache lama tetap dihapus saat activate.
//
// Gunanya sekarang: (1) syarat install PWA, (2) menampilkan notifikasi
// sistem di Android Chrome (registration.showNotification) saat aplikasi
// terbuka. Ini bukan Web Push: tanpa VAPID/Edge Function, notifikasi
// tidak terkirim saat aplikasi ditutup lama.

self.addEventListener("install", (event) => {
  event.waitUntil(self.skipWaiting());
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.map((key) => caches.delete(key)));
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", (event) => {
  // Hanya GET satu-origin yang diteruskan eksplisit; sisanya (POST ke
  // Supabase, CDN, dsb.) dibiarkan ke perilaku bawaan browser.
  if (event.request.method !== "GET") return;
  const url = new URL(event.request.url);
  if (url.origin !== self.location.origin) return;
  event.respondWith(fetch(event.request));
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const link = event.notification.data?.link || "#/notifikasi";
  const target = new URL(link, self.registration.scope).href;
  event.waitUntil((async () => {
    const clients = await self.clients.matchAll({
      type: "window",
      includeUncontrolled: true,
    });
    for (const client of clients) {
      if (client.url.startsWith(self.registration.scope) && "focus" in client) {
        await client.focus();
        if ("navigate" in client) await client.navigate(target).catch(() => {});
        return;
      }
    }
    await self.clients.openWindow(target);
  })());
});
