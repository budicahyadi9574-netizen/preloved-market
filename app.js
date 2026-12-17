const config = window.PRELOVED_CONFIG || {};
const configured = Boolean(
  config.supabaseUrl?.trim() && config.supabasePublishableKey?.trim()
);

const CATEGORIES = [
  ["Fashion", "👕"],
  ["Elektronik", "📱"],
  ["Rumah Tangga", "🏠"],
  ["Anak & Bayi", "🧸"],
  ["Hobi & Olahraga", "⚽"],
  ["Kendaraan & Aksesori", "🛵"],
  ["Lainnya", "📦"],
];
const CONDITIONS = [
  "Baru belum dipakai",
  "Seperti baru",
  "Bekas sangat baik",
  "Bekas baik",
  "Bekas ada minus jelas",
];

const SHIPPING_METHODS = [
  "JNE", "J&T", "SiCepat", "AnterAja", "Pos Indonesia",
  "GoSend/GrabExpress", "Ambil sendiri/COD lokal", "Lainnya",
];
const SHIPPING_PAYERS = {
  buyer: "Ongkir ditanggung pembeli",
  seller: "Gratis ongkir (ditanggung penjual)",
  negotiable: "Ongkir nego di chat",
};
const OWNER_BANK = {
  bank: "BCA",
  number: "5411180035",
  holder: "Budi Cahyadi",
};
const PAYMENT_STATUSES = {
  menunggu_transfer: "Menunggu transfer pembeli",
  manual_pending: "Menunggu transfer pembeli",
  menunggu_konfirmasi_admin: "Menunggu konfirmasi admin",
  terkonfirmasi: "Pembayaran terkonfirmasi admin",
  manual_confirmed: "Pembayaran terkonfirmasi",
  cancelled: "Dibatalkan",
  refunded: "Refund",
};
const PAYOUT_STATUSES = {
  pending: "Menunggu diteruskan ke penjual",
  paid: "Sudah diteruskan ke penjual",
  cancelled: "Dibatalkan",
  reversed: "Dibalik (batal/refund)",
};
const SHIPPING_STATUSES = {
  menunggu_dikemas: "Menunggu dikemas",
  dikemas: "Sudah dikemas",
  dikirim: "Sudah dikirim",
  diterima: "Sudah diterima pembeli",
};

let supabase = null;
let session = null;
let profile = null;
let listingsCache = [];
let favorites = new Set();

const app = document.querySelector("#app");
const banner = document.querySelector("#connection-banner");
const toastEl = document.querySelector("#toast");

export function commissionFor(price) {
  const itemPrice = Math.max(0, Math.round(Number(price) || 0));
  const commission = Math.round(itemPrice * 0.10);
  return { itemPrice, commission, sellerAmount: itemPrice - commission };
}

export function validateConditionFields(data) {
  const errors = [];
  if (!CONDITIONS.includes(data.condition_label)) errors.push("Pilih kondisi barang.");
  if ((data.usage_duration || "").trim().length < 2) errors.push("Isi lama pemakaian.");
  if ((data.condition_description || "").trim().length < 10) {
    errors.push("Deskripsi keadaan barang minimal 10 karakter.");
  }
  if ((data.defects || "").trim().length < 2) {
    errors.push("Isi minus/cacat, atau tulis “Tidak ada minus yang diketahui”.");
  }
  if ((data.completeness || "").trim().length < 2) errors.push("Isi kelengkapan barang.");
  if (data.honesty_statement !== true) errors.push("Centang pernyataan kejujuran.");
  return errors;
}

export function validateShippingFields(data) {
  const errors = [];
  if ((data.origin_district || "").trim().length < 2) {
    errors.push("Isi kecamatan asal pengiriman.");
  }
  if (!Array.isArray(data.shipping_methods) || !data.shipping_methods.length) {
    errors.push("Pilih minimal satu metode pengiriman.");
  }
  if ((data.packaging_description || "").trim().length < 5) {
    errors.push("Jelaskan pengemasannya, contoh: bubble wrap + kardus.");
  }
  if (!SHIPPING_PAYERS[data.shipping_payer]) {
    errors.push("Pilih siapa yang menanggung ongkir.");
  }
  if (data.weight_grams != null && !(Number(data.weight_grams) > 0)) {
    errors.push("Berat barang harus lebih dari 0 gram bila diisi.");
  }
  if (Number(data.packaging_fee || 0) < 0) {
    errors.push("Biaya pengemasan tidak boleh negatif.");
  }
  return errors;
}

export function orderTotals(itemPrice, shippingAmount, packagingFee) {
  const sim = commissionFor(itemPrice);
  const shipping = Math.max(0, Math.round(Number(shippingAmount) || 0));
  const packaging = Math.max(0, Math.round(Number(packagingFee) || 0));
  return {
    ...sim,
    shipping,
    packaging,
    total: sim.itemPrice + shipping + packaging,
    payout: sim.sellerAmount + shipping + packaging,
  };
}

export function validatePayoutAccount(data) {
  const errors = [];
  if ((data.bank_name || "").trim().length < 2) errors.push("Isi nama bank/e-wallet pencairan.");
  if (!/^[0-9]{5,30}$/.test(String(data.account_number || "").replace(/[\s-]/g, ""))) {
    errors.push("Nomor rekening harus 5-30 digit angka.");
  }
  if ((data.account_holder || "").trim().length < 2) errors.push("Isi nama pemilik rekening.");
  return errors;
}

export function validateStockFields(data) {
  const errors = [];
  const stock = Number(data.stock_quantity);
  if (!Number.isInteger(stock) || stock < 1) {
    errors.push("Jumlah barang (stok) harus bilangan bulat minimal 1.");
  }
  if (stock > 9999) errors.push("Jumlah barang (stok) maksimal 9999.");
  return errors;
}

// Stok/terjual toleran sebelum migration-stok.sql dijalankan:
// kolom belum ada dianggap stok 1, terjual 0.
export function stockInfo(item) {
  const stock = Math.max(1, Math.round(Number(item?.stock_quantity) || 1));
  let sold = Math.min(stock, Math.max(0, Math.round(Number(item?.sold_count) || 0)));
  // Status 'sold' (diubah penjual/admin) berarti barang sudah terjual/habis,
  // walaupun sold_count belum tercatat (mis. terjual di luar pesanan aplikasi
  // atau sebelum migration-stok.sql dijalankan). Barang seperti ini tetap
  // tampil di beranda/katalog dengan tulisan Habis/Terjual, bukan hilang.
  const markedSold = item?.status === "sold";
  if (markedSold && sold < 1) sold = 1;
  const remaining = markedSold ? 0 : stock - sold;
  const soldOut = markedSold || remaining <= 0;
  return {
    stock,
    sold,
    remaining,
    soldOut,
    label: soldOut
      ? `Sisa 0 · Terjual ${sold}`
      : `Sisa ${remaining} dari ${stock} · Terjual ${sold}`,
  };
}

// Barang tersedia tampil dulu, yang habis/terjual sesudahnya;
// di dalam tiap kelompok urutannya tetap terbaru dulu.
export function sortListingsAvailableFirst(items) {
  return [...(items || [])].sort((a, b) => {
    const aOut = stockInfo(a).soldOut ? 1 : 0;
    const bOut = stockInfo(b).soldOut ? 1 : 0;
    if (aOut !== bOut) return aOut - bOut;
    return String(b?.created_at || "").localeCompare(String(a?.created_at || ""));
  });
}

export function maskAccountNumber(number) {
  const digits = String(number || "").replace(/\D/g, "");
  if (digits.length <= 4) return digits ? "••••" : "";
  return `•••• ${digits.slice(-4)}`;
}

function isMissingShippingColumn(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`;
  return /PGRST204|42703|column .* does not exist|Could not find the .* column/i.test(text);
}

function shippingOriginText(item) {
  return [item?.city, item?.origin_district].filter(Boolean).join(", ") || "Belum diatur penjual";
}

function dimensionsText(item) {
  const dims = [item?.length_cm, item?.width_cm, item?.height_cm]
    .filter((v) => v != null && v !== "");
  return dims.length === 3 ? `${dims.join(" × ")} cm` : "";
}

function esc(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

function rupiah(value) {
  return new Intl.NumberFormat("id-ID", {
    style: "currency",
    currency: "IDR",
    maximumFractionDigits: 0,
  }).format(Number(value) || 0);
}

function toast(message) {
  toastEl.textContent = message;
  toastEl.hidden = false;
  window.clearTimeout(toast.timer);
  toast.timer = window.setTimeout(() => { toastEl.hidden = true; }, 5200);
}

function routeParts() {
  const raw = location.hash.replace(/^#\/?/, "");
  const [path = "", query = ""] = raw.split("?");
  return {
    segments: path.split("/").filter(Boolean).map(decodeURIComponent),
    params: new URLSearchParams(query),
  };
}

function go(path) {
  location.hash = path.startsWith("#") ? path : `#${path}`;
}

function requireConnection() {
  if (configured) return true;
  toast("Supabase belum terhubung. Isi config.js dulu sesuai PANDUAN-BUDI.md.");
  return false;
}

function requireLogin(next = location.hash) {
  if (session?.user) return true;
  sessionStorage.setItem("preloved-next", next);
  go("/masuk");
  return false;
}

async function initSupabase() {
  banner.hidden = configured;
  if (!configured) return;

  const { createClient } = await import(
    "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm"
  );
  supabase = createClient(config.supabaseUrl.trim(), config.supabasePublishableKey.trim());

  const { data } = await supabase.auth.getSession();
  session = data.session;
  await loadProfileAndFavorites();

  supabase.auth.onAuthStateChange(async (_event, nextSession) => {
    session = nextSession;
    await loadProfileAndFavorites();
    render();
  });
}

async function loadProfileAndFavorites() {
  profile = null;
  favorites = new Set();
  document.querySelector("#nav-account").textContent = session?.user ? "Akun" : "Masuk";
  if (!supabase || !session?.user) return;

  const [{ data: profileData }, { data: favoriteRows }] = await Promise.all([
    supabase.from("profiles").select("*").eq("id", session.user.id).maybeSingle(),
    supabase.from("favorites").select("listing_id").eq("user_id", session.user.id),
  ]);
  profile = profileData || null;
  if (!profile) {
    const { data: created } = await supabase
      .from("profiles")
      .insert({
        id: session.user.id,
        display_name:
          session.user.user_metadata?.display_name ||
          session.user.email?.split("@")[0] ||
          "Pengguna PRELOVED",
      })
      .select("*")
      .maybeSingle();
    profile = created || null;
  }
  favorites = new Set((favoriteRows || []).map((row) => row.listing_id));
}

async function fetchListings({ search = "", category = "" } = {}) {
  if (!supabase) return [];
  let query = supabase
    .from("listings")
    .select("*, seller:profiles!listings_seller_id_fkey(display_name,city)")
    // Barang habis/terjual tetap ditampilkan (badge Habis/Terjual),
    // bukan hilang dari beranda/katalog. Draft/hidden tetap privat.
    .in("status", ["active", "sold"])
    .order("created_at", { ascending: false })
    .limit(60);

  if (category) query = query.eq("category", category);
  if (search.trim()) {
    const term = search.trim().replaceAll("%", "").replaceAll(",", " ");
    query = query.or(`title.ilike.%${term}%,description.ilike.%${term}%,city.ilike.%${term}%`);
  }

  const { data, error } = await query;
  if (error) throw error;
  listingsCache = sortListingsAvailableFirst(data || []);
  return listingsCache;
}

function listingCard(item) {
  const photo = item.photo_urls?.[0];
  const stock = stockInfo(item);
  return `
    <article class="card">
      <a class="card-photo" href="#/barang/${esc(item.id)}" aria-label="Lihat ${esc(item.title)}">
        ${photo ? `<img src="${esc(photo)}" alt="${esc(item.title)}" loading="lazy">` : "<span>Belum ada foto</span>"}
      </a>
      <div class="card-body">
        <span class="badge">${esc(item.condition_label)}</span>
        ${stock.soldOut ? `<span class="badge orange">Habis / Terjual</span>` : ""}
        <h3><a href="#/barang/${esc(item.id)}">${esc(item.title)}</a></h3>
        <div class="price">${rupiah(item.price)}</div>
        <div class="meta">${esc(item.category)} · ${esc(item.city)}<br>
        Penjual: ${esc(item.seller?.display_name || "Pengguna PRELOVED")}<br>
        ${esc(stock.label)}</div>
      </div>
    </article>`;
}

function emptyCatalog(message = "Belum ada barang yang dijual.") {
  return `
    <section class="state-card">
      <h2>${esc(message)}</h2>
      <p class="muted">${configured
        ? "Katalog masih kosong. Jadilah penjual pertama dari Serang/Banten."
        : "Supabase belum terhubung, jadi katalog memang masih kosong. Ini bukan data contoh."}</p>
      <a class="btn orange" href="#/jual">Jual Barang</a>
    </section>`;
}

async function renderHome() {
  let items = [];
  let errorMessage = "";
  try {
    items = (await fetchListings()).slice(0, 8);
  } catch (error) {
    errorMessage = error.message;
  }

  app.innerHTML = `
    <section class="hero">
      <div>
        <span class="eyebrow">Mulai dari Serang, Banten</span>
        <h1>Barang Tak Terpakai, Jadi Rezeki!</h1>
        <p>Jual dan beli barang bekas dengan keadaan barang yang ditulis jujur oleh penjual: kondisi, lama pakai, minus, dan kelengkapannya.</p>
        <div class="actions">
          <a class="btn orange" href="#/katalog">Lihat Katalog</a>
          <a class="btn ghost" href="#/jual">Jual Barang</a>
        </div>
      </div>
      <div class="hero-logo">
        <img src="logo.svg?v=original-20261217" alt="Logo asli PRELOVED MARKET">
      </div>
    </section>

    <section class="section">
      <div class="section-head"><h2>Kategori</h2><a href="#/katalog">Semua barang →</a></div>
      <div class="categories">
        ${CATEGORIES.map(([name, icon]) => `
          <a class="category" href="#/katalog?kategori=${encodeURIComponent(name)}">
            <span aria-hidden="true">${icon}</span>${esc(name)}
          </a>`).join("")}
      </div>
    </section>

    <section class="section">
      <div class="section-head"><h2>Barang Terbaru</h2><a href="#/katalog">Lihat semua →</a></div>
      ${errorMessage ? `<div class="notice warn">Katalog belum bisa dimuat: ${esc(errorMessage)}</div>` : ""}
      ${items.length ? `<div class="grid">${items.map(listingCard).join("")}</div>` : emptyCatalog()}
    </section>

    <section class="section panel">
      <h2>Komisi yang jelas</h2>
      <p class="muted">Bila barang terjual lewat pesanan di aplikasi, komisi pemilik adalah <strong>10% dari harga barang</strong> dan penjual menerima <strong>90%</strong>. Ongkir tidak dipotong. Contoh harga ${rupiah(100000)}: komisi ${rupiah(10000)}, penjual menerima ${rupiah(90000)}.</p>
      <div class="notice warn"><strong>Pembayaran masih manual lewat rekening pemilik.</strong> Pembeli transfer total ke BCA ${OWNER_BANK.number} a.n. ${OWNER_BANK.holder}, admin mengonfirmasi, komisi 10% harga barang menjadi bagian pemilik, lalu 90% + ongkir + biaya pengemasan diteruskan ke rekening penjual. Belum otomatis: potongan otomatis baru bisa setelah payment gateway/escrow resmi terhubung.</div>
    </section>
    <footer class="footer">PRELOVED MARKET · Serang, Banten<br>Periksa keadaan barang dan sepakati pembayaran dengan aman.</footer>`;
}

async function renderCatalog(params) {
  const search = params.get("cari") || "";
  const category = params.get("kategori") || "";
  app.innerHTML = `<section class="state-card"><h1>Memuat katalog…</h1></section>`;

  let items = [];
  let errorMessage = "";
  try {
    items = await fetchListings({ search, category });
  } catch (error) {
    errorMessage = error.message;
  }

  app.innerHTML = `
    <section>
      <div class="section-head">
        <div><h1 style="margin:0">Katalog Barang Bekas</h1>
        <p class="muted">Semua listing wajib memuat deskripsi keadaan barang dari penjual.</p></div>
        <a class="btn orange" href="#/jual">+ Jual Barang</a>
      </div>
      <form class="toolbar" id="catalog-filter">
        <input name="cari" type="search" placeholder="Cari barang atau kota…" value="${esc(search)}" aria-label="Cari barang">
        <select name="kategori" aria-label="Filter kategori">
          <option value="">Semua kategori</option>
          ${CATEGORIES.map(([name]) => `<option ${name === category ? "selected" : ""}>${esc(name)}</option>`).join("")}
        </select>
      </form>
      ${errorMessage ? `<div class="notice warn">Katalog belum bisa dimuat: ${esc(errorMessage)}</div>` : ""}
      ${items.length ? `<div class="grid">${items.map(listingCard).join("")}</div>` : emptyCatalog("Tidak ada barang yang cocok.")}
    </section>`;

  document.querySelector("#catalog-filter").addEventListener("submit", (event) => {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const next = new URLSearchParams();
    if (data.get("cari")) next.set("cari", data.get("cari"));
    if (data.get("kategori")) next.set("kategori", data.get("kategori"));
    go(`/katalog${next.toString() ? `?${next}` : ""}`);
  });
  document.querySelector("#catalog-filter select").addEventListener("change", (event) => {
    event.currentTarget.form.requestSubmit();
  });
}

async function renderDetail(id) {
  if (!supabase) {
    app.innerHTML = emptyCatalog("Detail barang belum tersedia.");
    return;
  }
  app.innerHTML = `<section class="state-card"><h1>Memuat barang…</h1></section>`;

  const { data: item, error } = await supabase
    .from("listings")
    .select("*, seller:profiles!listings_seller_id_fkey(display_name,city,phone)")
    .eq("id", id)
    .maybeSingle();

  if (error || !item) {
    app.innerHTML = `<section class="state-card"><h1>Barang tidak ditemukan</h1>
      <p class="muted">${esc(error?.message || "Listing mungkin sudah dihapus atau disembunyikan.")}</p>
      <a class="btn" href="#/katalog">Kembali ke katalog</a></section>`;
    return;
  }

  const photos = item.photo_urls?.length ? item.photo_urls : [];
  const isOwner = session?.user?.id === item.seller_id;
  const isFavorite = favorites.has(item.id);
  const sim = commissionFor(item.price);
  const stock = stockInfo(item);

  app.innerHTML = `
    <article class="detail">
      <div class="gallery">
        <div class="gallery-main" id="gallery-main">
          ${photos[0] ? `<img src="${esc(photos[0])}" alt="${esc(item.title)}">` : "<span>Belum ada foto</span>"}
        </div>
        ${photos.length > 1 ? `<div class="thumbs">${photos.map((photo, index) => `
          <button type="button" data-photo="${esc(photo)}" class="${index === 0 ? "active" : ""}" aria-label="Foto ${index + 1}">
            <img src="${esc(photo)}" alt="">
          </button>`).join("")}</div>` : ""}
      </div>

      <div class="panel">
        <span class="badge">${esc(item.category)}</span>
        <span class="badge orange">${esc(item.condition_label)}</span>
        ${stock.soldOut ? `<span class="badge orange">Habis / Terjual</span>` : ""}
        <h1>${esc(item.title)}</h1>
        <div class="price" style="font-size:1.7rem">${rupiah(item.price)}</div>
        <p class="meta">${esc(item.city)} · Penjual ${esc(item.seller?.display_name || "Pengguna PRELOVED")}<br>
        <strong>${esc(stock.label)}</strong></p>
        <p style="white-space:pre-wrap;line-height:1.65">${esc(item.description || "Tidak ada deskripsi tambahan.")}</p>

        <section class="condition-box" aria-labelledby="condition-title">
          <h2 id="condition-title">Keadaan barang dari penjual</h2>
          <dl>
            <dt>Kondisi</dt><dd>${esc(item.condition_label)}</dd>
            <dt>Lama pemakaian</dt><dd>${esc(item.usage_duration)}</dd>
            <dt>Deskripsi keadaan</dt><dd>${esc(item.condition_description)}</dd>
            <dt>Minus / cacat</dt><dd>${esc(item.defects)}</dd>
            <dt>Kelengkapan</dt><dd>${esc(item.completeness)}</dd>
            <dt>Pernyataan</dt><dd>Penjual menyatakan keterangan keadaan barang di atas jujur.</dd>
          </dl>
        </section>

        <section class="condition-box shipping-box" aria-labelledby="shipping-title">
          <h2 id="shipping-title">Pengiriman &amp; pengemasan</h2>
          <dl>
            <dt>Dikirim dari</dt><dd>${esc(shippingOriginText(item))}</dd>
            <dt>Metode</dt><dd>${esc((item.shipping_methods || []).join(", ") || "Belum diatur penjual, tanyakan lewat chat")}</dd>
            ${item.weight_grams ? `<dt>Berat</dt><dd>${esc(item.weight_grams)} gram</dd>` : ""}
            ${dimensionsText(item) ? `<dt>Dimensi</dt><dd>${esc(dimensionsText(item))}</dd>` : ""}
            <dt>Pengemasan</dt><dd>${esc(item.packaging_description || "Belum dijelaskan penjual")}${item.packaging_fee ? ` · biaya pengemasan ${rupiah(item.packaging_fee)}` : " · tanpa biaya pengemasan"}</dd>
            ${item.processing_time ? `<dt>Waktu proses</dt><dd>${esc(item.processing_time)}</dd>` : ""}
            <dt>Ongkir</dt><dd>${esc(SHIPPING_PAYERS[item.shipping_payer] || SHIPPING_PAYERS.buyer)}. Ongkir diisi/dikonfirmasi manual saat pesan, belum ada hitung ongkir otomatis.</dd>
          </dl>
          <small>Alamat jalan penjual tidak ditampilkan publik demi privasi.</small>
        </section>

        <div class="notice">
          Rincian bila terjual lewat pesanan aplikasi: harga barang ${rupiah(sim.itemPrice)},
          komisi pemilik 10% ${rupiah(sim.commission)}, penjual menerima ${rupiah(sim.sellerAmount)}.
          Ongkir dan biaya pengemasan tidak dipotong. Pembeli transfer total ke rekening pemilik
          (BCA ${OWNER_BANK.number} a.n. ${OWNER_BANK.holder}), admin mengonfirmasi, lalu
          ${rupiah(sim.sellerAmount)} + ongkir + biaya pengemasan diteruskan ke rekening penjual.
          Masih manual, belum terpotong otomatis.
        </div>

        <div class="actions">
          ${isOwner ? `
            <a class="btn" href="#/jual/${esc(item.id)}">Edit Barang</a>
            <a class="btn ghost" href="#/dashboard">Dashboard Saya</a>` : `
            <button class="btn orange" id="chat-seller" type="button">Chat Penjual</button>
            ${stock.soldOut
              ? `<button class="btn" type="button" disabled>Habis / Terjual</button>`
              : `<button class="btn" id="create-order" type="button">Pesan &amp; Bayar Transfer</button>`}
            <button class="btn ghost" id="favorite" type="button">${isFavorite ? "♥ Tersimpan" : "♡ Favorit"}</button>`}
        </div>
      </div>
    </article>`;

  document.querySelectorAll("[data-photo]").forEach((button) => {
    button.addEventListener("click", () => {
      document.querySelector("#gallery-main").innerHTML =
        `<img src="${esc(button.dataset.photo)}" alt="${esc(item.title)}">`;
      document.querySelectorAll("[data-photo]").forEach((el) => el.classList.remove("active"));
      button.classList.add("active");
    });
  });

  document.querySelector("#favorite")?.addEventListener("click", async () => {
    if (!requireLogin()) return;
    const button = document.querySelector("#favorite");
    button.disabled = true;
    const result = favorites.has(item.id)
      ? await supabase.from("favorites").delete()
          .eq("user_id", session.user.id).eq("listing_id", item.id)
      : await supabase.from("favorites").insert({ user_id: session.user.id, listing_id: item.id });
    if (result.error) toast(result.error.message);
    else {
      await loadProfileAndFavorites();
      render();
    }
  });

  document.querySelector("#chat-seller")?.addEventListener("click", async () => {
    if (!requireLogin()) return;
    const { data: existing } = await supabase
      .from("conversations")
      .select("id")
      .eq("listing_id", item.id)
      .eq("buyer_id", session.user.id)
      .maybeSingle();
    const { data, error: chatError } = existing
      ? { data: existing, error: null }
      : await supabase
          .from("conversations")
          .insert({ listing_id: item.id, buyer_id: session.user.id, seller_id: item.seller_id })
          .select("id")
          .single();
    if (chatError) toast(chatError.message);
    else go(`/chat/${data.id}`);
  });

  document.querySelector("#create-order")?.addEventListener("click", () => {
    if (!requireLogin()) return;
    go(`/pesan/${item.id}`);
  });
}

function authShell(title, inner) {
  app.innerHTML = `
    <section class="panel form-wrap">
      <div style="text-align:center">
        <img class="auth-logo" src="logo.svg?v=original-20261217" alt="" width="112" height="112">
        <h1>${esc(title)}</h1>
      </div>
      ${configured ? "" : `<div class="notice warn"><strong>Belum terhubung ke Supabase.</strong> Form ini belum bisa dipakai sampai config.js diisi.</div>`}
      ${inner}
    </section>`;
}

function renderLogin() {
  authShell("Masuk", `
    <form id="login-form">
      <div class="field"><label for="email">Email</label>
        <input id="email" name="email" type="email" autocomplete="email" required></div>
      <div class="field"><label for="password">Kata sandi</label>
        <input id="password" name="password" type="password" autocomplete="current-password" required></div>
      <button class="btn" type="submit" ${configured ? "" : "disabled"}>Masuk</button>
    </form>
    <p class="muted">Belum punya akun? <a href="#/daftar">Daftar</a> · <a href="#/lupa-kata-sandi">Lupa kata sandi?</a></p>`);

  document.querySelector("#login-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    if (!requireConnection()) return;
    const data = new FormData(event.currentTarget);
    const { error } = await supabase.auth.signInWithPassword({
      email: data.get("email"),
      password: data.get("password"),
    });
    if (error) toast(error.message);
    else {
      toast("Berhasil masuk.");
      go(sessionStorage.getItem("preloved-next") || "/akun");
      sessionStorage.removeItem("preloved-next");
    }
  });
}

function renderRegister() {
  authShell("Daftar Akun", `
    <form id="register-form">
      <div class="field"><label for="display_name">Nama tampilan</label>
        <input id="display_name" name="display_name" autocomplete="name" required></div>
      <div class="field"><label for="email">Email</label>
        <input id="email" name="email" type="email" autocomplete="email" required></div>
      <div class="field"><label for="password">Kata sandi</label>
        <input id="password" name="password" type="password" autocomplete="new-password" minlength="8" required>
        <small>Minimal 8 karakter. Jangan kirim kata sandi ini ke siapa pun, termasuk Muse.</small></div>
      <button class="btn orange" type="submit" ${configured ? "" : "disabled"}>Daftar</button>
    </form>
    <p class="muted">Sudah punya akun? <a href="#/masuk">Masuk</a></p>`);

  document.querySelector("#register-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    if (!requireConnection()) return;
    const data = new FormData(event.currentTarget);
    const { data: result, error } = await supabase.auth.signUp({
      email: data.get("email"),
      password: data.get("password"),
      options: {
        data: { display_name: data.get("display_name") },
        emailRedirectTo: `${location.origin}${location.pathname}`,
      },
    });
    if (error) toast(error.message);
    else if (!result.session) {
      toast("Pendaftaran diterima. Buka email dan klik tautan konfirmasi, lalu masuk.");
      go("/masuk");
    } else {
      toast("Akun dibuat dan kamu sudah masuk.");
      go("/akun");
    }
  });
}

function renderForgotPassword() {
  authShell("Lupa Kata Sandi", `
    <form id="forgot-form">
      <div class="field"><label for="email">Email akun</label>
        <input id="email" name="email" type="email" autocomplete="email" required></div>
      <button class="btn" type="submit" ${configured ? "" : "disabled"}>Kirim Tautan Reset</button>
    </form>
    <p class="muted"><a href="#/masuk">Kembali masuk</a></p>`);

  document.querySelector("#forgot-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    if (!requireConnection()) return;
    const data = new FormData(event.currentTarget);
    const { error } = await supabase.auth.resetPasswordForEmail(data.get("email"), {
      redirectTo: `${location.origin}${location.pathname}#/kata-sandi-baru`,
    });
    toast(error ? error.message : "Bila email terdaftar, tautan reset sudah dikirim.");
  });
}

function renderNewPassword() {
  authShell("Kata Sandi Baru", `
    <form id="new-password-form">
      <div class="field"><label for="password">Kata sandi baru</label>
        <input id="password" name="password" type="password" autocomplete="new-password" minlength="8" required></div>
      <button class="btn" type="submit" ${configured ? "" : "disabled"}>Simpan Kata Sandi</button>
    </form>`);

  document.querySelector("#new-password-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    if (!requireConnection()) return;
    const data = new FormData(event.currentTarget);
    const { error } = await supabase.auth.updateUser({ password: data.get("password") });
    if (error) toast(error.message);
    else {
      toast("Kata sandi diperbarui.");
      go("/akun");
    }
  });
}

async function uploadPhotos(files) {
  const urls = [];
  for (const file of [...files].slice(0, 6)) {
    if (!file.type.startsWith("image/")) continue;
    if (file.size > 5 * 1024 * 1024) {
      throw new Error(`Foto ${file.name} lebih dari 5 MB. Kecilkan dulu fotonya.`);
    }
    const safeName = file.name.toLowerCase().replace(/[^a-z0-9.]+/g, "-");
    const path = `${session.user.id}/${Date.now()}-${crypto.randomUUID()}-${safeName}`;
    const { error } = await supabase.storage
      .from("listing-photos")
      .upload(path, file, { contentType: file.type, upsert: false });
    if (error) throw error;
    const { data } = supabase.storage.from("listing-photos").getPublicUrl(path);
    urls.push(data.publicUrl);
  }
  return urls;
}

async function renderSell(editId = "") {
  if (!configured) {
    app.innerHTML = `<section class="panel form-wrap">
      <h1>Jual Barang</h1>
      <div class="notice warn"><strong>Belum terhubung ke Supabase.</strong>
      Formulir jual belum bisa menyimpan barang sampai config.js diisi dan schema.sql dijalankan.</div>
      <p class="muted">Nanti setiap listing wajib mengisi kondisi, lama pemakaian, deskripsi keadaan, minus/cacat, kelengkapan, dan pernyataan kejujuran.</p>
    </section>`;
    return;
  }
  if (!requireLogin()) return;

  let item = null;
  if (editId) {
    const { data, error } = await supabase.from("listings").select("*").eq("id", editId).maybeSingle();
    if (error || !data || data.seller_id !== session.user.id) {
      app.innerHTML = `<section class="state-card"><h1>Listing tidak bisa diedit</h1>
        <a class="btn" href="#/dashboard">Dashboard Saya</a></section>`;
      return;
    }
    item = data;
    const { data: privateRow } = await supabase
      .from("listing_shipping_private")
      .select("origin_address")
      .eq("listing_id", editId)
      .maybeSingle();
    item.origin_address = privateRow?.origin_address || "";
  }

  const value = (key, fallback = "") => esc(item?.[key] ?? fallback);
  app.innerHTML = `
    <section class="panel form-wrap">
      <h1>${item ? "Edit Barang" : "Jual Barang Bekas"}</h1>
      <p class="muted">Tulis keadaan barang sejujur-jujurnya. Pembeli melihat kotak keadaan ini sebelum chat.</p>
      <form id="sell-form" novalidate>
        <div class="field"><label for="title">Judul barang *</label>
          <input id="title" name="title" maxlength="120" required value="${value("title")}"></div>
        <div class="two-col">
          <div class="field"><label for="category">Kategori *</label>
            <select id="category" name="category" required>
              ${CATEGORIES.map(([name]) => `<option ${item?.category === name ? "selected" : ""}>${esc(name)}</option>`).join("")}
            </select></div>
          <div class="field"><label for="city">Kota *</label>
            <input id="city" name="city" required value="${value("city", profile?.city || "Serang")}"></div>
        </div>
        <div class="field"><label for="price">Harga barang (Rp) *</label>
          <input id="price" name="price" type="number" min="1" step="1" inputmode="numeric" required value="${value("price")}">
          <small>Harga barang saja, belum ongkir.</small></div>
        <div class="field"><label for="stock_quantity">Jumlah barang (stok) *</label>
          <input id="stock_quantity" name="stock_quantity" type="number" min="${Math.max(1, Math.round(Number(item?.sold_count) || 0))}" step="1" inputmode="numeric" required value="${value("stock_quantity", 1)}">
          <small>Barang bekas biasanya hanya 1. Jumlah terjual dihitung sistem setelah pembayaran dikonfirmasi admin${item?.sold_count ? `; barang ini sudah terjual ${esc(item.sold_count)}, sisa ${esc(stockInfo(item).remaining)}` : ""}.</small></div>
        <div class="simulation" aria-live="polite">
          <strong>Simulasi bila terjual lewat pesanan aplikasi</strong>
          <dl>
            <dt>Harga barang</dt><dd id="sim-price">${rupiah(item?.price || 0)}</dd>
            <dt>Komisi pemilik 10%</dt><dd id="sim-commission">${rupiah(commissionFor(item?.price || 0).commission)}</dd>
            <dt>Penjual menerima 90%</dt><dd id="sim-seller">${rupiah(commissionFor(item?.price || 0).sellerAmount)}</dd>
          </dl>
          <small>Ongkir dan biaya pengemasan tidak dipotong. Pembeli transfer total ke rekening pemilik, admin mengonfirmasi, lalu 90% + ongkir + kemas diteruskan ke rekeningmu. Masih manual, belum otomatis.</small>
        </div>
        <div class="field"><label for="description">Deskripsi barang</label>
          <textarea id="description" name="description">${value("description")}</textarea></div>
        <div class="field"><label for="photos">Foto barang (maksimal 6, tiap foto maks. 5 MB)</label>
          <input id="photos" name="photos" type="file" accept="image/*" multiple>
          <small>${item?.photo_urls?.length ? `Sudah ada ${item.photo_urls.length} foto. Foto baru akan ditambahkan.` : "Foto jelas dari beberapa sisi membantu pembeli."}</small></div>

        <h2>Keadaan barang wajib</h2>
        <div class="field"><label for="condition_label">Kondisi *</label>
          <select id="condition_label" name="condition_label" required>
            <option value="">Pilih kondisi</option>
            ${CONDITIONS.map((name) => `<option ${item?.condition_label === name ? "selected" : ""}>${esc(name)}</option>`).join("")}
          </select></div>
        <div class="field"><label for="usage_duration">Lama pemakaian *</label>
          <input id="usage_duration" name="usage_duration" required
            placeholder="Contoh: dipakai sekitar 8 bulan" value="${value("usage_duration")}"></div>
        <div class="field"><label for="condition_description">Deskripsi keadaan *</label>
          <textarea id="condition_description" name="condition_description" required
            placeholder="Jelaskan fungsi, tampilan, dan riwayat pemakaian barang.">${value("condition_description")}</textarea></div>
        <div class="field"><label for="defects">Minus / cacat *</label>
          <textarea id="defects" name="defects" required
            placeholder="Tulis semua minus. Bila tidak ada, tulis: Tidak ada minus yang diketahui.">${value("defects")}</textarea></div>
        <div class="field"><label for="completeness">Kelengkapan *</label>
          <textarea id="completeness" name="completeness" required
            placeholder="Contoh: unit, kabel, dus. Charger tidak termasuk.">${value("completeness")}</textarea></div>
        <label class="check">
          <input type="checkbox" name="honesty_statement" ${item?.honesty_statement ? "checked" : ""}>
          <span>Saya menyatakan keterangan keadaan barang di atas jujur dan sesuai barang yang akan dikirim. *</span>
        </label>

        <h2>Pengiriman &amp; pengemasan</h2>
        <p class="muted">Barang dikirim dari alamat penjual ke alamat pembeli. Yang tampil publik hanya kota dan kecamatan; alamat jalanmu disimpan privat dan tidak ditampilkan di katalog/detail.</p>
        <div class="two-col">
          <div class="field"><label for="origin_city">Kota/kabupaten asal *</label>
            <input id="origin_city" name="origin_city" required value="${value("city", profile?.city || "Serang")}"></div>
          <div class="field"><label for="origin_district">Kecamatan asal *</label>
            <input id="origin_district" name="origin_district" required
              placeholder="Contoh: Cipocok Jaya" value="${value("origin_district")}"></div>
        </div>
        <div class="field"><label for="origin_address">Alamat jalan asal (opsional, privat)</label>
          <textarea id="origin_address" name="origin_address"
            placeholder="Jalan, nomor rumah, RT/RW. Hanya kamu dan admin yang bisa melihatnya.">${value("origin_address")}</textarea>
          <small>Untuk keperluan pengirimanmu sendiri. Tidak ditampilkan ke pembeli.</small></div>
        <div class="field"><span style="font-weight:750">Metode pengiriman *</span>
          <div class="check-grid">
            ${SHIPPING_METHODS.map((name) => `
              <label class="check small-check">
                <input type="checkbox" name="shipping_methods" value="${esc(name)}"
                  ${(item?.shipping_methods || []).includes(name) ? "checked" : ""}>
                <span>${esc(name)}</span>
              </label>`).join("")}
          </div></div>
        <div class="two-col">
          <div class="field"><label for="weight_grams">Berat barang (gram)</label>
            <input id="weight_grams" name="weight_grams" type="number" min="1" step="1" inputmode="numeric"
              placeholder="Contoh: 500" value="${value("weight_grams")}">
            <small>Dianjurkan diisi agar ongkir mudah diperkirakan.</small></div>
          <div class="field"><label>Dimensi P × L × T (cm)</label>
            <div class="three-col">
              <input name="length_cm" type="number" min="0" step="0.1" inputmode="decimal" placeholder="P" aria-label="Panjang cm" value="${value("length_cm")}">
              <input name="width_cm" type="number" min="0" step="0.1" inputmode="decimal" placeholder="L" aria-label="Lebar cm" value="${value("width_cm")}">
              <input name="height_cm" type="number" min="0" step="0.1" inputmode="decimal" placeholder="T" aria-label="Tinggi cm" value="${value("height_cm")}">
            </div></div>
        </div>
        <div class="field"><label for="packaging_description">Pengemasan *</label>
          <textarea id="packaging_description" name="packaging_description" required
            placeholder="Contoh: dibungkus bubble wrap lalu kardus, diberi label fragile.">${value("packaging_description")}</textarea></div>
        <div class="two-col">
          <div class="field"><label for="packaging_fee">Biaya pengemasan (Rp)</label>
            <input id="packaging_fee" name="packaging_fee" type="number" min="0" step="1" inputmode="numeric"
              value="${value("packaging_fee", 0)}">
            <small>Isi 0 bila gratis. Biaya ini ikut total pesanan, tidak kena komisi.</small></div>
          <div class="field"><label for="processing_time">Waktu proses kirim</label>
            <input id="processing_time" name="processing_time"
              placeholder="Contoh: 1-2 hari kerja" value="${value("processing_time")}"></div>
        </div>
        <div class="field"><label for="shipping_payer">Ongkir ditanggung *</label>
          <select id="shipping_payer" name="shipping_payer" required>
            ${Object.entries(SHIPPING_PAYERS).map(([key, label]) =>
              `<option value="${key}" ${(item?.shipping_payer || "buyer") === key ? "selected" : ""}>${esc(label)}</option>`).join("")}
          </select>
          <small>Belum ada hitung ongkir otomatis; ongkir diisi/dikonfirmasi manual saat pembeli pesan.</small></div>

        <div class="notice" id="payout-reminder" style="margin-top:16px">
          <strong>Rekening pencairan:</strong> barang boleh diterbitkan dulu, tetapi pesanan
          baru bisa dibuat setelah kamu mengisi rekening pencairan di
          <a href="#/profil">menu Profil</a>. Nomor rekeningmu privat, tidak tampil ke pembeli.
        </div>
        <div class="field" style="margin-top:16px"><label for="status">Status</label>
          <select id="status" name="status">
            <option value="active" ${item?.status === "active" ? "selected" : ""}>Terbitkan</option>
            <option value="draft" ${item?.status === "draft" ? "selected" : ""}>Simpan draf</option>
            <option value="sold" ${item?.status === "sold" ? "selected" : ""}>Sudah terjual</option>
          </select></div>
        <div id="sell-errors" class="notice warn" hidden></div>
        <div class="actions">
          <button class="btn orange" type="submit">${item ? "Simpan Perubahan" : "Terbitkan Barang"}</button>
          <a class="btn ghost" href="#/dashboard">Batal</a>
        </div>
      </form>
    </section>`;

  const priceInput = document.querySelector("#price");
  const updateSimulation = () => {
    const sim = commissionFor(priceInput.value);
    document.querySelector("#sim-price").textContent = rupiah(sim.itemPrice);
    document.querySelector("#sim-commission").textContent = rupiah(sim.commission);
    document.querySelector("#sim-seller").textContent = rupiah(sim.sellerAmount);
  };
  priceInput.addEventListener("input", updateSimulation);

  document.querySelector("#sell-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    const payload = {
      seller_id: session.user.id,
      title: String(data.get("title") || "").trim(),
      category: String(data.get("category") || ""),
      city: String(data.get("city") || "").trim(),
      price: Math.round(Number(data.get("price")) || 0),
      stock_quantity: Math.round(Number(data.get("stock_quantity")) || 0),
      description: String(data.get("description") || "").trim(),
      condition_label: String(data.get("condition_label") || ""),
      usage_duration: String(data.get("usage_duration") || "").trim(),
      condition_description: String(data.get("condition_description") || "").trim(),
      defects: String(data.get("defects") || "").trim(),
      completeness: String(data.get("completeness") || "").trim(),
      honesty_statement: data.get("honesty_statement") === "on",
      status: String(data.get("status") || "active"),
      city: String(data.get("origin_city") || data.get("city") || "").trim(),
      origin_district: String(data.get("origin_district") || "").trim(),
      shipping_methods: data.getAll("shipping_methods").map(String),
      weight_grams: data.get("weight_grams") ? Math.round(Number(data.get("weight_grams"))) : null,
      length_cm: data.get("length_cm") ? Number(data.get("length_cm")) : null,
      width_cm: data.get("width_cm") ? Number(data.get("width_cm")) : null,
      height_cm: data.get("height_cm") ? Number(data.get("height_cm")) : null,
      packaging_description: String(data.get("packaging_description") || "").trim(),
      packaging_fee: Math.max(0, Math.round(Number(data.get("packaging_fee")) || 0)),
      processing_time: String(data.get("processing_time") || "").trim(),
      shipping_payer: String(data.get("shipping_payer") || "buyer"),
    };
    const originAddress = String(data.get("origin_address") || "").trim();

    const errors = [...validateConditionFields(payload), ...validateShippingFields(payload), ...validateStockFields(payload)];
    if (item?.sold_count && payload.stock_quantity < item.sold_count) {
      errors.push(`Stok tidak boleh lebih kecil dari jumlah yang sudah terjual (${item.sold_count}).`);
    }
    if (payload.title.length < 3) errors.unshift("Judul minimal 3 karakter.");
    if (!payload.city) errors.unshift("Isi kota.");
    if (payload.price <= 0) errors.unshift("Harga harus lebih dari Rp0.");

    const errorBox = document.querySelector("#sell-errors");
    if (errors.length) {
      errorBox.hidden = false;
      errorBox.innerHTML = `<strong>Periksa lagi:</strong><br>${errors.map(esc).join("<br>")}`;
      errorBox.scrollIntoView({ behavior: "smooth", block: "center" });
      return;
    }

    const submit = form.querySelector("[type=submit]");
    submit.disabled = true;
    submit.textContent = "Menyimpan…";
    try {
      const newPhotos = await uploadPhotos(data.get("photos") ? form.photos.files : []);
      payload.photo_urls = [...(item?.photo_urls || []), ...newPhotos].slice(0, 6);

      let result = item
        ? await supabase.from("listings").update(payload).eq("id", item.id).select("id").single()
        : await supabase.from("listings").insert(payload).select("id").single();
      let shippingSaved = true;
      if (result.error && isMissingShippingColumn(result.error)) {
        // Migration stok/pengiriman belum dijalankan: simpan listing
        // tanpa kolom baru. Coba lepas stok dulu agar data pengiriman
        // tetap tersimpan bila hanya migration stok yang belum jalan.
        shippingSaved = false;
        const { stock_quantity, ...withoutStock } = payload;
        result = item
          ? await supabase.from("listings").update(withoutStock).eq("id", item.id).select("id").single()
          : await supabase.from("listings").insert(withoutStock).select("id").single();
        if (result.error && isMissingShippingColumn(result.error)) {
          const {
            origin_district, shipping_methods, weight_grams, length_cm, width_cm,
            height_cm, packaging_description, packaging_fee, processing_time,
            shipping_payer, ...legacyPayload
          } = withoutStock;
          result = item
            ? await supabase.from("listings").update(legacyPayload).eq("id", item.id).select("id").single()
            : await supabase.from("listings").insert(legacyPayload).select("id").single();
        }
      }
      if (result.error) throw result.error;
      if (shippingSaved && originAddress) {
        const { error: privateError } = await supabase
          .from("listing_shipping_private")
          .upsert({
            listing_id: result.data.id,
            seller_id: session.user.id,
            origin_address: originAddress,
          });
        if (privateError && !isMissingShippingColumn(privateError)) throw privateError;
        if (privateError) shippingSaved = false;
      }
      if (!shippingSaved) {
        toast("Barang tersimpan, tetapi data stok/pengiriman belum bisa disimpan: migration-nya belum dijalankan di Supabase.");
      }
      toast(item ? "Perubahan tersimpan." : "Barang berhasil diterbitkan.");
      go(`/barang/${result.data.id}`);
    } catch (error) {
      toast(error.message);
      submit.disabled = false;
      submit.textContent = item ? "Simpan Perubahan" : "Terbitkan Barang";
    }
  });
}

async function renderCheckout(listingId) {
  if (!configured) {
    app.innerHTML = emptyCatalog("Pesanan belum tersedia.");
    return;
  }
  if (!requireLogin()) return;
  app.innerHTML = `<section class="state-card"><h1>Memuat pesanan…</h1></section>`;
  const { data: item, error } = await supabase
    .from("listings")
    .select("*, seller:profiles!listings_seller_id_fkey(display_name,city)")
    .eq("id", listingId)
    .maybeSingle();
  if (error || !item) {
    app.innerHTML = `<section class="state-card"><h1>Barang tidak ditemukan</h1>
      <a class="btn" href="#/katalog">Kembali ke katalog</a></section>`;
    return;
  }
  if (item.seller_id === session.user.id) {
    app.innerHTML = `<section class="state-card"><h1>Ini barangmu sendiri</h1>
      <a class="btn" href="#/dashboard">Dashboard Saya</a></section>`;
    return;
  }
  const stock = stockInfo(item);
  if (stock.soldOut) {
    app.innerHTML = `<section class="state-card"><h1>Barang sudah habis</h1>
      <p class="muted">${esc(item.title)} · ${esc(stock.label)}. Pesanan baru tidak bisa dibuat.</p>
      <a class="btn" href="#/katalog">Kembali ke katalog</a></section>`;
    return;
  }
  let sellerReady = null;
  const { data: readyData, error: readyError } = await supabase
    .rpc("seller_ready_for_payment", { p_seller_id: item.seller_id });
  if (!readyError) sellerReady = readyData === true;
  const methods = item.shipping_methods?.length ? item.shipping_methods : SHIPPING_METHODS;
  const payer = item.shipping_payer || "buyer";
  const totals = orderTotals(item.price, 0, item.packaging_fee || 0);

  app.innerHTML = `
    <section class="panel form-wrap">
      <h1>Pesanan &amp; Pengiriman</h1>
      <p class="muted"><strong>${esc(item.title)}</strong> · ${rupiah(item.price)} · ${esc(stock.label)}<br>
      Dikirim dari ${esc(shippingOriginText(item))} ke alamatmu.
      Pengemasan: ${esc(item.packaging_description || "belum dijelaskan penjual")}.
      ${esc(SHIPPING_PAYERS[payer] || "")}.</p>
      ${sellerReady === false ? `<div class="notice warn"><strong>Penjual belum mengisi rekening pencairan.</strong>
      Pesanan belum bisa dibuat. Minta penjual melengkapinya di menu Profil, atau tanyakan lewat chat.</div>` : ""}
      ${sellerReady === null ? `<div class="notice warn"><strong>Migration pembayaran belum dijalankan di Supabase.</strong>
      Pesanan tetap bisa dicatat, tetapi instruksi transfer dan status pembayaran baru aktif setelah migration dijalankan.</div>` : ""}
      <div class="notice warn"><strong>Belum ada hitung ongkir otomatis.</strong>
      Isi ongkir hasil kesepakatan/cek manual ke kurir.</div>
      <div class="notice">
        <strong>Cara bayar (manual):</strong> setelah pesanan dibuat, transfer <strong>total</strong> ke
        <strong>${OWNER_BANK.bank} ${OWNER_BANK.number} a.n. ${OWNER_BANK.holder}</strong> (rekening pemilik),
        tulis berita transfer kode pesanan yang muncul di menu Pesanan, lalu tekan
        “Saya Sudah Transfer”. Admin mengonfirmasi uang masuk, komisi 10% harga barang
        menjadi bagian pemilik, dan sisanya diteruskan ke rekening penjual.
        Belum terpotong otomatis karena payment gateway resmi belum terhubung.
      </div>
      <form id="checkout-form" novalidate style="margin-top:16px">
        <div class="two-col">
          <div class="field"><label>Nama penerima *</label>
            <input name="recipient_name" required autocomplete="name"></div>
          <div class="field"><label>Nomor HP penerima *</label>
            <input name="recipient_phone" required inputmode="tel" autocomplete="tel" placeholder="08…"></div>
        </div>
        <div class="field"><label>Alamat tujuan lengkap *</label>
          <textarea name="destination_address" required
            placeholder="Jalan, nomor rumah, RT/RW, kelurahan"></textarea>
          <small>Alamat ini hanya dilihat kamu, penjual barang ini, dan admin.</small></div>
        <div class="two-col">
          <div class="field"><label>Kota/kabupaten tujuan *</label>
            <input name="destination_city" required></div>
          <div class="field"><label>Kecamatan tujuan *</label>
            <input name="destination_district" required></div>
        </div>
        <div class="two-col">
          <div class="field"><label>Kode pos</label>
            <input name="postal_code" inputmode="numeric" autocomplete="postal-code"></div>
          <div class="field"><label>Metode pengiriman *</label>
            <select name="shipping_method" required>
              ${methods.map((name) => `<option>${esc(name)}</option>`).join("")}
            </select></div>
        </div>
        <div class="field"><label>Catatan untuk penjual</label>
          <textarea name="delivery_note" placeholder="Contoh: titip di satpam bila tidak ada orang."></textarea></div>
        <div class="field"><label>Ongkir (Rp) ${payer === "seller" ? "— gratis dari penjual" : "*"}</label>
          <input id="shipping-amount" name="shipping_amount" type="number" min="0" step="1" inputmode="numeric"
            value="0" ${payer === "seller" ? "disabled" : ""}>
          <small>${payer === "seller"
            ? "Penjual menanggung ongkir, jadi ongkir tercatat Rp0."
            : "Isi ongkir manual yang sudah disepakati/dicek. Bila belum tahu, sepakati dulu lewat chat."}</small></div>
        <div class="simulation" aria-live="polite">
          <strong>Rincian pesanan manual</strong>
          <dl>
            <dt>Harga barang</dt><dd>${rupiah(totals.itemPrice)}</dd>
            <dt>Ongkir</dt><dd id="co-shipping">${rupiah(totals.shipping)}</dd>
            <dt>Biaya pengemasan</dt><dd>${rupiah(totals.packaging)}</dd>
            <dt>Total transfer ke rekening pemilik</dt><dd id="co-total">${rupiah(totals.total)}</dd>
            <dt>Komisi pemilik 10% (dari harga barang)</dt><dd>${rupiah(totals.commission)}</dd>
            <dt>Diteruskan ke penjual (90% + ongkir + kemas)</dt><dd id="co-payout">${rupiah(totals.payout)}</dd>
          </dl>
          <small>Ongkir dan biaya pengemasan tidak kena komisi.</small>
        </div>
        <div id="checkout-errors" class="notice warn" hidden></div>
        <div class="actions">
          <button class="btn orange" type="submit" ${sellerReady === false ? "disabled" : ""}>Buat Pesanan &amp; Lihat Instruksi Transfer</button>
          <a class="btn ghost" href="#/barang/${esc(item.id)}">Batal</a>
        </div>
      </form>
    </section>`;

  const shippingInput = document.querySelector("#shipping-amount");
  shippingInput?.addEventListener("input", () => {
    const next = orderTotals(item.price, shippingInput.value, item.packaging_fee || 0);
    document.querySelector("#co-shipping").textContent = rupiah(next.shipping);
    document.querySelector("#co-total").textContent = rupiah(next.total);
    document.querySelector("#co-payout").textContent = rupiah(next.payout);
  });

  document.querySelector("#checkout-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    const payload = {
      listing_id: item.id,
      buyer_id: session.user.id,
      recipient_name: String(data.get("recipient_name") || "").trim(),
      recipient_phone: String(data.get("recipient_phone") || "").trim(),
      destination_address: String(data.get("destination_address") || "").trim(),
      destination_city: String(data.get("destination_city") || "").trim(),
      destination_district: String(data.get("destination_district") || "").trim(),
      postal_code: String(data.get("postal_code") || "").trim(),
      delivery_note: String(data.get("delivery_note") || "").trim(),
      shipping_method: String(data.get("shipping_method") || ""),
      shipping_amount: payer === "seller"
        ? 0
        : Math.max(0, Math.round(Number(data.get("shipping_amount")) || 0)),
    };
    const errors = [];
    if (payload.recipient_name.length < 2) errors.push("Isi nama penerima.");
    if (payload.recipient_phone.replace(/\D/g, "").length < 9) errors.push("Isi nomor HP penerima yang benar.");
    if (payload.destination_address.length < 10) errors.push("Alamat tujuan harus lengkap.");
    if (!payload.destination_city) errors.push("Isi kota/kabupaten tujuan.");
    if (!payload.destination_district) errors.push("Isi kecamatan tujuan.");
    if (!payload.shipping_method) errors.push("Pilih metode pengiriman.");
    const errorBox = document.querySelector("#checkout-errors");
    if (errors.length) {
      errorBox.hidden = false;
      errorBox.innerHTML = `<strong>Periksa lagi:</strong><br>${errors.map(esc).join("<br>")}`;
      return;
    }
    const submit = form.querySelector("[type=submit]");
    submit.disabled = true;
    submit.textContent = "Menyimpan pesanan…";
    let { error: orderError } = await supabase.from("orders").insert(payload);
    if (orderError && isMissingShippingColumn(orderError)) {
      const fallback = await supabase.from("orders").insert({
        listing_id: item.id,
        buyer_id: session.user.id,
      });
      orderError = fallback.error;
      if (!orderError) {
        toast("Pesanan tercatat, tetapi alamat pengiriman belum tersimpan: migration pengiriman belum dijalankan di Supabase.");
        go("/pesanan");
        return;
      }
    }
    if (orderError) {
      toast(orderError.message);
      submit.disabled = false;
      submit.textContent = "Buat Pesanan & Lihat Instruksi Transfer";
    } else {
      toast("Pesanan tercatat. Transfer total ke rekening pemilik sesuai instruksi di menu Pesanan.");
      go("/pesanan");
    }
  });
}

function accountTabs(active) {
  const tabs = [
    ["/dashboard", "Dashboard"],
    ["/favorit", "Favorit"],
    ["/chat", "Chat"],
    ["/pesanan", "Pesanan"],
    ["/profil", "Profil"],
  ];
  if (profile?.role === "admin") tabs.push(["/admin", "Admin"]);
  return `<nav class="tabs">${tabs.map(([path, label]) =>
    `<a class="${active === path ? "active" : ""}" href="#${path}">${label}</a>`).join("")}
    <button id="logout" type="button">Keluar</button></nav>`;
}

function bindLogout() {
  document.querySelector("#logout")?.addEventListener("click", async () => {
    await supabase.auth.signOut();
    toast("Sudah keluar.");
    go("/");
  });
}

async function renderDashboard() {
  if (!configured) return renderSell();
  if (!requireLogin()) return;
  app.innerHTML = `<section class="state-card"><h1>Memuat dashboard…</h1></section>`;

  const [{ data: items, error }, { data: orders }] = await Promise.all([
    supabase.from("listings").select("*").eq("seller_id", session.user.id)
      .order("created_at", { ascending: false }),
    supabase.from("orders").select("*").eq("seller_id", session.user.id),
  ]);
  if (error) {
    app.innerHTML = `<section class="state-card"><h1>Dashboard belum bisa dimuat</h1><p>${esc(error.message)}</p></section>`;
    return;
  }

  const confirmed = (orders || []).filter((order) =>
    ["terkonfirmasi", "manual_confirmed"].includes(order.payment_status));
  const payoutPending = confirmed
    .filter((order) => order.payout_status === "pending")
    .reduce((sum, order) => sum + (order.payout_amount
      || order.seller_amount + order.shipping_amount + (order.packaging_fee || 0)), 0);
  const payoutPaid = (orders || [])
    .filter((order) => order.payout_status === "paid")
    .reduce((sum, order) => sum + (order.payout_amount
      || order.seller_amount + order.shipping_amount + (order.packaging_fee || 0)), 0);
  const totalSales = confirmed.reduce((sum, order) => sum + order.item_price, 0);
  const totalCommission = confirmed.reduce((sum, order) => sum + order.commission_amount, 0);
  const totalSeller = confirmed.reduce((sum, order) => sum + order.seller_amount, 0);

  app.innerHTML = `
    <section>
      <h1>Dashboard Penjual</h1>
      ${accountTabs("/dashboard")}
      <div class="stats">
        <div class="stat">Penjualan terkonfirmasi admin<strong>${rupiah(totalSales)}</strong></div>
        <div class="stat">Komisi pemilik 10%<strong>${rupiah(totalCommission)}</strong></div>
        <div class="stat">Penerimaan penjual 90%<strong>${rupiah(totalSeller)}</strong></div>
        <div class="stat">Menunggu diteruskan ke rekeningmu<strong>${rupiah(payoutPending)}</strong></div>
        <div class="stat">Sudah diteruskan ke rekeningmu<strong>${rupiah(payoutPaid)}</strong></div>
      </div>
      <div class="section-head"><h2>Barang Saya</h2><a class="btn orange" href="#/jual">+ Jual Barang</a></div>
      ${items?.length ? `<div class="list">${items.map((item) => `
        <article class="list-item">
          <div>
            <span class="badge">${esc(item.status)}</span>
            ${stockInfo(item).soldOut ? `<span class="badge orange">Habis / Terjual</span>` : ""}
            <h3>${esc(item.title)}</h3>
            <div class="price">${rupiah(item.price)}</div>
            <div class="meta">${esc(item.condition_label)} · ${esc(item.city)}<br>
            ${esc(stockInfo(item).label)}</div>
          </div>
          <div class="actions" style="margin:0">
            <a class="btn small ghost" href="#/barang/${esc(item.id)}">Lihat</a>
            <a class="btn small" href="#/jual/${esc(item.id)}">Edit</a>
            <button class="btn small danger" data-delete="${esc(item.id)}" type="button">Hapus</button>
          </div>
        </article>`).join("")}</div>`
      : `<section class="state-card"><h2>Belum ada barang</h2><p class="muted">Mulai jual barang tak terpakai dari rumahmu.</p><a class="btn orange" href="#/jual">Jual Barang</a></section>`}
    </section>`;
  bindLogout();

  document.querySelectorAll("[data-delete]").forEach((button) => {
    button.addEventListener("click", async () => {
      if (!confirm("Hapus listing ini?")) return;
      const { error: deleteError } = await supabase.from("listings")
        .delete().eq("id", button.dataset.delete);
      if (deleteError) toast(deleteError.message);
      else render();
    });
  });
}

async function renderFavorites() {
  if (!configured) {
    app.innerHTML = emptyCatalog("Favorit belum tersedia.");
    return;
  }
  if (!requireLogin()) return;
  const ids = [...favorites];
  let items = [];
  if (ids.length) {
    const { data, error } = await supabase.from("listings")
      .select("*, seller:profiles!listings_seller_id_fkey(display_name,city)")
      .in("id", ids);
    if (error) toast(error.message);
    items = data || [];
  }
  app.innerHTML = `<section><h1>Favorit</h1>${accountTabs("/favorit")}
    ${items.length ? `<div class="grid">${items.map(listingCard).join("")}</div>`
      : `<section class="state-card"><h2>Belum ada favorit</h2><a class="btn" href="#/katalog">Lihat Katalog</a></section>`}
  </section>`;
  bindLogout();
}

async function renderProfile() {
  if (!configured) {
    app.innerHTML = emptyCatalog("Profil belum tersedia.");
    return;
  }
  if (!requireLogin()) return;
  const { data: payoutAccount, error: payoutError } = await supabase
    .from("seller_payout_accounts")
    .select("*")
    .eq("user_id", session.user.id)
    .maybeSingle();
  const payoutReady = !payoutError;
  app.innerHTML = `
    <section class="panel form-wrap">
      <h1>Profil Saya</h1>
      ${accountTabs("/profil")}
      <p class="muted">Email: ${esc(session.user.email)}<br>Role: ${esc(profile?.role || "user")}</p>
      <form id="profile-form">
        <div class="field"><label>Nama tampilan</label>
          <input name="display_name" required value="${esc(profile?.display_name || "")}"></div>
        <div class="field"><label>Nomor WhatsApp</label>
          <input name="phone" inputmode="tel" value="${esc(profile?.phone || "")}"
            placeholder="Contoh: 0812…">
          <small>Nomor ini tersimpan di profil publik. Isi hanya bila kamu bersedia dihubungi.</small></div>
        <div class="field"><label>Kota</label>
          <input name="city" required value="${esc(profile?.city || "Serang")}"></div>
        <button class="btn" type="submit">Simpan Profil</button>
      </form>

      <hr style="border:0;border-top:1px solid var(--line);margin:28px 0">
      <h2>Rekening Pencairan Penjual</h2>
      <p class="muted">Ke rekening inilah admin meneruskan hasil penjualanmu:
      <strong>90% harga barang + ongkir + biaya pengemasan</strong>, setelah pembeli
      transfer total ke rekening pemilik dan admin mengonfirmasinya.
      Komisi pemilik 10% hanya dari harga barang.</p>
      <div class="notice"><strong>Privat:</strong> nomor rekening ini hanya bisa dilihat
      kamu dan admin untuk payout. Tidak tampil di katalog, detail barang, atau ke pembeli.
      ${payoutAccount ? `Tersimpan: ${esc(payoutAccount.bank_name)} ${esc(maskAccountNumber(payoutAccount.account_number))} a.n. ${esc(payoutAccount.account_holder)}.` : "Belum diisi — pesanan atas barangmu belum bisa dibuat sampai rekening ini lengkap."}</div>
      ${payoutReady ? `
      <form id="payout-form" style="margin-top:16px">
        <div class="two-col">
          <div class="field"><label>Nama bank / e-wallet *</label>
            <input name="bank_name" required placeholder="Contoh: BCA, BRI, DANA"
              value="${esc(payoutAccount?.bank_name || "")}"></div>
          <div class="field"><label>Nomor rekening *</label>
            <input name="account_number" required inputmode="numeric" autocomplete="off"
              placeholder="Hanya angka" value="${esc(payoutAccount?.account_number || "")}"></div>
        </div>
        <div class="field"><label>Nama pemilik rekening *</label>
          <input name="account_holder" required placeholder="Sesuai nama di rekening"
            value="${esc(payoutAccount?.account_holder || "")}">
          <small>Pastikan benar. Salah nomor/nama bisa membuat payout tertunda.</small></div>
        <div id="payout-errors" class="notice warn" hidden></div>
        <button class="btn orange" type="submit">Simpan Rekening Pencairan</button>
      </form>` : `
      <div class="notice warn"><strong>Migration pembayaran belum dijalankan di Supabase.</strong>
      Form rekening aktif setelah migration-pembayaran.sql dijalankan.</div>`}
    </section>`;
  bindLogout();
  document.querySelector("#profile-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const { error } = await supabase.from("profiles").update({
      display_name: data.get("display_name"),
      phone: data.get("phone"),
      city: data.get("city"),
    }).eq("id", session.user.id);
    if (error) toast(error.message);
    else {
      await loadProfileAndFavorites();
      toast("Profil tersimpan.");
    }
  });
  document.querySelector("#payout-form")?.addEventListener("submit", async (event) => {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const payload = {
      user_id: session.user.id,
      bank_name: String(data.get("bank_name") || "").trim(),
      account_number: String(data.get("account_number") || "").replace(/[\s-]/g, ""),
      account_holder: String(data.get("account_holder") || "").trim(),
    };
    const errors = validatePayoutAccount(payload);
    const errorBox = document.querySelector("#payout-errors");
    if (errors.length) {
      errorBox.hidden = false;
      errorBox.innerHTML = `<strong>Periksa lagi:</strong><br>${errors.map(esc).join("<br>")}`;
      return;
    }
    const { error } = await supabase
      .from("seller_payout_accounts")
      .upsert(payload);
    if (error) toast(error.message);
    else {
      toast("Rekening pencairan tersimpan privat.");
      render();
    }
  });
}

async function renderChat(activeId = "") {
  if (!configured) {
    app.innerHTML = emptyCatalog("Chat belum tersedia.");
    return;
  }
  if (!requireLogin()) return;
  app.innerHTML = `<section class="state-card"><h1>Memuat chat…</h1></section>`;

  const { data: conversations, error } = await supabase
    .from("conversations")
    .select(`
      *,
      listing:listings(title,price,photo_urls),
      buyer:profiles!conversations_buyer_id_fkey(display_name),
      seller:profiles!conversations_seller_id_fkey(display_name)
    `)
    .order("created_at", { ascending: false });

  if (error) {
    app.innerHTML = `<section class="state-card"><h1>Chat belum bisa dimuat</h1><p>${esc(error.message)}</p></section>`;
    return;
  }

  const active = conversations?.find((item) => item.id === activeId) || conversations?.[0];
  let messages = [];
  let offers = [];
  if (active) {
    const [messageResult, offerResult] = await Promise.all([
      supabase.from("messages").select("*").eq("conversation_id", active.id)
        .order("created_at", { ascending: true }),
      supabase.from("offers").select("*").eq("conversation_id", active.id)
        .order("created_at", { ascending: false }),
    ]);
    messages = messageResult.data || [];
    offers = offerResult.data || [];
  }

  const isSeller = active?.seller_id === session.user.id;
  app.innerHTML = `
    <section>
      <h1>Chat & Penawaran</h1>
      ${accountTabs("/chat")}
      ${conversations?.length ? `
      <div class="chat-layout">
        <div>
          ${conversations.map((item) => `
            <button class="thread ${item.id === active.id ? "active" : ""}" data-thread="${esc(item.id)}" type="button">
              <strong>${esc(item.listing?.title || "Barang")}</strong><br>
              <span class="meta">${rupiah(item.listing?.price)} · ${esc(
                item.buyer_id === session.user.id
                  ? item.seller?.display_name || "Penjual"
                  : item.buyer?.display_name || "Pembeli"
              )}</span>
            </button>`).join("")}
        </div>
        <div class="panel">
          <h2 style="margin-top:0">${esc(active.listing?.title || "Percakapan")}</h2>
          <p class="muted">Harga listing ${rupiah(active.listing?.price)}. Sepakati keadaan barang, pembayaran, dan pengiriman dengan aman.</p>
          <div class="messages" id="messages">
            ${messages.length ? messages.map((message) => `
              <div class="message ${message.sender_id === session.user.id ? "mine" : ""}">
                ${esc(message.body)}
                <small>${new Date(message.created_at).toLocaleString("id-ID")}</small>
              </div>`).join("") : `<p class="muted">Belum ada pesan. Mulai dengan menanyakan keadaan barang.</p>`}
          </div>
          <form class="inline-form" id="message-form">
            <input name="body" maxlength="2000" required placeholder="Tulis pesan…">
            <button class="btn" type="submit">Kirim</button>
          </form>

          <hr style="border:0;border-top:1px solid var(--line);margin:24px 0">
          <h3>Penawaran</h3>
          ${offers.length ? `<div class="list">${offers.map((offer) => {
            const sim = commissionFor(offer.amount);
            return `<article class="list-item">
              <div><strong>${rupiah(offer.amount)}</strong>
                <div class="meta">Status ${esc(offer.status)} · komisi 10% ${rupiah(sim.commission)} · penjual ${rupiah(sim.sellerAmount)}</div></div>
              <div class="actions" style="margin:0">
                ${isSeller && offer.status === "pending" ? `
                  <button class="btn small" data-accept-offer="${esc(offer.id)}" type="button">Terima</button>
                  <button class="btn small ghost" data-reject-offer="${esc(offer.id)}" type="button">Tolak</button>` : ""}
                ${!isSeller && offer.status === "pending" ? `
                  <button class="btn small ghost" data-withdraw-offer="${esc(offer.id)}" type="button">Tarik</button>` : ""}
              </div>
            </article>`;
          }).join("")}</div>` : `<p class="muted">Belum ada penawaran.</p>`}

          ${!isSeller ? `
          <form class="inline-form" id="offer-form">
            <input name="amount" type="number" min="1" step="1" inputmode="numeric" required placeholder="Nominal penawaran (Rp)">
            <button class="btn orange" type="submit">Kirim Penawaran</button>
          </form>` : ""}
        </div>
      </div>` : `<section class="state-card"><h2>Belum ada percakapan</h2>
        <p class="muted">Buka detail barang lalu tekan Chat Penjual.</p>
        <a class="btn" href="#/katalog">Lihat Katalog</a></section>`}
    </section>`;
  bindLogout();

  document.querySelectorAll("[data-thread]").forEach((button) => {
    button.addEventListener("click", () => go(`/chat/${button.dataset.thread}`));
  });
  const messageBox = document.querySelector("#messages");
  if (messageBox) messageBox.scrollTop = messageBox.scrollHeight;

  document.querySelector("#message-form")?.addEventListener("submit", async (event) => {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const { error: sendError } = await supabase.from("messages").insert({
      conversation_id: active.id,
      sender_id: session.user.id,
      body: String(data.get("body") || "").trim(),
    });
    if (sendError) toast(sendError.message);
    else render();
  });

  document.querySelector("#offer-form")?.addEventListener("submit", async (event) => {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const { error: offerError } = await supabase.from("offers").insert({
      conversation_id: active.id,
      buyer_id: session.user.id,
      amount: Math.round(Number(data.get("amount")) || 0),
    });
    if (offerError) toast(offerError.message);
    else {
      toast("Penawaran terkirim.");
      render();
    }
  });

  document.querySelectorAll("[data-accept-offer]").forEach((button) => {
    button.addEventListener("click", async () => {
      if (!confirm("Terima penawaran ini dan buat pesanan manual pada harga penawaran?")) return;
      const { error: acceptError } = await supabase.rpc("accept_offer", {
        p_offer_id: button.dataset.acceptOffer,
      });
      if (acceptError) toast(acceptError.message);
      else {
        toast("Penawaran diterima. Pesanan manual tercatat.");
        go("/pesanan");
      }
    });
  });

  const updateOffer = async (id, status) => {
    const { error: updateError } = await supabase.from("offers")
      .update({ status }).eq("id", id);
    if (updateError) toast(updateError.message);
    else render();
  };
  document.querySelectorAll("[data-reject-offer]").forEach((button) => {
    button.addEventListener("click", () => updateOffer(button.dataset.rejectOffer, "rejected"));
  });
  document.querySelectorAll("[data-withdraw-offer]").forEach((button) => {
    button.addEventListener("click", () => updateOffer(button.dataset.withdrawOffer, "withdrawn"));
  });
}

async function renderOrders() {
  if (!configured) {
    app.innerHTML = emptyCatalog("Pesanan belum tersedia.");
    return;
  }
  if (!requireLogin()) return;

  const { data: orders, error } = await supabase
    .from("orders")
    .select(`
      *,
      listing:listings(title),
      buyer:profiles!orders_buyer_id_fkey(display_name),
      seller:profiles!orders_seller_id_fkey(display_name)
    `)
    .order("created_at", { ascending: false });

  const isAdmin = profile?.role === "admin";
  let payoutAccounts = {};
  if (isAdmin && orders?.length) {
    const { data: accounts } = await supabase
      .from("seller_payout_accounts")
      .select("*")
      .in("user_id", [...new Set(orders.map((o) => o.seller_id))]);
    payoutAccounts = Object.fromEntries((accounts || []).map((a) => [a.user_id, a]));
  }

  app.innerHTML = `
    <section>
      <h1>Pesanan</h1>
      ${accountTabs("/pesanan")}
      <div class="notice warn"><strong>Pembayaran manual lewat rekening pemilik.</strong>
      Pembeli transfer total ke ${OWNER_BANK.bank} ${OWNER_BANK.number} a.n. ${OWNER_BANK.holder},
      admin mengonfirmasi, lalu 90% harga barang + ongkir + kemas diteruskan ke rekening penjual.
      Belum terpotong otomatis; potongan otomatis baru bisa setelah payment gateway resmi terhubung.</div>
      ${error ? `<p class="notice warn">${esc(error.message)}</p>` : ""}
      <div class="list" style="margin-top:16px">
      ${orders?.length ? orders.map((order) => {
        const isSeller = order.seller_id === session.user.id;
        const isBuyer = order.buyer_id === session.user.id;
        const payoutAmount = order.payout_amount
          || order.seller_amount + order.shipping_amount + (order.packaging_fee || 0);
        const totalAmount = order.total_amount
          || orderTotals(order.item_price, order.shipping_amount, order.packaging_fee || 0).total;
        const reference = order.transfer_reference
          || `PM-${String(order.id).replaceAll("-", "").slice(0, 8).toUpperCase()}`;
        const sellerAccount = payoutAccounts[order.seller_id];
        return `<article class="list-item">
          <div>
            <h3>${esc(order.listing?.title || "Barang")}</h3>
            <div class="meta">
              ${isSeller ? `Pembeli ${esc(order.buyer?.display_name || "")}` : `Penjual ${esc(order.seller?.display_name || "")}`}
              · ${new Date(order.created_at).toLocaleString("id-ID")}
            </div>
            <dl style="display:grid;grid-template-columns:auto auto;gap:4px 18px;margin:12px 0">
              <dt>Harga barang</dt><dd><strong>${rupiah(order.item_price)}</strong></dd>
              <dt>Komisi pemilik 10%</dt><dd>${rupiah(order.commission_amount)}</dd>
              <dt>Penjual menerima 90%</dt><dd>${rupiah(order.seller_amount)}</dd>
              <dt>Ongkir</dt><dd>${rupiah(order.shipping_amount)} (tidak dipotong)</dd>
              <dt>Biaya pengemasan</dt><dd>${rupiah(order.packaging_fee || 0)}</dd>
              <dt>Total transfer pembeli</dt><dd><strong>${rupiah(totalAmount)}</strong></dd>
              <dt>Diteruskan ke penjual</dt><dd><strong>${rupiah(payoutAmount)}</strong> (90% + ongkir + kemas)</dd>
              <dt>Status pembayaran</dt><dd>${esc(PAYMENT_STATUSES[order.payment_status] || order.payment_status)}</dd>
              <dt>Status payout</dt><dd>${esc(PAYOUT_STATUSES[order.payout_status] || order.payout_status)}</dd>
              <dt>Pengiriman</dt><dd>${esc(SHIPPING_STATUSES[order.shipping_status] || "Menunggu dikemas")}${order.shipping_method ? ` · ${esc(order.shipping_method)}` : ""}${order.tracking_number ? ` · resi ${esc(order.tracking_number)}` : ""}</dd>
            </dl>
            ${isBuyer && ["menunggu_transfer", "manual_pending"].includes(order.payment_status) ? `
            <div class="notice" style="margin:10px 0">
              <strong>Instruksi transfer:</strong> transfer <strong>${rupiah(totalAmount)}</strong> ke
              <strong>${OWNER_BANK.bank} ${OWNER_BANK.number} a.n. ${OWNER_BANK.holder}</strong>,
              berita transfer <strong>${esc(reference)}</strong>. Setelah transfer, tekan
              “Saya Sudah Transfer” di bawah. Barang dikirim setelah admin mengonfirmasi uang masuk.
            </div>` : ""}
            ${isBuyer && order.payment_status === "menunggu_konfirmasi_admin" ? `
            <div class="notice" style="margin:10px 0">Transfermu sedang menunggu konfirmasi admin
            (berita <strong>${esc(reference)}</strong>).${order.payment_proof_note ? ` Catatanmu: ${esc(order.payment_proof_note)}` : ""}</div>` : ""}
            ${isSeller && !["cancelled", "refunded"].includes(order.payment_status) ? `
            <div class="notice" style="margin:10px 0">Pembeli transfer ke rekening pemilik.
            Setelah admin mengonfirmasi, <strong>${rupiah(payoutAmount)}</strong> diteruskan ke rekening
            pencairanmu. Kemas/kirim barang setelah status pembayaran terkonfirmasi.</div>` : ""}
            ${isAdmin && sellerAccount ? `
            <div class="notice" style="margin:10px 0"><strong>Rekening payout penjual (khusus admin):</strong>
            ${esc(sellerAccount.bank_name)} ${esc(sellerAccount.account_number)}
            a.n. ${esc(sellerAccount.account_holder)} · transfer ${rupiah(payoutAmount)}</div>` : ""}
            ${isAdmin && !sellerAccount && !["cancelled", "refunded"].includes(order.payment_status) ? `
            <div class="notice warn" style="margin:10px 0">Penjual belum mengisi rekening pencairan.</div>` : ""}
            ${order.recipient_name ? `
            <div class="notice" style="margin:10px 0">
              <strong>Dikirim ke:</strong> ${esc(order.recipient_name)} (${esc(order.recipient_phone)})<br>
              ${esc(order.destination_address)}, ${esc(order.destination_district)}, ${esc(order.destination_city)}${order.postal_code ? ` ${esc(order.postal_code)}` : ""}
              ${order.delivery_note ? `<br>Catatan: ${esc(order.delivery_note)}` : ""}
            </div>` : `
            <div class="notice warn" style="margin:10px 0">Alamat tujuan belum diisi pembeli.</div>`}
            ${isBuyer && !order.recipient_name ? `
            <form class="address-form" data-address-form="${esc(order.id)}">
              <div class="two-col">
                <div class="field"><label>Nama penerima *</label><input name="recipient_name" required></div>
                <div class="field"><label>Nomor HP *</label><input name="recipient_phone" required inputmode="tel"></div>
              </div>
              <div class="field"><label>Alamat tujuan lengkap *</label>
                <textarea name="destination_address" required></textarea></div>
              <div class="two-col">
                <div class="field"><label>Kota/kabupaten *</label><input name="destination_city" required></div>
                <div class="field"><label>Kecamatan *</label><input name="destination_district" required></div>
              </div>
              <div class="two-col">
                <div class="field"><label>Kode pos</label><input name="postal_code" inputmode="numeric"></div>
                <div class="field"><label>Metode pengiriman</label>
                  <select name="shipping_method">${SHIPPING_METHODS.map((n) => `<option>${esc(n)}</option>`).join("")}</select></div>
              </div>
              <button class="btn small" type="submit">Simpan Alamat Tujuan</button>
            </form>` : ""}
            ${isSeller && !["cancelled", "refunded"].includes(order.payment_status) ? `
            <form class="inline-form" data-shipping-form="${esc(order.id)}">
              <input name="tracking_number" placeholder="Nomor resi (bila sudah ada)"
                value="${esc(order.tracking_number || "")}">
              <select name="shipping_status" aria-label="Status pengiriman">
                ${Object.entries(SHIPPING_STATUSES).filter(([k]) => k !== "diterima").map(([k, label]) =>
                  `<option value="${k}" ${(order.shipping_status || "menunggu_dikemas") === k ? "selected" : ""}>${esc(label)}</option>`).join("")}
              </select>
              <button class="btn small" type="submit">Simpan Pengiriman</button>
            </form>` : ""}
          </div>
          <div class="actions" style="margin:0">
            ${isBuyer && ["menunggu_transfer", "manual_pending"].includes(order.payment_status) ? `
              <form class="inline-form" data-mark-paid-form="${esc(order.id)}">
                <input name="payment_proof_note" maxlength="300"
                  placeholder="Catatan bukti transfer (opsional): bank pengirim, jam, nama">
                <button class="btn small orange" type="submit">Saya Sudah Transfer</button>
              </form>` : ""}
            ${isAdmin && ["menunggu_konfirmasi_admin", "menunggu_transfer", "manual_pending"].includes(order.payment_status) ? `
              <button class="btn small" data-confirm-order="${esc(order.id)}" type="button">Admin: Konfirmasi Uang Masuk</button>` : ""}
            ${isAdmin && ["terkonfirmasi", "manual_confirmed"].includes(order.payment_status)
              && order.payout_status === "pending" ? `
              <button class="btn small orange" data-payout-order="${esc(order.id)}" type="button">Admin: Tandai Payout ke Penjual Selesai</button>` : ""}
            ${(isBuyer || isSeller) && ["menunggu_transfer", "menunggu_konfirmasi_admin", "manual_pending"].includes(order.payment_status)
              && order.shipping_status !== "dikirim" ? `
              <button class="btn small ghost" data-cancel-order="${esc(order.id)}" type="button">Batalkan</button>` : ""}
            ${isBuyer && order.shipping_status === "dikirim" ? `
              <button class="btn small" data-complete-order="${esc(order.id)}" type="button">Barang Diterima</button>` : ""}
          </div>
        </article>`;
      }).join("") : `<section class="state-card"><h2>Belum ada pesanan</h2></section>`}
      </div>
    </section>`;
  bindLogout();

  const updateOrder = async (id, patch) => {
    const { error: updateError } = await supabase.from("orders").update(patch).eq("id", id);
    if (updateError) toast(updateError.message);
    else render();
  };
  document.querySelectorAll("[data-mark-paid-form]").forEach((form) => {
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      const data = new FormData(form);
      if (confirm("Pastikan kamu benar-benar sudah transfer total ke rekening pemilik dengan berita kode pesanan.")) {
        updateOrder(form.dataset.markPaidForm, {
          payment_status: "menunggu_konfirmasi_admin",
          payment_proof_note: String(data.get("payment_proof_note") || "").trim(),
        });
      }
    });
  });
  document.querySelectorAll("[data-confirm-order]").forEach((button) => {
    button.addEventListener("click", () => {
      if (confirm("Pastikan uang benar-benar sudah masuk ke rekening pemilik BCA sebelum konfirmasi.")) {
        updateOrder(button.dataset.confirmOrder, {
          payment_status: "terkonfirmasi",
          status: "dibayar_manual",
        });
      }
    });
  });
  document.querySelectorAll("[data-payout-order]").forEach((button) => {
    button.addEventListener("click", () => {
      if (confirm("Pastikan kamu sudah mentransfer 90% harga barang + ongkir + biaya pengemasan ke rekening penjual.")) {
        updateOrder(button.dataset.payoutOrder, { payout_status: "paid" });
      }
    });
  });
  document.querySelectorAll("[data-cancel-order]").forEach((button) => {
    button.addEventListener("click", () => {
      if (confirm("Batalkan pesanan? Komisi yang tercatat akan dibalik di buku besar.")) {
        updateOrder(button.dataset.cancelOrder, {
          payment_status: "cancelled",
          status: "dibatalkan",
        });
      }
    });
  });
  document.querySelectorAll("[data-complete-order]").forEach((button) => {
    button.addEventListener("click", () =>
      updateOrder(button.dataset.completeOrder, {
        status: "selesai",
        shipping_status: "diterima",
      }));
  });
  document.querySelectorAll("[data-address-form]").forEach((form) => {
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      const data = new FormData(form);
      const patch = {
        recipient_name: String(data.get("recipient_name") || "").trim(),
        recipient_phone: String(data.get("recipient_phone") || "").trim(),
        destination_address: String(data.get("destination_address") || "").trim(),
        destination_city: String(data.get("destination_city") || "").trim(),
        destination_district: String(data.get("destination_district") || "").trim(),
        postal_code: String(data.get("postal_code") || "").trim(),
        shipping_method: String(data.get("shipping_method") || ""),
      };
      if (patch.recipient_name.length < 2
          || patch.recipient_phone.replace(/\D/g, "").length < 9
          || patch.destination_address.length < 10
          || !patch.destination_city || !patch.destination_district) {
        toast("Lengkapi nama, nomor HP, alamat, kota, dan kecamatan tujuan.");
        return;
      }
      updateOrder(form.dataset.addressForm, patch);
    });
  });
  document.querySelectorAll("[data-shipping-form]").forEach((form) => {
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      const data = new FormData(form);
      const shippingStatus = String(data.get("shipping_status") || "menunggu_dikemas");
      updateOrder(form.dataset.shippingForm, {
        shipping_status: shippingStatus,
        tracking_number: String(data.get("tracking_number") || "").trim(),
        ...(shippingStatus === "dikirim" ? { status: "dikirim" } : {}),
      });
    });
  });
}

async function renderAdmin() {
  if (!configured) {
    app.innerHTML = emptyCatalog("Panel admin belum tersedia.");
    return;
  }
  if (!requireLogin()) return;
  if (profile?.role !== "admin") {
    app.innerHTML = `<section class="state-card"><h1>Khusus admin</h1>
      <p class="muted">Akunmu belum ditetapkan sebagai admin.</p></section>`;
    return;
  }

  const [{ data: items }, { data: ledger, error }, { data: adminOrders }] = await Promise.all([
    supabase.from("listings")
      .select("*, seller:profiles!listings_seller_id_fkey(display_name)")
      .order("created_at", { ascending: false }).limit(100),
    supabase.from("commission_ledger")
      .select("*, order:orders(item_price,payment_status,listing:listings(title))")
      .order("created_at", { ascending: false }).limit(100),
    supabase.from("orders")
      .select("*, listing:listings(title), buyer:profiles!orders_buyer_id_fkey(display_name), seller:profiles!orders_seller_id_fkey(display_name)")
      .order("created_at", { ascending: false }).limit(100),
  ]);
  const total = (ledger || []).reduce((sum, row) => sum + row.amount, 0);
  const { data: adminAccounts } = adminOrders?.length
    ? await supabase.from("seller_payout_accounts").select("*")
        .in("user_id", [...new Set(adminOrders.map((o) => o.seller_id))])
    : { data: [] };
  const accountBySeller = Object.fromEntries(
    (adminAccounts || []).map((a) => [a.user_id, a]));
  const awaitingConfirm = (adminOrders || []).filter((o) =>
    ["menunggu_konfirmasi_admin", "menunggu_transfer", "manual_pending"].includes(o.payment_status));
  const awaitingPayout = (adminOrders || []).filter((o) =>
    ["terkonfirmasi", "manual_confirmed"].includes(o.payment_status)
    && o.payout_status === "pending");
  const payoutOf = (o) => o.payout_amount
    || o.seller_amount + o.shipping_amount + (o.packaging_fee || 0);
  const totalOf = (o) => o.total_amount
    || orderTotals(o.item_price, o.shipping_amount, o.packaging_fee || 0).total;
  const adminOrderCard = (order, action) => {
    const account = accountBySeller[order.seller_id];
    return `<article class="list-item">
      <div>
        <h3>${esc(order.listing?.title || "Barang")}</h3>
        <div class="meta">Pembeli ${esc(order.buyer?.display_name || "")} ·
          Penjual ${esc(order.seller?.display_name || "")} ·
          ${new Date(order.created_at).toLocaleString("id-ID")}</div>
        <dl style="display:grid;grid-template-columns:auto auto;gap:4px 18px;margin:12px 0">
          <dt>Total transfer pembeli</dt><dd><strong>${rupiah(totalOf(order))}</strong>
            ke ${OWNER_BANK.bank} ${OWNER_BANK.number} a.n. ${OWNER_BANK.holder}</dd>
          <dt>Berita transfer</dt><dd><strong>${esc(order.transfer_reference
            || `PM-${String(order.id).replaceAll("-", "").slice(0, 8).toUpperCase()}`)}</strong></dd>
          <dt>Komisi pemilik 10%</dt><dd>${rupiah(order.commission_amount)}</dd>
          <dt>Diteruskan ke penjual</dt><dd><strong>${rupiah(payoutOf(order))}</strong>
            (90% + ongkir ${rupiah(order.shipping_amount)} + kemas ${rupiah(order.packaging_fee || 0)})</dd>
          <dt>Status</dt><dd>${esc(PAYMENT_STATUSES[order.payment_status] || order.payment_status)}
            · payout ${esc(PAYOUT_STATUSES[order.payout_status] || order.payout_status)}</dd>
          ${order.payment_proof_note ? `<dt>Catatan pembeli</dt><dd>${esc(order.payment_proof_note)}</dd>` : ""}
          <dt>Rekening penjual</dt><dd>${account
            ? `${esc(account.bank_name)} ${esc(account.account_number)} a.n. ${esc(account.account_holder)}`
            : "<strong>Belum diisi penjual</strong>"}</dd>
        </dl>
      </div>
      <div class="actions" style="margin:0">${action(order)}</div>
    </article>`;
  };

  app.innerHTML = `
    <section>
      <h1>Panel Admin</h1>
      ${accountTabs("/admin")}
      <div class="stats">
        <div class="stat">Total buku besar komisi<strong>${rupiah(total)}</strong></div>
        <div class="stat">Listing tampil<strong>${(items || []).filter((i) => i.status === "active").length}</strong></div>
        <div class="stat">Listing tersembunyi<strong>${(items || []).filter((i) => i.status === "hidden").length}</strong></div>
      </div>

      <div class="notice warn"><strong>Alur manual:</strong> cek mutasi BCA ${OWNER_BANK.number}
      a.n. ${OWNER_BANK.holder} sesuai berita transfer, konfirmasi, lalu transfer
      90% + ongkir + kemas ke rekening penjual dan tandai payout selesai.
      Komisi 10% harga barang tetap di rekening pemilik. Belum otomatis.</div>

      <h2 style="margin-top:28px">Menunggu Konfirmasi Pembayaran (${awaitingConfirm.length})</h2>
      <div class="list">
        ${awaitingConfirm.map((order) => adminOrderCard(order, (o) => `
          <button class="btn small" data-admin-confirm="${esc(o.id)}" type="button">Konfirmasi Uang Masuk</button>`)).join("")
          || "<p class='muted'>Tidak ada pesanan menunggu konfirmasi.</p>"}
      </div>

      <h2 style="margin-top:28px">Menunggu Payout ke Penjual (${awaitingPayout.length})</h2>
      <div class="list">
        ${awaitingPayout.map((order) => adminOrderCard(order, (o) => `
          <button class="btn small orange" data-admin-payout="${esc(o.id)}" type="button">Tandai Payout Selesai</button>`)).join("")
          || "<p class='muted'>Tidak ada payout menunggu.</p>"}
      </div>

      <h2 style="margin-top:32px">Moderasi Listing</h2>
      <div class="list">
        ${(items || []).map((item) => `<article class="list-item">
          <div><span class="badge">${esc(item.status)}</span>
            <h3>${esc(item.title)}</h3>
            <div class="meta">${rupiah(item.price)} · ${esc(item.seller?.display_name || "")} · ${esc(item.city)}<br>
            ${esc(stockInfo(item).label)}</div></div>
          <div class="actions" style="margin:0">
            <a class="btn small ghost" href="#/barang/${esc(item.id)}">Lihat</a>
            ${item.status !== "hidden"
              ? `<button class="btn small danger" data-hide="${esc(item.id)}" type="button">Sembunyikan</button>`
              : `<button class="btn small" data-unhide="${esc(item.id)}" type="button">Tampilkan</button>`}
          </div>
        </article>`).join("") || "<p class='muted'>Belum ada listing.</p>"}
      </div>

      <h2 style="margin-top:32px">Buku Besar Komisi</h2>
      ${error ? `<div class="notice warn">${esc(error.message)}</div>` : ""}
      <div class="table-wrap panel" style="padding:8px 16px">
        <table>
          <thead><tr><th>Waktu</th><th>Barang</th><th>Jenis</th><th>Jumlah</th><th>Status bayar</th></tr></thead>
          <tbody>
            ${(ledger || []).map((row) => `<tr>
              <td>${new Date(row.created_at).toLocaleString("id-ID")}</td>
              <td>${esc(row.order?.listing?.title || "-")}</td>
              <td>${esc(row.entry_type)}</td>
              <td><strong>${rupiah(row.amount)}</strong></td>
              <td>${esc(row.order?.payment_status || "-")}</td>
            </tr>`).join("") || `<tr><td colspan="5">Belum ada catatan komisi.</td></tr>`}
          </tbody>
        </table>
      </div>
    </section>`;
  bindLogout();

  const adminUpdateOrder = async (id, patch) => {
    const { error: updateError } = await supabase.from("orders").update(patch).eq("id", id);
    if (updateError) toast(updateError.message);
    else render();
  };
  document.querySelectorAll("[data-admin-confirm]").forEach((button) => {
    button.addEventListener("click", () => {
      if (confirm("Pastikan uang benar-benar sudah masuk ke rekening pemilik BCA sebelum konfirmasi.")) {
        adminUpdateOrder(button.dataset.adminConfirm, {
          payment_status: "terkonfirmasi",
          status: "dibayar_manual",
        });
      }
    });
  });
  document.querySelectorAll("[data-admin-payout]").forEach((button) => {
    button.addEventListener("click", () => {
      if (confirm("Pastikan kamu sudah mentransfer 90% harga barang + ongkir + biaya pengemasan ke rekening penjual.")) {
        adminUpdateOrder(button.dataset.adminPayout, { payout_status: "paid" });
      }
    });
  });

  const setStatus = async (id, status) => {
    const { error: updateError } = await supabase.from("listings")
      .update({ status }).eq("id", id);
    if (updateError) toast(updateError.message);
    else render();
  };
  document.querySelectorAll("[data-hide]").forEach((button) => {
    button.addEventListener("click", () => setStatus(button.dataset.hide, "hidden"));
  });
  document.querySelectorAll("[data-unhide]").forEach((button) => {
    button.addEventListener("click", () => setStatus(button.dataset.unhide, "active"));
  });
}

async function render() {
  const { segments, params } = routeParts();
  const [page = "", id = ""] = segments;
  try {
    if (!page) await renderHome();
    else if (page === "katalog") await renderCatalog(params);
    else if (page === "barang" && id) await renderDetail(id);
    else if (page === "masuk") renderLogin();
    else if (page === "daftar") renderRegister();
    else if (page === "lupa-kata-sandi") renderForgotPassword();
    else if (page === "kata-sandi-baru") renderNewPassword();
    else if (page === "jual") await renderSell(id);
    else if (page === "akun") {
      if (session?.user) go("/dashboard");
      else renderLogin();
    }
    else if (page === "dashboard") await renderDashboard();
    else if (page === "favorit") await renderFavorites();
    else if (page === "profil") await renderProfile();
    else if (page === "chat") await renderChat(id);
    else if (page === "pesan" && id) await renderCheckout(id);
    else if (page === "pesanan") await renderOrders();
    else if (page === "admin") await renderAdmin();
    else {
      app.innerHTML = `<section class="state-card"><h1>Halaman tidak ditemukan</h1>
        <a class="btn" href="#/">Beranda</a></section>`;
    }
  } catch (error) {
    console.error(error);
    app.innerHTML = `<section class="state-card"><h1>Ada yang belum beres</h1>
      <p class="muted">${esc(error.message || error)}</p>
      <a class="btn" href="#/">Kembali ke Beranda</a></section>`;
  }
  app.focus({ preventScroll: true });
}

window.addEventListener("hashchange", render);

initSupabase()
  .catch((error) => {
    console.error(error);
    banner.hidden = false;
    banner.innerHTML = `<strong>Koneksi Supabase gagal dimuat.</strong><span>${esc(error.message)}</span>`;
  })
  .finally(render);
