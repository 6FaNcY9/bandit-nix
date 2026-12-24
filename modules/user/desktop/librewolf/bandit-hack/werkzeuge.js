// Deine Werkzeuge. Ein Eintrag in der Liste unten = ein Punkt im Menü der Seitenleiste.
//
// So baust du ein neues Werkzeug:
//   1. Diesen Block kopieren und in die Liste "werkzeuge" einfügen:
//
//        {
//          name: "Text umdrehen",
//          beschreibung: "Dreht den Text um: abc wird cba.",
//          lauf: (text) => [...text].reverse().join(""),
//        },
//
//   2. "name", "beschreibung" und "lauf" ändern. "lauf" bekommt den Text aus dem Eingabe-Feld
//      und gibt den neuen Text zurück. Es darf auch "async" sein.
//   3. Klappt etwas nicht: throw new Error("Satz für dich"). Der Satz steht dann rot in der Leiste.
//   4. Neu bauen, dann hack-browser neu starten.
//
// Alles läuft lokal. Netz-Zugriffe (fetch) sind für die Seitenleiste gesperrt.

const zuBytes = (text) => new TextEncoder().encode(text);
const zuHex = (bytes) => [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");

// Bytes as text; not valid UTF-8 (a key, a hash, packed data): shown as hex instead of mangled.
function zeigeBytes(bytes) {
  try {
    return new TextDecoder("utf-8", {fatal: true, ignoreBOM: true}).decode(bytes);
  } catch {
    return `(kein Text, hier als Hex)\n${zuHex(bytes)}`;
  }
}

function base64Bytes(text) {
  // Accepts the URL-safe alphabet and missing padding.
  const rein = text.replace(/\s+/g, "").replace(/-/g, "+").replace(/_/g, "/").replace(/=+$/, "");
  if (!/^[A-Za-z0-9+/]*$/.test(rein) || rein.length % 4 === 1) throw new Error("Das ist kein gültiges Base64.");
  return Uint8Array.from(atob(rein), (z) => z.charCodeAt(0));
}

function base64Schreiben(text) {
  let binaer = "";
  for (const b of zuBytes(text)) binaer += String.fromCharCode(b);
  return btoa(binaer);
}

function hexBytes(text) {
  // Accepts "48 65", "48:65", "0x48,0x65" and "\x48\x65".
  const gruppen = text.split(/0x|\\x|[\s:,]/i).filter(Boolean);
  if (!gruppen.every((g) => /^[0-9a-f]+$/i.test(g))) throw new Error("Das ist kein gültiges Hex.");
  // Joining "4:8" would silently make the one byte 48.
  if (gruppen.some((g) => g.length % 2)) throw new Error("Jedes Byte braucht zwei Stellen: 04 statt 4.");
  const rein = gruppen.join("");
  return Uint8Array.from(rein.match(/../g) ?? [], (paar) => parseInt(paar, 16));
}

function urlLesen(text) {
  try {
    return decodeURIComponent(text);
  } catch {
    throw new Error("Kaputte %-Zeichen: Das lässt sich nicht als URL-Text lesen.");
  }
}

const htmlNamen = new Map([["amp", "&"], ["lt", "<"], ["gt", ">"], ["quot", '"'], ["apos", "'"], ["nbsp", "\u00a0"]]);
const htmlZeichen = {"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"};

function htmlLesen(text) {
  return text.replace(/&(?:#x([0-9a-f]+)|#([0-9]+)|([a-z]+));/gi, (ganz, hex, dez, name) => {
    if (name) return htmlNamen.get(name) ?? ganz;
    const punkt = hex ? parseInt(hex, 16) : parseInt(dez, 10);
    return punkt <= 0x10ffff ? String.fromCodePoint(punkt) : ganz;
  });
}

const jwtZeiten = {iat: "ausgestellt", nbf: "gültig ab", exp: "läuft ab"};

function jwtTeil(teil, was) {
  try {
    const roh = new TextDecoder("utf-8", {fatal: true}).decode(base64Bytes(teil));
    const wert = JSON.parse(roh);
    if (wert && typeof wert === "object") return [wert, roh];
  } catch {
    // same message for bad Base64, bad UTF-8 and bad JSON
  }
  throw new Error(`Der Teil "${was}" ist kein lesbares JSON.`);
}

export function jwtLesen(text, jetzt = Date.now()) {
  const teile = text.trim().replace(/^Bearer\s+/i, "").split(".");
  if (teile.length === 5) throw new Error("Das ist ein verschlüsseltes Token (JWE). Ohne Schlüssel nicht lesbar.");
  if (teile.length !== 3) throw new Error("Ein JWT hat drei Teile mit Punkten dazwischen: aaa.bbb.ccc");
  const [kopf, kopfRoh] = jwtTeil(teile[0], "Header");
  const [inhalt, inhaltRoh] = jwtTeil(teile[1], "Payload");
  const zeiten = Object.entries(jwtZeiten)
    .filter(([feld]) => feld in inhalt)
    .map(([feld, wort]) => {
      const tag = new Date(typeof inhalt[feld] === "number" ? inhalt[feld] * 1000 : NaN);
      if (Number.isNaN(tag.getTime())) return `${feld} (${wort}): kein lesbares Datum`;
      const vorbei = feld === "exp" ? (tag.getTime() <= jetzt ? " → abgelaufen" : " → noch gültig") : "";
      return `${feld} (${wort}): ${tag.toISOString().slice(0, 19).replace("T", " ")} UTC${vorbei}`;
    });
  return [
    "Signatur: NICHT geprüft. Der Inhalt kann gefälscht sein.",
    `Header:\n${JSON.stringify(kopf, null, 2)}`,
    `Payload:\n${JSON.stringify(inhalt, null, 2)}`,
    ...(zeiten.length ? [zeiten.join("\n")] : []),
    // JSON.parse rounds big numbers, turns 1.0 into 1 and keeps only the last of two equal keys.
    `Roh, genau so steht es im Token:\n${kopfRoh}\n${inhaltRoh}`,
    `Signatur-Teil: ${teile[2] || "(leer)"}`,
  ].join("\n\n");
}

// MD5 (RFC 1321). WebCrypto does not offer it.
export function md5(bytes) {
  const drehung = [[7, 12, 17, 22], [5, 9, 14, 20], [4, 11, 16, 23], [6, 10, 15, 21]];
  const daten = new Uint8Array((((bytes.length + 8) >> 6) + 1) * 64);
  daten.set(bytes);
  daten[bytes.length] = 0x80;
  const sicht = new DataView(daten.buffer);
  sicht.setUint32(daten.length - 8, (bytes.length * 8) >>> 0, true);
  sicht.setUint32(daten.length - 4, Math.floor(bytes.length / 0x20000000), true);
  const summe = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476];
  for (let block = 0; block < daten.length; block += 64) {
    let [a, b, c, d] = summe;
    for (let i = 0; i < 64; i++) {
      const runde = i >> 4;
      const [f, g] = [
        [(b & c) | (~b & d), i],
        [(d & b) | (~d & c), (5 * i + 1) % 16],
        [b ^ c ^ d, (3 * i + 5) % 16],
        [c ^ (b | ~d), (7 * i) % 16],
      ][runde];
      const k = Math.floor(Math.abs(Math.sin(i + 1)) * 2 ** 32);
      const x = (a + f + k + sicht.getUint32(block + g * 4, true)) | 0;
      const s = drehung[runde][i % 4];
      [a, d, c, b] = [d, c, b, (b + ((x << s) | (x >>> (32 - s)))) | 0];
    }
    [a, b, c, d].forEach((wert, i) => (summe[i] = (summe[i] + wert) >>> 0));
  }
  const aus = new DataView(new ArrayBuffer(16));
  summe.forEach((wert, i) => aus.setUint32(i * 4, wert, true));
  return zuHex(new Uint8Array(aus.buffer));
}

const sha = (art) => async (text) => zuHex(new Uint8Array(await crypto.subtle.digest(art, zuBytes(text))));

export const werkzeuge = [
  {
    name: "Base64 schreiben",
    beschreibung: "Text wird Base64.",
    lauf: base64Schreiben,
  },
  {
    name: "Base64 lesen",
    beschreibung: "Base64 wird Text. Geht auch mit der URL-Form (- und _).",
    lauf: (text) => zeigeBytes(base64Bytes(text)),
  },
  {
    name: "URL schreiben",
    beschreibung: "Sonderzeichen werden %-Zeichen: Leerzeichen wird %20.",
    lauf: (text) => encodeURIComponent(text.toWellFormed()),
  },
  {
    name: "URL lesen",
    beschreibung: "%-Zeichen werden Text. Ein + bleibt ein +.",
    lauf: urlLesen,
  },
  {
    name: "Hex schreiben",
    beschreibung: "Text wird Hex: A wird 41.",
    lauf: (text) => zuHex(zuBytes(text)),
  },
  {
    name: "Hex lesen",
    beschreibung: "Hex wird Text. Geht auch mit Leerzeichen, 0x und \\x.",
    lauf: (text) => zeigeBytes(hexBytes(text)),
  },
  {
    name: "HTML schreiben",
    beschreibung: "< > & und Anführungszeichen werden HTML-Zeichen: < wird &lt;",
    lauf: (text) => text.replace(/[&<>"']/g, (z) => htmlZeichen[z]),
  },
  {
    name: "HTML lesen",
    beschreibung: "HTML-Zeichen werden Text: &lt; &#60; &#x3c; werden <. Seltene Namen bleiben stehen.",
    lauf: htmlLesen,
  },
  {
    name: "JWT lesen",
    beschreibung: "Zeigt Header, Payload und Ablauf-Datum. Die Signatur wird nicht geprüft.",
    lauf: (text) => jwtLesen(text),
  },
  {
    name: "MD5",
    beschreibung: "Prüfsumme MD5 vom Text.",
    lauf: (text) => md5(zuBytes(text)),
  },
  {
    name: "SHA-1",
    beschreibung: "Prüfsumme SHA-1 vom Text.",
    lauf: sha("SHA-1"),
  },
  {
    name: "SHA-256",
    beschreibung: "Prüfsumme SHA-256 vom Text.",
    lauf: sha("SHA-256"),
  },
];
