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
    .eq("status", "active")
    .order("created_at", { ascending: false })
    .limit(60);

  if (category) query = query.eq("category", category);
  if (search.trim()) {
    const term = search.trim().replaceAll("%", "").replaceAll(",", " ");
    query = query.or(`title.ilike.%${term}%,description.ilike.%${term}%,city.ilike.%${term}%`);
  }

  const { data, error } = await query;
  if (error) throw error;
  listingsCache = data || [];
  return listingsCache;
}

function listingCard(item) {
  const photo = item.photo_urls?.[0];
  return `
    <article class="card">
      <a class="card-photo" href="#/barang/${esc(item.id)}" aria-label="Lihat ${esc(item.title)}">
        ${photo ? `<img src="${esc(photo)}" alt="${esc(item.title)}" loading="lazy">` : "<span>Belum ada foto</span>"}
      </a>
      <div class="card-body">
        <span class="badge">${esc(item.condition_label)}</span>
        <h3><a href="#/barang/${esc(item.id)}">${esc(item.title)}</a></h3>
        <div class="price">${rupiah(item.price)}</div>
        <div class="meta">${esc(item.category)} · ${esc(item.city)}<br>
        Penjual: ${esc(item.seller?.display_name || "Pengguna PRELOVED")}</div>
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
        <img src="logo.svg" alt="Logo PRELOVED MARKET">
        <strong>PRELOVED MARKET</strong>
        <span>Barang Tak Terpakai, Jadi Rezeki!</span>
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
      <div class="notice warn"><strong>Pembayaran resmi belum terhubung.</strong> Saat ini pesanan hanya mencatat rincian dan status konfirmasi manual. Transfer di luar aplikasi tidak bisa dipotong otomatis oleh sistem.</div>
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
        <h1>${esc(item.title)}</h1>
        <div class="price" style="font-size:1.7rem">${rupiah(item.price)}</div>
        <p class="meta">${esc(item.city)} · Penjual ${esc(item.seller?.display_name || "Pengguna PRELOVED")}</p>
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

        <div class="notice">
          Rincian bila terjual lewat pesanan aplikasi: harga barang ${rupiah(sim.itemPrice)},
          komisi pemilik 10% ${rupiah(sim.commission)}, penjual menerima ${rupiah(sim.sellerAmount)}.
          Ongkir tidak dipotong. Pembayaran resmi belum terhubung, jadi konfirmasi pembayaran masih manual.
        </div>

        <div class="actions">
          ${isOwner ? `
            <a class="btn" href="#/jual/${esc(item.id)}">Edit Barang</a>
            <a class="btn ghost" href="#/dashboard">Dashboard Saya</a>` : `
            <button class="btn orange" id="chat-seller" type="button">Chat Penjual</button>
            <button class="btn" id="create-order" type="button">Buat Pesanan Manual</button>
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

  document.querySelector("#create-order")?.addEventListener("click", async () => {
    if (!requireLogin()) return;
    const ok = confirm(
      `Buat pesanan manual untuk ${item.title} seharga ${rupiah(item.price)}?\n\n` +
      "Pembayaran resmi belum terhubung. Aplikasi hanya mencatat pesanan, komisi 10%, dan status konfirmasi manual. " +
      "Jangan transfer sebelum sepakat dan memeriksa barang/penjual."
    );
    if (!ok) return;
    const { error: orderError } = await supabase.from("orders").insert({
      listing_id: item.id,
      buyer_id: session.user.id,
    });
    if (orderError) toast(orderError.message);
    else {
      toast("Pesanan manual tercatat. Lanjutkan kesepakatan lewat chat.");
      go("/pesanan");
    }
  });
}

function authShell(title, inner) {
  app.innerHTML = `
    <section class="panel form-wrap">
      <div style="text-align:center">
        <img src="logo.svg" alt="" width="82" height="82">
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
        <div class="simulation" aria-live="polite">
          <strong>Simulasi bila terjual lewat pesanan aplikasi</strong>
          <dl>
            <dt>Harga barang</dt><dd id="sim-price">${rupiah(item?.price || 0)}</dd>
            <dt>Komisi pemilik 10%</dt><dd id="sim-commission">${rupiah(commissionFor(item?.price || 0).commission)}</dd>
            <dt>Penjual menerima 90%</dt><dd id="sim-seller">${rupiah(commissionFor(item?.price || 0).sellerAmount)}</dd>
          </dl>
          <small>Ongkir tidak dipotong. Pembayaran resmi belum terhubung, jadi ini simulasi pencatatan, bukan potongan uang otomatis.</small>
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
      description: String(data.get("description") || "").trim(),
      condition_label: String(data.get("condition_label") || ""),
      usage_duration: String(data.get("usage_duration") || "").trim(),
      condition_description: String(data.get("condition_description") || "").trim(),
      defects: String(data.get("defects") || "").trim(),
      completeness: String(data.get("completeness") || "").trim(),
      honesty_statement: data.get("honesty_statement") === "on",
      status: String(data.get("status") || "active"),
    };

    const errors = validateConditionFields(payload);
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

      const result = item
        ? await supabase.from("listings").update(payload).eq("id", item.id).select("id").single()
        : await supabase.from("listings").insert(payload).select("id").single();
      if (result.error) throw result.error;
      toast(item ? "Perubahan tersimpan." : "Barang berhasil diterbitkan.");
      go(`/barang/${result.data.id}`);
    } catch (error) {
      toast(error.message);
      submit.disabled = false;
      submit.textContent = item ? "Simpan Perubahan" : "Terbitkan Barang";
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
    ["manual_confirmed"].includes(order.payment_status));
  const totalSales = confirmed.reduce((sum, order) => sum + order.item_price, 0);
  const totalCommission = confirmed.reduce((sum, order) => sum + order.commission_amount, 0);
  const totalSeller = confirmed.reduce((sum, order) => sum + order.seller_amount, 0);

  app.innerHTML = `
    <section>
      <h1>Dashboard Penjual</h1>
      ${accountTabs("/dashboard")}
      <div class="stats">
        <div class="stat">Penjualan terkonfirmasi manual<strong>${rupiah(totalSales)}</strong></div>
        <div class="stat">Komisi pemilik 10%<strong>${rupiah(totalCommission)}</strong></div>
        <div class="stat">Penerimaan penjual 90%<strong>${rupiah(totalSeller)}</strong></div>
      </div>
      <div class="section-head"><h2>Barang Saya</h2><a class="btn orange" href="#/jual">+ Jual Barang</a></div>
      ${items?.length ? `<div class="list">${items.map((item) => `
        <article class="list-item">
          <div>
            <span class="badge">${esc(item.status)}</span>
            <h3>${esc(item.title)}</h3>
            <div class="price">${rupiah(item.price)}</div>
            <div class="meta">${esc(item.condition_label)} · ${esc(item.city)}</div>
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

  app.innerHTML = `
    <section>
      <h1>Pesanan</h1>
      ${accountTabs("/pesanan")}
      <div class="notice warn"><strong>Pembayaran resmi belum terhubung.</strong>
      Status di sini adalah pencatatan konfirmasi manual, bukan bukti uang sudah masuk atau terpotong otomatis.</div>
      ${error ? `<p class="notice warn">${esc(error.message)}</p>` : ""}
      <div class="list" style="margin-top:16px">
      ${orders?.length ? orders.map((order) => {
        const isSeller = order.seller_id === session.user.id;
        const isBuyer = order.buyer_id === session.user.id;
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
              <dt>Status</dt><dd>${esc(order.status)} · ${esc(order.payment_status)} · payout ${esc(order.payout_status)}</dd>
            </dl>
          </div>
          <div class="actions" style="margin:0">
            ${isSeller && order.payment_status === "manual_pending" ? `
              <button class="btn small" data-confirm-order="${esc(order.id)}" type="button">Konfirmasi Dibayar Manual</button>` : ""}
            ${(isBuyer || isSeller) && !["cancelled", "refunded"].includes(order.payment_status) ? `
              <button class="btn small ghost" data-cancel-order="${esc(order.id)}" type="button">Batalkan</button>` : ""}
            ${isBuyer && order.payment_status === "manual_confirmed" && order.status !== "selesai" ? `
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
  document.querySelectorAll("[data-confirm-order]").forEach((button) => {
    button.addEventListener("click", () => {
      if (confirm("Pastikan uang manual benar-benar sudah diterima sebelum konfirmasi.")) {
        updateOrder(button.dataset.confirmOrder, {
          payment_status: "manual_confirmed",
          status: "dibayar_manual",
        });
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
      updateOrder(button.dataset.completeOrder, { status: "selesai" }));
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

  const [{ data: items }, { data: ledger, error }] = await Promise.all([
    supabase.from("listings")
      .select("*, seller:profiles!listings_seller_id_fkey(display_name)")
      .order("created_at", { ascending: false }).limit(100),
    supabase.from("commission_ledger")
      .select("*, order:orders(item_price,payment_status,listing:listings(title))")
      .order("created_at", { ascending: false }).limit(100),
  ]);
  const total = (ledger || []).reduce((sum, row) => sum + row.amount, 0);

  app.innerHTML = `
    <section>
      <h1>Panel Admin</h1>
      ${accountTabs("/admin")}
      <div class="stats">
        <div class="stat">Total buku besar komisi<strong>${rupiah(total)}</strong></div>
        <div class="stat">Listing tampil<strong>${(items || []).filter((i) => i.status === "active").length}</strong></div>
        <div class="stat">Listing tersembunyi<strong>${(items || []).filter((i) => i.status === "hidden").length}</strong></div>
      </div>

      <h2>Moderasi Listing</h2>
      <div class="list">
        ${(items || []).map((item) => `<article class="list-item">
          <div><span class="badge">${esc(item.status)}</span>
            <h3>${esc(item.title)}</h3>
            <div class="meta">${rupiah(item.price)} · ${esc(item.seller?.display_name || "")} · ${esc(item.city)}</div></div>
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
