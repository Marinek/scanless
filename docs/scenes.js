// Animierte Szenen: nachgestellte Scanless-Oberfläche mit erfundenen Dokumenten.
// Jede Szene ist eine reine Funktion der Zeit: seek(t) zeichnet genau diesen Moment.
// Die Website spielt sie in Schleife, das Video filmt dieselben Szenen Bild für Bild.
(function () {
  "use strict";
  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const seg = (t, a, b) => clamp((t - a) / (b - a));
  const ease = (p) => (p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2);
  const out = (p) => 1 - Math.pow(1 - p, 3);
  const lerp = (a, b, p) => a + (b - a) * p;
  const pulse = (t, at, len = 0.32) => (t >= at && t < at + len ? Math.sin(((t - at) / len) * Math.PI) : 0);

  // Texte stehen hier auf Deutsch. scenes.en.js und scenes.pl.js setzen vorher window.ScanlessTexts.
  const TEXTS = window.ScanlessTexts || null;
  const tr = (s) => {
    if (TEXTS && !(s in TEXTS.t)) console.warn("Übersetzung fehlt:", s);
    return TEXTS?.t[s] ?? s;
  };
  const pageCount = (n) => (TEXTS ? TEXTS.pages(n) : `${n} ${n === 1 ? "Seite" : "Seiten"}`);
  const docCount = (n) => (TEXTS ? TEXTS.docs(n) : `${n} ${n === 1 ? "Dokument" : "Dokumente"}`);

  // ---- Papier ---------------------------------------------------------------
  const bars = (x, y, widths, step = 17, fill = "#c9c9c4") =>
    widths.map((w, i) => `<rect x="${x}" y="${y + i * step}" width="${w}" height="6" rx="3" fill="${fill}"/>`).join("");
  const text = (x, y, s, size, extra = "") =>
    `<text x="${x}" y="${y}" font-size="${size}" fill="#23312e" ${extra}>${s}</text>`;
  const ART = {
    r1: `<circle cx="50" cy="58" r="10" fill="#e8a33d"/>` + text(68, 64, tr("Stadtwerke Musterstadt"), 14.5, 'font-weight="700"') + bars(40, 104, [120, 96, 110]) +
      text(40, 206, tr("Rechnung"), 30, 'font-weight="700"') + bars(40, 226, [340, 326, 210]) +
      [0, 1, 2, 3].map((i) => `<rect x="40" y="${300 + i * 34}" width="340" height="1" fill="#d8d8d2"/>` + bars(40, 314 + i * 34, [150 - i * 18]) + bars(330, 314 + i * 34, [50])).join("") +
      `<rect x="40" y="440" width="340" height="2" fill="#23312e"/>` + text(40, 470, tr("Gesamt"), 18, 'font-weight="700"') + text(380, 470, tr("84,20 €"), 18, 'font-weight="700" text-anchor="end"') + bars(40, 530, [180, 150]),
    r2: text(40, 66, tr("Verbrauch"), 24, 'font-weight="700"') + bars(40, 88, [330, 300]) +
      [120, 96, 140, 80, 62, 50, 44, 58, 90, 118].map((h, i) => `<rect x="${44 + i * 34}" y="${320 - h}" width="22" height="${h}" rx="3" fill="#e8a33d" opacity="${0.55 + (h / 140) * 0.45}"/>`).join("") +
      `<rect x="40" y="322" width="340" height="2" fill="#23312e"/>` + bars(40, 356, [340, 330, 338, 300, 334, 190]),
    m1: text(210, 84, tr("Mietvertrag"), 34, 'font-weight="700" text-anchor="middle"') + bars(120, 108, [180]) +
      text(40, 176, tr("§ 1  Mietsache"), 16, 'font-weight="700"') + bars(40, 194, [340, 332, 338, 326, 250]) +
      text(40, 312, tr("§ 2  Mietzeit"), 16, 'font-weight="700"') + bars(40, 330, [334, 340, 318, 200]) +
      text(40, 430, tr("§ 3  Miete"), 16, 'font-weight="700"') + bars(40, 448, [338, 322, 336, 332, 140]),
    m2: text(40, 72, tr("§ 4  Nebenkosten"), 16, 'font-weight="700"') + bars(40, 90, [340, 322, 338, 326, 336, 150]) +
      text(40, 226, tr("§ 5  Kaution"), 16, 'font-weight="700"') + bars(40, 244, [334, 340, 330, 210]) +
      text(40, 346, tr("§ 6  Hausordnung"), 16, 'font-weight="700"') + bars(40, 364, [338, 322, 340, 332, 336, 318, 334, 120]),
    m3: text(40, 72, tr("§ 7  Schluss"), 16, 'font-weight="700"') + bars(40, 90, [340, 326, 334, 230]) +
      `<path d="M52 330c14-44 30-40 24-8s22-34 32-20 8 26 24 4 18 10 34-4" fill="none" stroke="#2b4d9c" stroke-width="3.4" stroke-linecap="round"/><rect x="40" y="346" width="150" height="1.6" fill="#23312e"/>` + bars(40, 358, [80]) +
      `<path d="M242 326c22-52 34-10 18 8s40-46 46-18 20 6 40-8" fill="none" stroke="#2b4d9c" stroke-width="3.4" stroke-linecap="round"/><rect x="230" y="346" width="150" height="1.6" fill="#23312e"/>` + bars(230, 358, [92]),
    b1: `<rect x="40" y="44" width="42" height="42" rx="9" fill="#3b7a9e"/>` + text(94, 72, tr("Beispiel Versicherung"), 19, 'font-weight="700"') + bars(40, 128, [126, 104, 116]) +
      text(40, 226, tr("Ihr neuer Beitrag"), 24, 'font-weight="700"') + bars(40, 250, [340, 332, 338, 300]) + bars(40, 344, [336, 328, 340, 180]) + bars(40, 460, [130, 90]),
  };
  const paper = (kind) =>
    `<svg viewBox="0 0 420 594" xmlns="http://www.w3.org/2000/svg" aria-hidden="true"><rect width="420" height="594" fill="#fdfcf8"/>${ART[kind]}</svg>`;

  // ---- Symbole --------------------------------------------------------------
  const I = (d, extra = "") => `<svg class="i" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" ${extra}>${d}</svg>`;
  const ICON = {
    scan: I('<path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3"/><path d="M9 8h6v8H9z"/>'),
    plus: I('<rect x="3" y="7" width="13" height="13" rx="2"/><path d="M8 4h11a2 2 0 0 1 2 2v10M9.500 10.500v6M6.500 13.500h6"/>'),
    cut: I('<circle cx="6" cy="6" r="2.600"/><circle cx="6" cy="18" r="2.600"/><path d="M20 5 8 16.500M20 19 8 7.500"/>'),
    turn: I('<path d="M19 12a7 7 0 1 1-2.500-5.400L19 9M19 4v5h-5"/>'),
    trash: I('<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>'),
    send: '<svg class="i" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M21.500 2.500 2.500 10l7 3zM22 3l-7.500 19-3.500-8z"/></svg>',
    merge: I('<path d="M7 4v4c0 4 5 4 5 8v4M17 4v4c0 4-5 4-5 8M9 17l3 3 3-3"/>'),
    doc: I('<path d="M6 3h8l4 4v14H6zM14 3v4h4"/>'),
    down: I('<path d="M12 4v11M8 11l4 4 4-4M5 19h14"/>'),
    open: '<svg class="i open" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9" fill="none" stroke="#0a7aff" stroke-width="2"/><circle cx="12" cy="12" r="5" fill="#0a7aff"/></svg>',
    done: '<svg class="i" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="10" fill="#28a745"/><path d="m7.500 12.300 3 3 6-6.300" fill="none" stroke="#fff" stroke-width="2.200" stroke-linecap="round" stroke-linejoin="round"/></svg>',
    spark: '<svg class="i" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M10 4c.8 5 2 6.200 7 7-5 .8-6.200 2-7 7-.8-5-2-6.200-7-7 5-.8 6.200-2 7-7zM18.500 2.500c.3 2 .9 2.600 3 3-2.100.4-2.700 1-3 3-.3-2-.9-2.600-3-3 2.100-.4 2.700-1 3-3zM18.500 15.500c.3 2 .9 2.600 3 3-2.100.4-2.700 1-3 3-.3-2-.9-2.600-3-3 2.100-.4 2.700-1 3-3z"/></svg>',
    find: I('<circle cx="10.500" cy="10.500" r="6.500"/><path d="m15.500 15.500 5 5"/>'),
    edit: I('<path d="M12 4H5v15h15v-7M10 14l.8-3.200L18.500 3.200l2.400 2.400-7.700 7.600z"/>'),
    spin: '<svg class="i spin" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.500" fill="none" stroke="#c9ced1" stroke-width="3"/><path d="M12 3.500a8.500 8.500 0 0 1 8.500 8.500" fill="none" stroke="#6b7478" stroke-width="3" stroke-linecap="round"/></svg>',
  };
  const QR = "M0 0h1v1h-1zM1 0h1v1h-1zM2 0h1v1h-1zM3 0h1v1h-1zM4 0h1v1h-1zM5 0h1v1h-1zM6 0h1v1h-1zM9 0h1v1h-1zM10 0h1v1h-1zM11 0h1v1h-1zM12 0h1v1h-1zM14 0h1v1h-1zM15 0h1v1h-1zM16 0h1v1h-1zM17 0h1v1h-1zM18 0h1v1h-1zM19 0h1v1h-1zM20 0h1v1h-1zM0 1h1v1h-1zM6 1h1v1h-1zM8 1h1v1h-1zM12 1h1v1h-1zM14 1h1v1h-1zM20 1h1v1h-1zM0 2h1v1h-1zM2 2h1v1h-1zM3 2h1v1h-1zM4 2h1v1h-1zM6 2h1v1h-1zM8 2h1v1h-1zM10 2h1v1h-1zM11 2h1v1h-1zM12 2h1v1h-1zM14 2h1v1h-1zM16 2h1v1h-1zM17 2h1v1h-1zM18 2h1v1h-1zM20 2h1v1h-1zM0 3h1v1h-1zM2 3h1v1h-1zM3 3h1v1h-1zM4 3h1v1h-1zM6 3h1v1h-1zM8 3h1v1h-1zM12 3h1v1h-1zM14 3h1v1h-1zM16 3h1v1h-1zM17 3h1v1h-1zM18 3h1v1h-1zM20 3h1v1h-1zM0 4h1v1h-1zM2 4h1v1h-1zM3 4h1v1h-1zM4 4h1v1h-1zM6 4h1v1h-1zM8 4h1v1h-1zM9 4h1v1h-1zM10 4h1v1h-1zM12 4h1v1h-1zM14 4h1v1h-1zM16 4h1v1h-1zM17 4h1v1h-1zM18 4h1v1h-1zM20 4h1v1h-1zM0 5h1v1h-1zM6 5h1v1h-1zM8 5h1v1h-1zM9 5h1v1h-1zM11 5h1v1h-1zM12 5h1v1h-1zM14 5h1v1h-1zM20 5h1v1h-1zM0 6h1v1h-1zM1 6h1v1h-1zM2 6h1v1h-1zM3 6h1v1h-1zM4 6h1v1h-1zM5 6h1v1h-1zM6 6h1v1h-1zM8 6h1v1h-1zM10 6h1v1h-1zM12 6h1v1h-1zM14 6h1v1h-1zM15 6h1v1h-1zM16 6h1v1h-1zM17 6h1v1h-1zM18 6h1v1h-1zM19 6h1v1h-1zM20 6h1v1h-1zM11 7h1v1h-1zM2 8h1v1h-1zM5 8h1v1h-1zM6 8h1v1h-1zM7 8h1v1h-1zM8 8h1v1h-1zM9 8h1v1h-1zM12 8h1v1h-1zM13 8h1v1h-1zM15 8h1v1h-1zM16 8h1v1h-1zM17 8h1v1h-1zM18 8h1v1h-1zM19 8h1v1h-1zM1 9h1v1h-1zM2 9h1v1h-1zM3 9h1v1h-1zM8 9h1v1h-1zM14 9h1v1h-1zM18 9h1v1h-1zM20 9h1v1h-1zM1 10h1v1h-1zM3 10h1v1h-1zM4 10h1v1h-1zM6 10h1v1h-1zM7 10h1v1h-1zM8 10h1v1h-1zM10 10h1v1h-1zM11 10h1v1h-1zM14 10h1v1h-1zM17 10h1v1h-1zM18 10h1v1h-1zM0 11h1v1h-1zM1 11h1v1h-1zM4 11h1v1h-1zM7 11h1v1h-1zM8 11h1v1h-1zM9 11h1v1h-1zM10 11h1v1h-1zM11 11h1v1h-1zM12 11h1v1h-1zM16 11h1v1h-1zM19 11h1v1h-1zM1 12h1v1h-1zM4 12h1v1h-1zM6 12h1v1h-1zM7 12h1v1h-1zM8 12h1v1h-1zM10 12h1v1h-1zM13 12h1v1h-1zM18 12h1v1h-1zM8 13h1v1h-1zM9 13h1v1h-1zM11 13h1v1h-1zM13 13h1v1h-1zM17 13h1v1h-1zM19 13h1v1h-1zM0 14h1v1h-1zM1 14h1v1h-1zM2 14h1v1h-1zM3 14h1v1h-1zM4 14h1v1h-1zM5 14h1v1h-1zM6 14h1v1h-1zM8 14h1v1h-1zM10 14h1v1h-1zM12 14h1v1h-1zM15 14h1v1h-1zM16 14h1v1h-1zM17 14h1v1h-1zM19 14h1v1h-1zM20 14h1v1h-1zM0 15h1v1h-1zM6 15h1v1h-1zM8 15h1v1h-1zM14 15h1v1h-1zM0 16h1v1h-1zM2 16h1v1h-1zM3 16h1v1h-1zM4 16h1v1h-1zM6 16h1v1h-1zM9 16h1v1h-1zM11 16h1v1h-1zM12 16h1v1h-1zM15 16h1v1h-1zM16 16h1v1h-1zM17 16h1v1h-1zM18 16h1v1h-1zM20 16h1v1h-1zM0 17h1v1h-1zM2 17h1v1h-1zM3 17h1v1h-1zM4 17h1v1h-1zM6 17h1v1h-1zM11 17h1v1h-1zM12 17h1v1h-1zM13 17h1v1h-1zM15 17h1v1h-1zM16 17h1v1h-1zM0 18h1v1h-1zM2 18h1v1h-1zM3 18h1v1h-1zM4 18h1v1h-1zM6 18h1v1h-1zM8 18h1v1h-1zM9 18h1v1h-1zM10 18h1v1h-1zM12 18h1v1h-1zM14 18h1v1h-1zM15 18h1v1h-1zM17 18h1v1h-1zM18 18h1v1h-1zM19 18h1v1h-1zM20 18h1v1h-1zM0 19h1v1h-1zM6 19h1v1h-1zM9 19h1v1h-1zM10 19h1v1h-1zM12 19h1v1h-1zM13 19h1v1h-1zM15 19h1v1h-1zM20 19h1v1h-1zM0 20h1v1h-1zM1 20h1v1h-1zM2 20h1v1h-1zM3 20h1v1h-1zM4 20h1v1h-1zM5 20h1v1h-1zM6 20h1v1h-1zM12 20h1v1h-1zM16 20h1v1h-1zM17 20h1v1h-1zM18 20h1v1h-1zM19 20h1v1h-1zM20 20h1v1h-1z";
  const STAMP = {
    in: `<div class="st st-in">${tr("EINGEGANGEN")}<br>${tr("26.12.2026")}</div>`,
    paid: `<div class="st st-paid">${tr("BEZAHLT")}<br>${tr("26.12.2026")}</div>`,
    asn: `<div class="st st-asn"><svg viewBox="0 0 21 21" shape-rendering="crispEdges" aria-hidden="true"><path d="${QR}"/></svg><span><b>ASN00042</b>${tr("Rechnung")}<br>${tr("26.12.2026")}</span></div>`,
  };

  // ---- Fenster --------------------------------------------------------------
  // Maße der Bühne: Fenster 1200 × 750, darunter ragen Tasten bis 810 heraus.
  const W = 1200, H = 810;
  const PAGE = { x: 445, y: 122, w: 269, h: 380 };

  class App {
    constructor(root) {
      root.classList.add("sl-stage");
      root.innerHTML = `
        <div class="sl-win">
          <div class="sl-side"><div class="sl-lights"><i></i><i></i><i></i><b>Scanless</b></div>
            <div class="sl-rows"></div>
            <div class="sl-foot"><span>${ICON.doc}${tr("Leeres Dokument")}</span><span>${ICON.down}${tr("Dateien importieren …")}</span><em></em></div></div>
          <div class="sl-mid">
            <div class="sl-status"><i></i><span></span></div>
            <div class="sl-acts"><span class="sl-btn pri" data-b="scan">${ICON.scan}${tr("Seite scannen")}</span><span class="sl-btn" data-b="new">${ICON.plus}${tr("Neues Dokument scannen")}</span></div>
            <div class="sl-page"><div class="under"></div><div class="over"></div><div class="stamps"></div><div class="beam"></div></div>
            <div class="sl-ctl"><span class="cnt"></span><span>${ICON.turn}${tr("Drehen")}</span><span data-b="cut">${ICON.cut}${tr("Ab hier neues Dokument")}</span><span>${ICON.trash}${tr("Seite löschen")}</span></div>
            <div class="sl-strip"></div>
            <div class="sl-hints"><b>↑ ↓</b> ${tr("Dokument wechseln")} <b>← →</b> ${tr("Seite wechseln")} <b>⇥</b> ${tr("nächstes Feld")}</div>
          </div>
          <div class="sl-insp"><div class="card"></div></div>
          <div class="sl-arch"></div>
        </div>
        <div class="sl-float"></div><div class="sl-under"></div>
        <svg class="sl-cur" viewBox="0 0 24 24" aria-hidden="true"><path d="M5 2.500v17l4.600-4.200 2.900 6.500 3-1.300-2.900-6.400h6.200z" fill="#111" stroke="#fff" stroke-width="1.500" stroke-linejoin="round"/></svg>`;
      this.$ = (s) => root.querySelector(s);
      this.el = root;
      this.memo = {};
    }
    // Teilbaum nur neu schreiben, wenn sich sein Inhalt ändert.
    html(sel, value) {
      if (this.memo[sel] === value) return;
      this.memo[sel] = value;
      this.$(sel).innerHTML = value;
    }
    render(s) {
      this.html(".sl-rows", s.docs.map((d) =>
        `<div class="row${d.k === s.sel ? " sel" : ""}"><div class="th">${paper(d.art)}</div><div class="tx"><b>${d.title}</b><small>${d.sub}</small></div>${d.icon ? ICON[d.icon] : ""}</div>`).join(""));
      this.el.querySelectorAll(".row").forEach((r, i) => {
        const a = s.docs[i].a ?? 1;
        r.style.height = 66 * a + "px";
        r.style.opacity = a;
        r.style.transform = `translateX(${(1 - a) * -24}px)`;
        const spin = r.querySelector(".spin");
        if (spin) spin.style.transform = `rotate(${(s.t * 400) % 360}deg)`;
      });
      const pages = s.docs.reduce((n, d) => n + (d.n || 0), 0);
      this.html(".sl-foot em", `${docCount(s.docs.length)} · ${pageCount(pages)}`);
      const scanning = s.scan != null;
      this.html(".sl-status span", scanning ? tr("Scannt …") : tr("EPSON DS-80W bereit"));
      this.$(".sl-status").classList.toggle("busy", scanning);
      this.el.querySelectorAll("[data-b]").forEach((b) => {
        const p = (s.press && s.press[b.dataset.b]) || 0;
        b.style.transform = `scale(${1 - 0.05 * p})`;
        b.style.filter = p ? `brightness(${1 + 0.35 * p})` : "";
      });
      // Große Seite: Beim Scannen läuft der Strahl von oben nach unten.
      this.html(".sl-page .under", s.under ? paper(s.under) : "");
      this.html(".sl-page .over", s.page ? paper(s.page) : "");
      const p = scanning ? s.scan : 1;
      this.$(".sl-page .over").style.clipPath = `inset(0 0 ${(1 - p) * 100}% 0)`;
      this.$(".sl-page .under").style.opacity = scanning ? 0.28 * (1 - p) : 0;
      const beam = this.$(".sl-page .beam");
      beam.style.opacity = scanning ? Math.min(1, Math.sin(p * Math.PI) * 4) : 0;
      beam.style.top = p * 100 + "%";
      this.html(".sl-page .stamps", (s.stamps || []).map((x) => `<div>${STAMP[x.k]}</div>`).join(""));
      [...this.$(".sl-page .stamps").children].forEach((e, i) => {
        const x = s.stamps[i], a = x.a ?? 1;
        e.style.left = x.x * 100 + "%";
        e.style.top = x.y * 100 + "%";
        e.style.opacity = clamp(a * 3);
        e.style.transform = `translate(-50%,-50%) rotate(${-(x.r || 0)}deg) scale(${lerp(1.5, 1, out(a))})`;
      });
      const n = s.strip.length;
      this.html(".sl-ctl .cnt", tr("Seite {1} von {2}").replace("{1}", s.cur + 1).replace("{2}", n));
      this.$('[data-b="cut"]').style.display = s.cur > 0 ? "" : "none";
      this.html(".sl-strip", s.strip.map((k, i) => `<div class="tn${i === s.cur ? " sel" : ""}">${paper(k)}<u>${i + 1}</u></div>`).join("") + (s.mark != null ? `<s class="ins" style="left:${7 + s.mark * 71}px"></s>` : ""));
      this.el.querySelectorAll(".tn").forEach((e, i) => {
        const a = i === n - 1 && scanning ? out(clamp(s.scan * 2)) : 1;
        e.style.width = 62 * a + "px";
        e.style.opacity = s.lift === i ? 0.35 : a;
        e.style.marginLeft = s.gap && i === s.gap.at ? 34 * s.gap.p + "px" : "";
      });
      this.html(".sl-insp .card", s.insp || "");
      const send = this.$('.card [data-b="send"]');
      if (send) send.style.transform = `scale(${1 - 0.05 * ((s.press && s.press.send) || 0)})`;
      const all = this.$('.card [data-b="all"]');
      if (all) all.style.transform = `scale(${1 - 0.05 * ((s.press && s.press.all) || 0)})`;
      const busy = this.$(".card .ai .spin");
      if (busy) busy.style.transform = `rotate(${(s.t * 400) % 360}deg)`;
      this.html(".sl-arch", s.archive ? s.archive.html : "");
      const arch = this.$(".sl-arch");
      const av = s.archive ? s.archive.a : 0;
      arch.style.opacity = av;
      arch.style.visibility = av > 0 ? "" : "hidden";
      const win = arch.querySelector(".aw");
      if (win) win.style.transform = `translateY(${(1 - av) * 26}px) scale(${lerp(0.97, 1, av)})`;
      const edit = arch.querySelector(".ed");
      if (edit) edit.style.transform = `scale(${1 - 0.06 * ((s.press && s.press.edit) || 0)})`;
      const caret = this.$(".sl-arch .caret") || this.$(".card .caret");
      if (caret) caret.style.opacity = s.t % 1 < 0.55 ? 1 : 0;
      const fl = this.$(".sl-float");
      this.html(".sl-float", !s.drag ? "" : s.drag.page ? `<div class="lift">${paper(s.drag.page)}</div>` : STAMP[s.drag.k]);
      if (s.drag) fl.style.transform = `translate(${s.drag.x}px,${s.drag.y}px) translate(-50%,-50%) scale(1.06)`;
      this.$(".sl-hints").style.display = s.foot ? "none" : "";
      this.html(".sl-under", s.foot || "");
      if (s.footStyle) s.footStyle(this.$(".sl-under"));
      const cur = this.$(".sl-cur");
      cur.style.opacity = s.cursor ? s.cursor.a ?? 1 : 0;
      if (s.cursor) cur.style.transform = `translate(${s.cursor.x}px,${s.cursor.y}px) scale(${1 - 0.14 * (s.cursor.down || 0)})`;
    }
  }

  // Mausweg aus Stützpunkten [t, x, y]; dazwischen weich.
  function mouse(t, points, clicks = []) {
    let a = points[0], b = points[points.length - 1];
    for (let i = 0; i < points.length - 1; i++) if (t >= points[i][0] && t <= points[i + 1][0]) { a = points[i]; b = points[i + 1]; break; }
    if (t < points[0][0]) b = a;
    if (t > points[points.length - 1][0]) a = b;
    const p = a === b ? 1 : ease(seg(t, a[0], b[0]));
    return { x: lerp(a[1], b[1], p), y: lerp(a[2], b[2], p), down: Math.max(0, ...clicks.map((c) => pulse(t, c))) };
  }

  const field = (label, value, opt = {}) =>
    `<label>${label}</label>${opt.chips ? `<div class="chips">${opt.chips.map((c) => `<i>${c}</i>`).join("")}</div>` : ""}<div class="f${opt.focus ? " on" : ""}${value ? "" : " ph"}">${value || opt.ph || ""}${opt.focus ? '<s class="caret"></s>' : ""}</div>${opt.list ? `<div class="sug">${opt.list.map((l, i) => `<div class="${i === 0 ? "hi" : ""}">${l}</div>`).join("")}</div>` : ""}${opt.tips?.length ? `<div class="tips">${opt.tips.map((x) => `<i>${ICON.spark}${x}</i>`).join("")}</div>` : ""}`;
  function inspector(o) {
    const badge = o.badge === "open" ? `<p class="bd blue">${ICON.open}${tr("Offen, nimmt die nächste Seite auf")}</p>`
      : o.badge === "send" ? `<p class="bd">${tr("Paperless verarbeitet …")}</p>`
      : o.badge === "done" ? `<p class="bd">${ICON.done}${tr("In Paperless")}</p>` : `<p class="bd">${o.badge || ""}</p>`;
    const head = `<h4>${o.title}</h4>${badge}` + (o.copy ? `<div class="cp"><b>${o.copy}</b>${tr("Das Original bleibt als frühere Version erhalten.")}</div>` : "");
    if (o.stamps) {
      return head + `<label>${tr("Stempel")}</label>` + ["in", "paid", "asn"].map((k, i) =>
        `<div class="tile">${STAMP[k]}</div><small>${[tr("Eingang"), tr("Bezahlt"), "ASN"][i]}</small>`).join("") + `<p class="hint">${tr("Klicken: auf Seite 1 setzen. Oder auf die Seite ziehen.")}</p>`;
    }
    const ai = o.ai === "busy" ? `<p class="ai">${ICON.spin}${tr("Vorschläge werden ermittelt …")}</p>`
      : o.ai === "ready" ? `<p class="ai"><span data-b="all">${ICON.spark}${tr("Alle Vorschläge übernehmen")}</span></p>` : "";
    return head + ai +
      field(tr("Titel"), o.f?.title, { ph: tr("Titel (optional)"), focus: o.focus === "title", tips: o.tips?.title }) +
      field(tr("Korrespondent"), o.f?.corr, { ph: tr("Korrespondent suchen …"), focus: o.focus === "corr", list: o.focus === "corr" ? o.list : null, tips: o.tips?.corr }) +
      field(tr("Dokumenttyp"), o.f?.type, { ph: tr("Dokumenttyp suchen …"), focus: o.focus === "type", list: o.focus === "type" ? o.list : null, tips: o.tips?.type }) +
      field(tr("Tags"), o.f?.tag, { ph: tr("Tag suchen …"), focus: o.focus === "tag", chips: o.f?.tags, list: o.focus === "tag" ? o.list : null, tips: o.tips?.tag }) +
      `<div class="go"><span data-b="send" class="${o.off ? "off" : ""}">${ICON.send}${o.send || tr("An Paperless senden")}</span><span class="del">${ICON.trash}</span></div>` +
      (o.merge ? `<div class="mg">${ICON.merge}${tr("Mit vorigem Dokument zusammenfügen")}</div>` : "");
  }
  const keys = (list) => `<div class="keys">${list.map(([k, l, wide]) => `<div class="key${wide ? " wide" : ""}"><b>${k}</b><span>${l}</span></div>`).join("")}</div>`;

  // ---- Szene 1: beim Scannen trennen ----------------------------------------
  function sceneSplitWhileScanning(t) {
    const steps = [ // Zeitpunkt, Taste, Seite, Dokument
      [0.7, "space", "r2", 0], [2.5, "n", "m1", 1], [4.3, "space", "m2", 1], [5.9, "space", "m3", 1], [7.7, "n", "b1", 2],
    ];
    const docs = [{ k: 0, pages: ["r1"], start: -1 }];
    let scan = null, press = {}, down = { space: 0, n: 0 };
    for (const [at, key, page, doc] of steps) {
      down[key] = Math.max(down[key], pulse(t, at, 0.4));
      if (t < at + 0.2) continue;
      if (!docs[doc]) docs[doc] = { k: doc, pages: [], start: at + 0.2 };
      docs[doc].pages.push(page);
      if (t < at + 1.25) scan = ease(seg(t, at + 0.2, at + 1.25));
    }
    press = { scan: down.space, new: down.n };
    const open = docs[docs.length - 1];
    return {
      t, scan, press, sel: open.k,
      docs: docs.map((d) => ({ k: d.k, art: d.pages[0], n: d.pages.length, title: tr(`Dokument ${d.k + 1}`), sub: pageCount(d.pages.length), icon: d === open ? "open" : "", a: out(seg(t, d.start, d.start + 0.45)) })),
      page: open.pages[open.pages.length - 1], strip: open.pages, cur: open.pages.length - 1,
      insp: inspector({ title: tr(`Dokument ${open.k + 1}`), badge: "open", send: docs.length > 1 ? tr(`${docs.length} an Paperless senden`) : "" }),
      foot: keys([[tr("Leertaste"), tr("nächste Seite"), true], ["N", tr("neues Dokument")]]),
      footStyle: (el) => {
        const k = el.querySelectorAll(".key b");
        [down.space, down.n].forEach((v, i) => {
          k[i].style.transform = `translateY(${v * 7}px)`;
          k[i].style.boxShadow = `0 ${lerp(8, 1, v)}px 0 #b9b5a6, 0 ${lerp(16, 5, v)}px 22px rgba(0,0,0,.35)`;
          k[i].style.background = v > 0.05 ? "#d6ff3f" : "";
        });
      },
    };
  }

  // ---- Szene 2: nachträglich trennen und zusammenfügen -----------------------
  function sceneScissors(t) {
    const cut = t >= 3.1 && t < 6.7, sel2 = t >= 1.3;
    const all = ["r1", "r2", "m1", "m2"];
    const a = out(seg(t, 3.1, 3.6)) * (1 - seg(t, 6.5, 6.7));
    const docs = cut
      ? [{ k: 0, art: "r1", n: 2, title: tr("Dokument 1"), sub: tr("2 Seiten") }, { k: 1, art: "m1", n: 2, title: tr("Dokument 2"), sub: tr("2 Seiten"), icon: "open", a }]
      : [{ k: 0, art: "r1", n: 4, title: tr("Dokument 1"), sub: tr("4 Seiten"), icon: "open" }];
    const cur = cut ? 0 : t >= 6.7 ? 2 : sel2 ? 2 : 3;
    const strip = cut ? ["m1", "m2"] : all;
    return {
      t, docs, sel: cut ? 1 : 0, strip, cur, page: strip[cur],
      press: { cut: pulse(t, 2.9) },
      gap: cut ? null : { at: 2, p: ease(seg(t, 1.6, 2.2)) * (t < 6.7 ? 1 : 0) + (t >= 6.7 ? 1 - ease(seg(t, 6.7, 7.3)) : 0) },
      insp: inspector({ title: cut ? tr("Dokument 2") : tr("Dokument 1"), badge: "open", merge: cut, send: cut ? tr("2 an Paperless senden") : "" }),
      cursor: mouse(t, [[0, 800, 700], [0.4, 800, 700], [1.2, 596, 612], [2.0, 596, 612], [2.8, 616, 536], [4.2, 616, 536], [5.7, 1050, 470], [7.4, 1050, 470], [8.2, 940, 690]], [1.2, 2.9, 6.5]),
    };
  }

  // ---- Szene 3: Stempel und ASN-Etikett --------------------------------------
  function sceneStamps(t) {
    const from = { x: 1055, y: 196 }, to = { x: PAGE.x + PAGE.w * 0.5, y: PAGE.y + PAGE.h * 0.225 };
    const p = ease(seg(t, 1.0, 2.2)), dragging = t >= 0.9 && t < 2.3;
    const stamps = [];
    if (t >= 2.3) stamps.push({ k: "in", x: 0.5, y: 0.225, a: 1 });
    if (t >= 3.9) stamps.push({ k: "asn", x: 0.76, y: 0.075, a: seg(t, 3.9, 4.25) });
    if (t >= 5.6) stamps.push({ k: "paid", x: 0.72, y: 0.87, r: 8, a: seg(t, 5.6, 5.95) });
    const c = mouse(t, [[0, 1130, 660], [0.8, from.x, from.y], [1.0, from.x, from.y], [2.2, to.x, to.y], [2.6, to.x, to.y], [3.7, 1055, 432], [4.4, 1055, 432], [5.4, 1055, 314], [6.2, 1055, 314], [7, 1100, 600]], [3.8, 5.5]);
    if (dragging) c.down = 1;
    return {
      t, docs: [{ k: 0, art: "r1", n: 2, title: tr("Stromrechnung"), sub: tr("2 Seiten · Stadtwerke"), icon: "open" }], sel: 0,
      strip: ["r1", "r2"], cur: 0, page: "r1", stamps, cursor: c,
      drag: dragging ? { k: "in", x: lerp(from.x, to.x, p), y: lerp(from.y, to.y, p) } : null,
      insp: inspector({ title: tr("Stromrechnung"), badge: "open", stamps: true }),
    };
  }

  // ---- Szene 4: Metadaten und Senden -----------------------------------------
  function sceneSend(t) {
    const type = (s, at) => s.slice(0, Math.floor(clamp((t - at) / 0.11, 0, s.length)));
    const f = { title: type(tr("Stromrechnung"), 0.4), tags: [] };
    let focus = "title", list = null;
    if (t >= 2.1) { focus = "corr"; f.corr = type(tr("sta"), 2.2); if (t >= 2.4) list = [tr("Stadtwerke Musterstadt"), tr("Stadtbibliothek")]; }
    if (t >= 3.2) { f.corr = tr("Stadtwerke Musterstadt"); focus = "type"; f.type = type(tr("re"), 3.4); list = t >= 3.55 ? [tr("Rechnung"), tr("Reisebeleg")] : null; }
    if (t >= 4.2) { f.type = tr("Rechnung"); focus = "tag"; f.tag = type(tr("st"), 4.4); list = t >= 4.55 ? [tr("Steuer 2026"), tr("Strom")] : null; }
    if (t >= 5.2) { f.tags = [tr("Steuer 2026")]; f.tag = ""; list = null; }
    if (t >= 5.7) focus = null;
    const sent = t >= 7.0;
    const doneAt = [8.1, 8.5, 8.9];
    const mk = (k, art, n, title, sub) => ({ k, art, n, title, sub, icon: !sent ? (k === 0 ? "open" : "") : t >= doneAt[k] ? "done" : "spin" });
    const name = f.title || tr("Dokument 1");
    return {
      t, sel: 0, strip: ["r1", "r2"], cur: 0, page: "r1",
      stamps: [{ k: "in", x: 0.5, y: 0.225 }, { k: "asn", x: 0.76, y: 0.075 }],
      docs: [mk(0, "r1", 2, name, t >= 3.2 ? tr("2 Seiten · Stadtwerke") : tr("2 Seiten")), mk(1, "m1", 3, tr("Mietvertrag"), tr("3 Seiten")), mk(2, "b1", 1, tr("Beitragsanpassung"), tr("1 Seite"))],
      press: { send: pulse(t, 6.9) },
      insp: inspector({ title: name, badge: !sent ? "open" : t >= 8.1 ? "done" : "send", f, focus, list, send: tr("3 an Paperless senden"), off: sent }),
      cursor: { ...mouse(t, [[0, 1000, 700], [5.7, 1000, 700], [6.6, 1020, 426], [8, 1020, 426], [9, 960, 680]], [6.9]), a: seg(t, 5.5, 5.8) },
    };
  }

  // ---- Szene 5: Blatt einlegen genügt ----------------------------------------
  function sceneAutoScan(t) {
    const sheets = [[0.4, "m2"], [3.4, "m3"]];
    const pages = ["m1"];
    let scan = null, feed = 0, art = "m2";
    for (const [at, k] of sheets) {
      if (t >= at) { feed = seg(t, at, at + 2.4); art = k; }
      if (t >= at + 0.95) { pages.push(k); if (t < at + 2.2) scan = ease(seg(t, at + 0.95, at + 2.2)); }
    }
    return {
      t, scan, sel: 0, strip: pages, cur: pages.length - 1, page: pages[pages.length - 1],
      docs: [{ k: 0, art: "m1", n: pages.length, title: tr("Mietvertrag"), sub: pageCount(pages.length), icon: "open" }],
      insp: inspector({ title: tr("Mietvertrag"), badge: "open", f: { title: tr("Mietvertrag"), corr: tr("Hausverwaltung Beispiel"), type: tr("Vertrag") } }),
      foot: `<div class="dev"><div class="sheet">${paper(art)}</div><div class="slot"></div><div class="body"><i></i><b></b></div></div>`,
      footStyle: (el) => {
        const y = feed < 0.35 ? lerp(-190, -128, ease(feed / 0.35)) : lerp(-128, 70, ease((feed - 0.35) / 0.65));
        const sh = el.querySelector(".sheet");
        sh.style.transform = `translate(-50%, ${y}px)`;
        sh.style.opacity = feed <= 0 ? 0 : clamp(feed * 8);
        el.querySelector(".body i").style.background = scan != null ? "#d6ff3f" : "#3fae72";
      },
    };
  }

  // ---- Szene 6: Dokument aus Paperless holen und als neue Version senden ------
  function archiveWindow(o) {
    const rows = o.rows.map((r) => `<div class="ar${r.k === o.sel ? " sel" : ""}"><div class="th">${paper(r.art)}</div><div class="tx"><b>${r.title}</b><small>${r.sub}</small></div></div>`).join("");
    const menu = o.menu ? `<div class="vm"><div class="hi">${tr("Neueste Version")}</div><div>${tr("Version 2 – Bearbeitet mit Scanless")}</div><div>${tr("Version 1 (Original)")}</div></div>` : "";
    return `<div class="aw"><div class="al"><div class="sl-lights"><i></i><i></i><i></i></div>
      <div class="q">${ICON.find}${o.q ? `<span>${o.q}</span>` : ""}${o.typing ? '<s class="caret"></s>' : ""}${o.q ? "" : `<span class="ph">${tr("Titel und Inhalt durchsuchen")}</span>`}</div>${rows}<em>${o.count}</em></div>
      <div class="av"><div class="at"><b>${o.title || tr("Paperless-Archiv")}</b>${o.versions ? `<span class="vp">${tr("Neueste Version")} ⌄</span>` : ""}<span class="ed${o.title ? "" : " off"}">${ICON.edit}${tr("Bearbeiten")}</span></div>
      <div class="ap">${o.page ? paper(o.page) : `<p>${tr("Kein Dokument gewählt")}</p>`}</div>${menu}</div></div>`;
  }
  function sceneArchive(t) {
    const q = tr("mietv").slice(0, Math.floor(clamp((t - 0.7) / 0.13, 0, 5)));
    const all = [
      { k: "b", art: "b1", title: tr("Beitragsanpassung"), sub: tr("18.12.2026 · 1 Seite") },
      { k: "r", art: "r1", title: tr("Stromrechnung"), sub: tr("02.12.2026 · 2 Seiten") },
      { k: "m", art: "m1", title: tr("Mietvertrag"), sub: tr("14.03.2026 · 2 Seiten") },
    ];
    const found = t >= 1.6, picked = t >= 2.6, back = t >= 9.4;
    const scanAt = 5.2, sentAt = 7.7, doneAt = 8.6;
    const added = t >= scanAt + 0.2, sent = t >= sentAt, done = t >= doneAt;
    const scan = added && t < scanAt + 1.3 ? ease(seg(t, scanAt + 0.2, scanAt + 1.3)) : null;
    const strip = added ? ["m1", "m2", "m3"] : ["m1", "m2"];
    const archive = back
      ? { a: out(seg(t, 9.4, 9.8)), html: archiveWindow({ q: tr("mietv"), rows: [{ ...all[2], sub: tr("3 Seiten · 2 Versionen") }], sel: "m", count: tr("1 Treffer"), title: tr("Mietvertrag"), page: "m1", versions: true, menu: t >= 10.4 }) }
      : { a: 1 - ease(seg(t, 4.0, 4.4)), html: archiveWindow({ q, typing: !found, rows: found ? [all[2]] : all, sel: picked ? "m" : "", count: found ? tr("1 Treffer") : tr("3 Dokumente, neueste zuerst"), title: picked ? tr("Mietvertrag") : "", page: picked ? "m1" : "" }) };
    const copy = { k: 1, art: "m1", n: strip.length, title: tr("Mietvertrag"), sub: `<span class="tight">${added ? tr("Neue Version · 3 Seiten") : tr("Aus Paperless · 2 Seiten")}</span>`, icon: done ? "done" : sent ? "spin" : "open", a: out(seg(t, 3.9, 4.4)) };
    const docs = [{ k: 0, art: "r1", n: 2, title: tr("Stromrechnung"), sub: tr("2 Seiten · Stadtwerke"), icon: "done" }];
    if (t >= 3.9) docs.push(copy);
    const own = t >= 3.9;
    return {
      t, scan, docs, sel: own ? 1 : 0, archive, under: "m2",
      strip: own ? strip : ["r1", "r2"], cur: own ? strip.length - 1 : 0, page: own ? strip[strip.length - 1] : "r1",
      press: { edit: pulse(t, 3.7), scan: pulse(t, scanAt), send: pulse(t, sentAt - 0.1) },
      insp: own
        ? inspector({ title: tr("Mietvertrag"), badge: done ? "done" : sent ? "send" : "open", copy: added ? tr("Wird als neue Version gesendet") : tr("Noch nichts geändert"), f: { title: tr("Mietvertrag"), corr: tr("Hausverwaltung Beispiel"), type: tr("Vertrag") }, off: !added || sent })
        : inspector({ title: tr("Stromrechnung"), badge: "done", f: { title: tr("Stromrechnung"), corr: tr("Stadtwerke Musterstadt"), type: tr("Rechnung") }, off: true }),
      cursor: mouse(t, [[0, 560, 560], [1.7, 560, 560], [2.4, 420, 205], [2.8, 420, 205], [3.6, 1080, 84], [4.2, 1080, 84], [5.1, 480, 82], [5.8, 480, 82], [7.5, 1010, 516], [8.4, 1010, 516], [9.4, 940, 300], [10.2, 930, 84], [10.8, 930, 84], [11.6, 900, 176]], [2.5, 3.7, scanAt, sentAt - 0.1, 10.3]),
    };
  }

  // ---- Szene 7: Vorschläge der lokalen KI -------------------------------------
  function sceneSuggestions(t) {
    const readAt = 2.0, titleAt = 4.2, allAt = 6.6;
    const ready = t >= readAt, titled = t >= titleAt, all = t >= allAt;
    const f = { title: titled ? tr("Strom Dezember") : "", tags: [] };
    if (all) { f.corr = tr("Stadtwerke Musterstadt"); f.type = tr("Rechnung"); f.tags = [tr("Strom"), tr("Steuer 2026")]; }
    const tips = ready && !all ? { title: titled ? [] : [tr("Strom Dezember")], corr: [tr("Stadtwerke Musterstadt")], type: [tr("Rechnung")], tag: [tr("Strom"), tr("Steuer 2026")] } : null;
    const name = f.title || tr("Dokument 1");
    return {
      t, sel: 0, strip: ["r1", "r2"], cur: 0, page: "r1",
      docs: [{ k: 0, art: "r1", n: 2, title: name, sub: all ? tr("2 Seiten · Stadtwerke") : tr("2 Seiten"), icon: "open" }],
      press: { all: pulse(t, allAt - 0.1) },
      insp: inspector({ title: name, badge: "open", f, tips, ai: !ready ? "busy" : all ? null : "ready" }),
      cursor: mouse(t, [[0, 860, 640], [2.8, 860, 640], [3.9, 1010, 230], [4.7, 1010, 230], [6.2, 1060, 128], [7.2, 1060, 128], [8.6, 880, 660]], [titleAt - 0.1, allAt - 0.1]),
    };
  }

  // ---- Szene 8: der ganze Weg, Einstieg der Website ----------------------------
  // Scannen, Seiten anordnen, Metadaten übernehmen und in Paperless ablegen.
  function sceneOverview(t) {
    const scans = [[0.5, "m3"], [2.0, "m2"]]; // Seite 3 kommt vor Seite 2 aus dem Einzug
    const grab = 4.4, drop = 5.6, readyAt = 6.3, allAt = 7.9, sentAt = 9.7, doneAt = 10.8;
    let strip = ["m1"], scan = null, press = 0;
    for (const [at, k] of scans) {
      press = Math.max(press, pulse(t, at));
      if (t < at + 0.2) continue;
      strip.push(k);
      if (t < at + 1.25) scan = ease(seg(t, at + 0.2, at + 1.25));
    }
    const dragging = t >= grab && t < drop, sorted = t >= drop;
    if (sorted) strip = ["m1", "m2", "m3"];
    const cur = sorted ? 1 : strip.length - 1;
    const p = ease(seg(t, grab + 0.1, drop - 0.15));
    const all = t >= allAt, sent = t >= sentAt, done = t >= doneAt;
    const f = all ? { title: tr("Mietvertrag"), corr: tr("Hausverwaltung Beispiel"), type: tr("Vertrag"), tags: [tr("Wohnung")] } : { tags: [] };
    const tips = t >= readyAt && !all ? { title: [tr("Mietvertrag")], corr: [tr("Hausverwaltung Beispiel")], type: [tr("Vertrag")], tag: [tr("Wohnung")] } : null;
    const name = f.title || tr("Dokument 2");
    const step = t < 3.6 ? 0 : t < 6.1 ? 1 : 2;
    const c = mouse(t, [[0, 700, 690], [3.4, 700, 690], [4.2, 651, 611], [grab, 651, 611], [drop, 548, 611], [5.9, 548, 611], [7.6, 1050, 128], [8.4, 1050, 128], [9.4, 1010, 440], [10.2, 1010, 440], [11.6, 900, 660]], [allAt - 0.1, sentAt - 0.1]);
    if (dragging) { c.down = 1; c.x = lerp(651, 548, p); c.y = 611 - 58 * clamp(Math.sin(p * Math.PI) * 1.6); }
    return {
      t, scan, sel: 1, strip, cur, page: strip[cur], cursor: { ...c, a: seg(t, 3.2, 3.6) },
      press: { scan: press, all: pulse(t, allAt - 0.1), send: pulse(t, sentAt - 0.1) },
      docs: [
        { k: 0, art: "r1", n: 2, title: tr("Stromrechnung"), sub: tr("2 Seiten · Stadtwerke"), icon: "done" },
        { k: 1, art: "m1", n: strip.length, title: name, sub: pageCount(strip.length), icon: done ? "done" : sent ? "spin" : "open" },
      ],
      lift: dragging ? 2 : null, mark: dragging && p > 0.45 ? 1 : null,
      drag: dragging ? { page: "m2", x: lerp(651, 548, p), y: 611 - 58 * clamp(Math.sin(p * Math.PI) * 1.6) } : null,
      insp: inspector({ title: name, badge: done ? "done" : sent ? "send" : "open", f, tips, off: sent, ai: t < 3.3 || all ? null : tips ? "ready" : "busy" }),
      foot: `<div class="steps">${[tr("Scannen"), tr("Seiten anordnen"), tr("Metadaten erfassen und ablegen")].map((x, i) => `<span class="${i === step ? "on" : ""}">${x}</span>`).join("")}</div>`,
    };
  }

  const SCENES = {
    ueberblick: { fn: sceneOverview, dur: 13, still: 5.2, crop: [250, 0, 950, 810], alt: tr("Drei Seiten eines Mietvertrags werden gescannt und per Ziehen in die richtige Reihenfolge gebracht. Titel, Korrespondent, Dokumenttyp und Tag werden aus den Vorschlägen übernommen, danach landet das Dokument in Paperless.") },
    trennen: { fn: sceneSplitWhileScanning, dur: 10, still: 5.4, crop: [0, 0, 860, 810], alt: tr("Leertaste scannt die nächste Seite ins selbe Dokument, die Taste N beginnt ein neues.") },
    schere: { fn: sceneScissors, dur: 8.6, still: 2.4, crop: [255, 55, 650, 650], alt: tr("Ein Klick auf die Schere trennt ein Dokument ab der gewählten Seite, ein weiterer Klick fügt es wieder zusammen.") },
    stempel: { fn: sceneStamps, dur: 8, still: 6.8, crop: [442, 0, 750, 750], alt: tr("Ein Eingangsstempel wird auf die Rechnung gezogen, ASN-Etikett und Bezahlt-Stempel folgen per Klick.") },
    senden: { fn: sceneSend, dur: 10.4, still: 5.0, crop: [720, 0, 480, 480], alt: tr("Korrespondent, Dokumenttyp und Tag werden getippt und ausgewählt, danach gehen drei Dokumente an Paperless.") },
    einlegen: { fn: sceneAutoScan, dur: 7, still: 2.1, crop: [250, 155, 660, 660], alt: tr("Ein Blatt wird in den Scanner gelegt, der Scan startet von selbst.") },
    vorschlaege: { fn: sceneSuggestions, dur: 10.5, still: 3.0, crop: [442, 0, 750, 750], alt: tr("Scanless schlägt zu einer gescannten Stromrechnung Titel, Korrespondent, Dokumenttyp und Tags vor. Ein Klick übernimmt den Titel, ein weiterer alle übrigen Vorschläge.") },
    archiv: { fn: sceneArchive, dur: 13, still: 11.8, crop: [250, 0, 950, 750], alt: tr("Ein Mietvertrag wird im Paperless-Archiv gesucht und geöffnet, eine Seite dazugescannt und das Ergebnis als neue Version gesendet. Das Original bleibt als Version 1 erhalten.") },
  };

  function mount(root, name, opt = {}) {
    const scene = SCENES[name], app = new App(root);
    root.setAttribute("role", "img");
    root.setAttribute("aria-label", scene.alt);
    return { ...scene, seek: (t) => app.render(scene.fn(t)), root };
  }
  window.ScanlessScenes = { mount, SCENES, W, H, paper, ease, out, seg, clamp, lerp };
})();
