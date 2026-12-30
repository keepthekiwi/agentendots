const root = document.documentElement;
const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
const $ = (id) => document.getElementById(id);
const words = {
  en: {
    head: "Agents", count: (n) => `${n} active`, add: "Add a line here", remove: "Remove this line", name: "Name of the line",
    work: "working", need: "needs you", done: "done",
    titles: ["Write the proposal", "Check the contract", "Redesign the website", "Sort the invoices", "Find the login bug"], line: "Clients",
    hint: "Try it: rest the mouse between two sessions, then click the line.",
    touch: "Try it: tap a line between two sessions.",
    typing: "Type a name and press Enter. Enter alone leaves a plain line.",
    set: "Drag the line to move it. The × removes it.",
    gone: "Removed. Add another one wherever you like.",
    open: (t) => `In the app, this click opens “${t}”.`,
    title: document.title, about: document.querySelector("meta[name=description]").content,
  },
  de: {
    head: "Agenten", count: (n) => `${n} aktiv`, add: "Hier eine Linie einfügen", remove: "Linie entfernen", name: "Name der Linie",
    work: "arbeitet", need: "wartet auf dich", done: "fertig",
    titles: ["Angebot schreiben", "Vertrag prüfen", "Website überarbeiten", "Rechnungen sortieren", "Fehler im Login suchen"], line: "Kunden",
    hint: "Probier es aus: Lass die Maus kurz zwischen zwei Sitzungen stehen und klick auf die Linie.",
    touch: "Probier es aus: Tipp auf eine Linie zwischen zwei Sitzungen.",
    typing: "Tipp einen Namen ein und drück Enter. Ohne Namen bleibt es eine schlichte Linie.",
    set: "Zieh die Linie, um sie zu verschieben. Das × entfernt sie.",
    gone: "Entfernt. Du kannst überall eine neue setzen.",
    open: (t) => `In der App öffnet dieser Klick „${t}“.`,
    title: "AgentenDots: Sieh, welcher Agent dich braucht",
    about: "AgentenDots ist ein kostenloses Tool für den Mac. Es zeigt neben der Kamera für jede Sitzung von Claude und ChatGPT einen Punkt: arbeitet, wartet auf dich oder fertig. Kein Konto, kein Netzwerk, Open Source.",
  },
};
let lang = "en", hint = matchMedia("(hover: none)").matches ? "touch" : "hint", opened = null, editing = null, dragging = null;
/* A session has a number, a line has a name. null means the example name in the current language. */
let items = [{ line: null }, { n: 0, s: "work" }, { n: 1, s: "done" }, { n: 2, s: "work" }, { n: 3, s: "need" }, { n: 4, s: "work" }];

const make = (tag, cls, text) => {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text) e.textContent = text;
  if (tag === "button") e.type = "button";
  return e;
};
const say = (key, what) => { hint = key; opened = what; showHint(); };
const showHint = () => { const h = words[lang][hint]; $("hint").textContent = typeof h === "function" ? h(words[lang].titles[opened]) : h; };

function sessionRow(item) {
  const w = words[lang], li = make("li", item.s), b = make("button", "row");
  b.append(make("span", "dot"), make("span", "t", w.titles[item.n]), make("span", "s", w[item.s]));
  b.addEventListener("click", () => {
    say("open", item.n);
    if (item.s === "need") { item.s = "work"; render(); }
  });
  li.append(b);
  return li;
}

function lineRow(item) {
  const w = words[lang], li = make("li", "line"), name = item.line === null ? w.line : item.line;
  if (editing === item) {
    const field = make("input");
    field.value = name;
    field.maxLength = 40;
    field.setAttribute("aria-label", w.name);
    const end = (save) => {
      if (editing !== item) return;
      editing = null;
      if (save) item.line = field.value.trim();
      say("set");
      render();
    };
    field.addEventListener("keydown", (e) => { if (e.key === "Enter") end(true); if (e.key === "Escape") end(false); });
    field.addEventListener("blur", () => end(true));
    li.append(field, make("span", "rest"));
    return li;
  }
  if (name) li.append(make("span", "", name));
  const x = make("button", "", "×");
  x.setAttribute("aria-label", w.remove);
  x.addEventListener("click", () => { items = items.filter((i) => i !== item); say("gone"); render(); });
  li.append(make("span", "rest"), x);
  li.addEventListener("dblclick", (e) => { if (e.target !== x) edit(item); });
  li.addEventListener("pointerdown", (e) => { if (e.target !== x && e.button === 0) dragging = item; });
  if (dragging === item) li.classList.add("drag");
  return li;
}

function edit(item) {
  editing = item;
  say("typing");
  render();
  const field = $("rows").querySelector("input");
  field.focus();
  field.select();
}

/* The place above a session. As in the app, the line only shows up after a moment. */
function gap(item) {
  const b = make("button", "gap");
  let wait;
  b.setAttribute("aria-label", words[lang].add);
  b.addEventListener("pointerenter", () => { wait = setTimeout(() => b.classList.add("on"), 600); });
  b.addEventListener("pointerleave", () => { clearTimeout(wait); b.classList.remove("on"); });
  b.addEventListener("click", () => {
    const line = { line: "" };
    items.splice(items.indexOf(item), 0, line);
    edit(line);
  });
  return b;
}

function render() {
  const w = words[lang];
  $("head").textContent = w.head;
  $("count").textContent = w.count(items.filter((i) => i.s).length);
  $("rows").replaceChildren(...items.map((item, i) => {
    const li = item.s ? sessionRow(item) : lineRow(item);
    if (item.s && !(items[i - 1] && !items[i - 1].s)) li.prepend(gap(item));
    return li;
  }));
}

addEventListener("pointermove", (e) => {
  if (!dragging) return;
  const rows = [...$("rows").children], from = items.indexOf(dragging);
  let to = rows.findIndex((li) => { const r = li.getBoundingClientRect(); return e.clientY < r.top + r.height / 2; });
  if (to < 0) to = items.length;
  if (to > from) to -= 1;
  /* A line needs a session below it, and two lines never touch. */
  const next = items.filter((i) => i !== dragging);
  if (to === from || !next[to] || !next[to].s || (next[to - 1] && !next[to - 1].s)) return;
  next.splice(to, 0, dragging);
  items = next;
  render();
});
for (const type of ["pointerup", "pointercancel"]) addEventListener(type, () => { if (dragging) { dragging = null; render(); } });

/* Now and then a session moves on, so the dots change as they do in real life. */
if (!calm) setInterval(() => {
  if (editing || dragging || document.hidden || $("island").matches(":hover, :focus-within")) return;
  const now = items.filter((i) => i.s), waiting = now.find((i) => i.s === "need"), done = now.find((i) => i.s === "done");
  const busy = now.filter((i) => i.s === "work"), pick = () => busy[Math.floor(Math.random() * busy.length)];
  if (waiting) { waiting.s = "work"; } else if (done && Math.random() < .5) { done.s = "work"; } else { pick().s = done ? "need" : "done"; }
  render();
}, 3200);

function setLang(l) {
  lang = l;
  root.lang = l;
  root.dataset.lang = l;
  document.title = words[l].title;
  document.querySelector("meta[name=description]").content = words[l].about;
  document.querySelectorAll("[data-set]").forEach((b) => b.setAttribute("aria-pressed", b.dataset.set === l));
  document.querySelectorAll("[data-img]").forEach((i) => {
    i.dataset.en ??= i.alt;
    i.src = `img/${i.dataset.img}-${l}.webp`;
    i.alt = l === "de" ? i.dataset.de : i.dataset.en;
  });
  render();
  showHint();
}
document.querySelectorAll("[data-set]").forEach((b) => b.addEventListener("click", () => setLang(b.dataset.set)));
setLang((navigator.language || "en").toLowerCase().startsWith("de") ? "de" : "en");
