// PRELOVED MARKET — service worker dasar.
// Aturan: data Supabase/API TIDAK pernah di-cache. HTML/JS/CSS/manifest
// network-first agar versi lama tidak terjebak; hanya aset statis aman
// (ikon, logo) yang cache-first.

const CACHE = "preloved-static-v2-bannerfix-20261217-1605";
const PRECACHE = [
  "./",
  "./index.html",
  "./manifest.webmanifest",
  "./icons/icon-192.svg",
  "./icons/icon-512.svg",
  "./icons/icon-maskable-512.svg",
];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE)
      .then((cache) => cache.addAll(PRECACHE))
      .then(() => self.skipWaiting())
      .catch(() => self.skipWaiting())
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(
        keys.filter((key) => key !== CACHE).map((key) => caches.delete(key))
      ))
      .then(() => self.clients.claim())
  );
});

function isApiOrData(url) {
  return url.hostname.endsWith(".supabase.co")
    || url.pathname.includes("/rest/v1/")
    || url.pathname.includes("/auth/v1/")
    || url.pathname.includes("/storage/v1/");
}

self.addEventListener("fetch", (event) => {
  const { request } = event;
  if (request.method !== "GET") return;

  const url = new URL(request.url);
  // Lintas origin (CDN Supabase JS, foto storage, API) tidak diutak-atik.
  if (url.origin !== self.location.origin) return;
  if (isApiOrData(url)) return;
  // config.js TIDAK PERNAH di-cache: versi kosong lama dari cache pernah
  // membuat banner "belum terhubung" muncul padahal server sudah terhubung.
  // Biarkan browser mengambilnya langsung dari jaringan.
  if (url.pathname.endsWith("/config.js")) return;

  const isNavigation = request.mode === "navigate";
  const isCode = /\.(?:html|js|css|webmanifest|json)$/.test(url.pathname)
    || url.pathname.endsWith("/");

  if (isNavigation || isCode) {
    // Network-first: selalu coba versi terbaru, cache hanya cadangan offline.
    event.respondWith(
      fetch(request)
        .then((response) => {
          if (response.ok) {
            const copy = response.clone();
            caches.open(CACHE).then((cache) => cache.put(request, copy));
          }
          return response;
        })
        .catch(async () => {
          const cached = await caches.match(request, { ignoreSearch: true });
          if (cached) return cached;
          if (isNavigation) {
            const shell = await caches.match("./index.html", { ignoreSearch: true });
            if (shell) return shell;
          }
          throw new Error("Offline dan belum ada salinan tersimpan.");
        })
    );
    return;
  }

  // Aset statis aman (ikon/logo/gambar): cache-first, segarkan di belakang.
  event.respondWith(
    caches.match(request, { ignoreSearch: true }).then((cached) => {
      const network = fetch(request)
        .then((response) => {
          if (response.ok) {
            const copy = response.clone();
            caches.open(CACHE).then((cache) => cache.put(request, copy));
          }
          return response;
        })
        .catch(() => cached);
      return cached || network;
    })
  );
});
