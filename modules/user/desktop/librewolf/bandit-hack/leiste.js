// The sidebar. Everything that comes from a page goes through textContent, never through innerHTML.
import {werkzeuge} from "./werkzeuge.js";

const $ = (id) => document.getElementById(id);

function teil(art, text, klasse) {
  const element = document.createElement(art);
  element.textContent = text;
  if (klasse) element.className = klasse;
  return element;
}

// --- Werkzeuge ---
$("wahl").append(...werkzeuge.map(({name}, i) => new Option(name, i)));

let lauf = 0;
async function rechnen() {
  const nummer = ++lauf;
  const werkzeug = werkzeuge[$("wahl").value];
  const text = $("eingabe").value;
  $("beschreibung").textContent = werkzeug.beschreibung;
  let ergebnis = "";
  let fehler = false;
  try {
    if (text) ergebnis = await werkzeug.lauf(text);
  } catch (e) {
    ergebnis = e.message;
    fehler = true;
  }
  if (nummer !== lauf) return; // a newer input is already being worked on
  $("ausgabe").value = ergebnis;
  $("ausgabe").classList.toggle("fehler", fehler);
}
$("wahl").addEventListener("change", rechnen);
$("eingabe").addEventListener("input", rechnen);
$("kopieren").addEventListener("click", () => navigator.clipboard.writeText($("ausgabe").value));
rechnen();

// --- Diese Seite ---
const flagge = (da, name) => teil("span", `${da ? "✓" : "✗"} ${name}  `, da ? "gut" : "schlecht");

function headerZeile({name, zweck, wert}) {
  const zeile = document.createElement("li");
  zeile.append(flagge(wert !== null, name), teil("div", wert ?? `fehlt: ${zweck}`, "leise"));
  return zeile;
}

function cookieZeile({host, name, secure, httpOnly, sameSite}) {
  const zeile = document.createElement("li");
  zeile.append(
    teil("strong", name),
    teil("span", ` (${host})`, "leise"),
    document.createElement("br"),
    flagge(secure, "Secure"),
    flagge(httpOnly, "HttpOnly"),
    flagge(sameSite !== null, sameSite === null ? "SameSite" : `SameSite=${sameSite}`),
  );
  return zeile;
}

const {id: fenster} = await browser.windows.getCurrent();
let aktiverTab;
let abruf = 0;

async function seiteZeigen() {
  const nummer = ++abruf;
  const [tab] = await browser.tabs.query({active: true, windowId: fenster});
  if (nummer !== abruf) return; // a newer call is already running
  aktiverTab = tab?.id;
  const {seite, containerAn} = await browser.runtime.sendMessage({art: "seite", tabId: aktiverTab});
  if (nummer !== abruf) return;
  $("container").checked = containerAn;
  // "Zurück" shows a kept page without a new response, so the data can belong to another address.
  const ohneAnker = (url) => url.split("#")[0];
  const andere = seite && ohneAnker(tab.url) !== ohneAnker(seite.url);
  $("adresse").textContent = seite
    ? `${seite.status} ${seite.url}${andere ? " (der Tab zeigt jetzt etwas anderes: Seite neu laden)" : ""}`
    : "Noch nichts gesehen. Lade die Seite neu.";
  $("header").replaceChildren(...(seite?.header ?? []).map(headerZeile));
  $("cookies").replaceChildren(
    ...(seite?.cookies.length ? seite.cookies.map(cookieZeile) : [teil("li", "keine", "leise")]),
  );
}

browser.tabs.onActivated.addListener(({windowId}) => windowId === fenster && seiteZeigen());
// The address changes only after the headers arrived, and "Zurück" brings no headers at all.
browser.tabs.onUpdated.addListener((tabId) => tabId === aktiverTab && seiteZeigen(), {
  windowId: fenster,
  properties: ["url", "status"],
});
browser.runtime.onMessage.addListener(({art, tabId}) => {
  if (art === "neu" && tabId === aktiverTab) seiteZeigen();
});

// --- Container im Proxy ---
$("container").addEventListener("change", (e) => browser.runtime.sendMessage({art: "schalten", an: e.target.checked}));

seiteZeigen();
