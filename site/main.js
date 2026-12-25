(() => {
  const $ = (id) => document.getElementById(id), $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const clamp = (v) => Math.min(1, Math.max(0, v));

  /* ---------- example disk, shared by every drawing ---------- */
  const DATA = [ // [name, GB, category colour from style.css]
    ["DerivedData", 38, "apple"], ["node_modules", 24, "node"], ["Docker", 21, "other"], ["Simulators", 16, "apple"],
    [".gradle", 11, "android"], ["Movies", 9, "media"], ["Pods", 7, "apple"], ["target", 6, "rust"],
    ["Caches", 5, "system"], [".npm", 4, "node"], ["Photos", 4, "media"], ["Android SDK", 3, "android"], [".cargo", 2, "rust"],
  ];
  const JUNK = DATA.filter((d) => d[2] !== "media"), JUNK_GB = JUNK.reduce((s, d) => s + d[1], 0);

  // Halve the list by weight along the longer side. Fine for a drawing; the app has a real squarified layout.
  function layout(items, x, y, w, h, out = []) {
    if (items.length === 1) { out.push([items[0], x, y, w, h]); return out; }
    const total = items.reduce((s, i) => s + i[1], 0);
    let k = 1, acc = items[0][1];
    while (k < items.length - 1 && acc + items[k][1] <= total / 2) acc += items[k++][1];
    const f = acc / total, a = items.slice(0, k), b = items.slice(k);
    if (w >= h) { layout(a, x, y, w * f, h, out); layout(b, x + w * f, y, w * (1 - f), h, out); }
    else { layout(a, x, y, w, h * f, out); layout(b, x, y + h * f, w, h * (1 - f), out); }
    return out;
  }
  const box = (x, y, w, h, c, i) => `left:${x}%;top:${y}%;width:${w}%;height:${h}%;--c:var(--${c});--i:${i}`;

  $$("[data-treemap]").forEach((el) => {
    el.innerHTML = layout(DATA, 0, 0, 100, 160).map(([[n, , c], x, y, w, h], i) => `<i style="${box(x, y / 1.6, w, h / 1.6, c, i)}">${w > 38 ? n : ""}</i>`).join("");
  });
  $("city").innerHTML = layout(DATA, 0, 0, 150, 100).map(([[n, gb, c], x, y, w, h], i) =>
    `<div class="tower" style="${box(x / 1.5, y, w / 1.5, h, c, i)};--h:${Math.round(14 + gb * 4.2)}px"><u></u><u></u><u></u><u></u><span>${gb > 5 ? `<b>${n}</b>${gb} GB` : ""}</span></div>`).join("");
  $("quilt").innerHTML = layout(DATA, 0, 0, 160, 100).map(([[, , c], x, y, w, h], i) => `<i style="${box(x / 1.6, y, w / 1.6, h, c, i)}"></i>`).join("");
  $("folder").querySelector(".back").insertAdjacentHTML("afterend", JUNK.map(([n, gb, c], i) => {
    const a = (i / JUNK.length) * Math.PI * 2 + 0.3, far = i % 2 ? 1 : 0.72;
    return `<div class="bit" style="--c:var(--${c});--i:${i};--x:${(Math.cos(a) * 40 * far).toFixed(1)}vw;--y:${(Math.sin(a) * 32 * far).toFixed(1)}vh;--r:${(i * 47) % 40 - 20}deg"><b>${n}</b>${gb} GB</div>`;
  }).join(""));

  $("say").innerHTML = $("say").textContent.trim().split(/\s+/).map((w, i, all) => `<span style="--i:${(i / all.length).toFixed(3)}">${w}</span>`).join(" ");

  /* ---------- marquee: second copy makes the loop seamless ---------- */
  const kinds = $("kinds");
  if (!reduce) { const twin = kinds.cloneNode(true); twin.removeAttribute("id"); twin.setAttribute("aria-hidden", "true"); kinds.after(twin); }

  /* ---------- menu, carousel ---------- */
  const nav = $("nav"), menu = $("menu");
  const setMenu = (open) => { nav.classList.toggle("open", open); menu.setAttribute("aria-expanded", open); };
  menu.onclick = () => setMenu(!nav.classList.contains("open"));
  $("links").onclick = () => setMenu(false);
  addEventListener("keydown", (e) => { if (e.key === "Escape" && nav.classList.contains("open")) { setMenu(false); menu.focus(); } });
  const rail = $("rail"), slide = (d) => rail.scrollBy({ left: d * (rail.firstElementChild.offsetWidth + 20), behavior: reduce ? "auto" : "smooth" });
  const ends = () => { $("prev").disabled = rail.scrollLeft < 4; $("next").disabled = rail.scrollLeft > rail.scrollWidth - rail.clientWidth - 4; };
  $("prev").onclick = () => slide(-1); $("next").onclick = () => slide(1);
  rail.addEventListener("scroll", ends, { passive: true }); addEventListener("resize", ends); ends();

  /* ---------- entrances, and pause loops that are off screen ---------- */
  const seen = new IntersectionObserver((es) => es.forEach((e) => { if (e.isIntersecting) { e.target.classList.add("in"); seen.unobserve(e.target); } }), { threshold: 0.25 });
  $$(".rise").forEach((e) => seen.observe(e));
  const live = new IntersectionObserver((es) => es.forEach((e) => e.target.classList.toggle("live", e.isIntersecting)), { rootMargin: "80px" });
  $$(".deck,.marquee,.play,.deep,.art,.end").forEach((e) => live.observe(e));

  /* ---------- scroll position drives --p on each scene ---------- */
  const scenes = $$("[data-p]").map((el) => ({ el, pin: el.dataset.p === "pin", now: -1, goal: 0 }));
  const dock = $("dock"), chapters = $("chapters"), marks = $$("[data-chapter]"), tabs = $$("#ruler a"), head = $("head"), count = $("count");
  const foldScene = scenes.find((s) => s.el.classList.contains("fold-pin"));
  let queued = false;
  const queue = () => { if (!queued) { queued = true; requestAnimationFrame(frame); } };

  function frame() {
    queued = false;
    const vh = innerHeight;
    let moving = false;
    for (const s of scenes) {
      const b = s.el.getBoundingClientRect();
      s.goal = reduce ? 1 : s.pin ? clamp(-b.top / (b.height - vh)) : clamp((vh - b.top) / (vh + b.height));
      const near = b.bottom > -vh && b.top < vh * 2, d = s.goal - s.now;
      const next = s.now < 0 || !near || Math.abs(d) < 0.0006 ? s.goal : s.now + d * 0.16; // short glide after the wheel stops
      if (next !== s.now) { s.now = next; s.el.style.setProperty("--p", next.toFixed(4)); }
      if (next !== s.goal) moving = true;
    }
    count.textContent = Math.round(JUNK_GB * clamp((foldScene.now - 0.12) / 0.6));

    nav.classList.toggle("scrolled", scrollY > 50);
    const c = chapters.getBoundingClientRect();
    dock.dataset.state = c.top > vh * 0.75 ? (scrollY < vh * 0.9 ? "prompt" : "off") : c.bottom > vh * 0.6 ? "ruler" : "off";
    if (dock.dataset.state === "ruler") {
      const mid = vh * 0.5, tops = marks.map((m) => m.getBoundingClientRect().top - mid).concat(c.bottom - mid);
      let i = 0; while (i < marks.length - 1 && tops[i + 1] <= 0) i++;
      const f = clamp(-tops[i] / (tops[i + 1] - tops[i]));
      const left = (k) => (tabs[k] ? tabs[k].offsetLeft + 14 : tabs[k - 1].offsetLeft + tabs[k - 1].offsetWidth - 10);
      head.style.transform = `translateX(${left(i) + (left(i + 1) - left(i)) * f}px)`;
      tabs.forEach((t, k) => k === i ? t.setAttribute("aria-current", "true") : t.removeAttribute("aria-current"));
    }
    if (moving) queue();
  }
  addEventListener("scroll", queue, { passive: true }); addEventListener("resize", queue); addEventListener("load", queue); frame();

  /* ---------- typed lines ---------- */
  const FIND = ["what filled your disk", "old simulators", "forgotten node_modules", "the app eating your memory"];
  const ASK = ["What ate my 38 GB?", "DerivedData did.", "Can it be rebuilt?", "Yes. Clear it."];
  const find = $("find"), ask = $("ask");
  if (reduce) { find.textContent = FIND[0]; ask.textContent = ASK[0]; return; }

  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  async function type(el, lines) {
    let on = false; new IntersectionObserver((es) => { on = es[0].isIntersecting; }).observe(el.parentElement);
    for (let i = 0; ; i = (i + 1) % lines.length) {
      while (!on || document.hidden) await wait(400);
      for (let k = 1; k <= lines[i].length; k++) { el.textContent = lines[i].slice(0, k); await wait(48); }
      await wait(1700);
      for (let k = lines[i].length; k >= 0; k--) { el.textContent = lines[i].slice(0, k); await wait(18); }
      await wait(200);
    }
  }
  type(find, FIND); type(ask, ASK);

  /* ---------- hero deck ---------- */
  const deck = $("deck"), cards = $$(".card", deck), story = $$(".story i", deck);
  let at = 0;
  const deal = () => {
    cards.forEach((c, i) => { c.dataset.at = (i - at + 3) % 3; });
    story.forEach((s, i) => { s.className = i < at ? "done" : i === at ? "now" : ""; });
  };
  deal(); setInterval(() => { if (document.hidden || !deck.classList.contains("live")) return; at = (at + 1) % 3; deal(); }, 4200);

  /* ---------- pointer tilt ---------- */
  if (matchMedia("(hover: hover)").matches) addEventListener("pointermove", (e) => {
    const s = document.documentElement.style;
    s.setProperty("--mx", (e.clientX / innerWidth - 0.5).toFixed(3)); s.setProperty("--my", (e.clientY / innerHeight - 0.5).toFixed(3));
  }, { passive: true });
})();
