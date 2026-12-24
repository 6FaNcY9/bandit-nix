// node --test werkzeuge.test.mjs   (flake check: test-bandit-hack)
import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {test} from "node:test";
import {cookieFlaggen, headerBefund, headerWert} from "./seite.js";
import {jwtLesen, md5, werkzeuge} from "./werkzeuge.js";

const lauf = (name, text) => werkzeuge.find((w) => w.name === name).lauf(text);
const b64url = (wert) => Buffer.from(typeof wert === "string" ? wert : JSON.stringify(wert)).toString("base64url");

test("every tool is complete and has its own name", () => {
  for (const w of werkzeuge) {
    assert.ok(w.name && w.beschreibung);
    assert.equal(typeof w.lauf, "function");
  }
  assert.equal(new Set(werkzeuge.map((w) => w.name)).size, werkzeuge.length);
});

test("write and read give the same text back", async () => {
  const text = `Grüße <b>&"'</b> 100% +🎩\n`;
  for (const art of ["Base64", "URL", "Hex", "HTML"]) {
    assert.equal(await lauf(`${art} lesen`, await lauf(`${art} schreiben`, text)), text, art);
  }
});

test("known values", () => {
  assert.equal(lauf("Base64 schreiben", "Grüße"), "R3LDvMOfZQ==");
  assert.equal(lauf("Base64 lesen", "R3LD\nvMOfZQ"), "Grüße");
  assert.equal(lauf("Base64 lesen", "Pz8_"), "???");
  assert.match(lauf("Base64 lesen", "//79"), /kein Text.*\nfffefd$/);
  assert.equal(lauf("URL schreiben", "a b&c=1/ü"), "a%20b%26c%3D1%2F%C3%BC");
  assert.equal(lauf("Hex lesen", "0x48, 0x69"), "Hi");
  assert.equal(lauf("Hex lesen", "\\x48\\x69"), "Hi");
  assert.equal(lauf("Hex lesen", "4869 48:69\n"), "HiHi");
  assert.equal(lauf("HTML schreiben", `<a href="x">'&`), "&lt;a href=&quot;x&quot;&gt;&#39;&amp;");
  assert.equal(lauf("HTML lesen", "&lt;&#60;&#x3C;&amp;lt; &unbekannt; &#x110000;"), "<<<&lt; &unbekannt; &#x110000;");
});

test("bad input gives a German sentence", () => {
  for (const [name, text] of [["Base64 lesen", "a*b"], ["Base64 lesen", "abcde"], ["URL lesen", "%zz"], ["Hex lesen", "abc"], ["Hex lesen", "0x4, 0x8"], ["Hex lesen", "4:8"], ["Hex lesen", "zz"], ["JWT lesen", "a.b"], ["JWT lesen", "a.b.c.d.e"], ["JWT lesen", "e30.bm8.x"]]) {
    assert.throws(() => lauf(name, text), Error, `${name} ${text}`);
  }
});

test("JWT: header, payload, dates, and the signature is not checked", () => {
  const token = (inhalt) => `Bearer ${b64url({alg: "none"})}.${b64url(inhalt)}.`;
  const jetzt = Date.UTC(2026, 11, 24);
  const alt = jwtLesen(token({sub: "grüße", exp: 1700000000}), jetzt);
  assert.match(alt, /Signatur: NICHT geprüft/);
  assert.match(alt, /"alg": "none"/);
  assert.match(alt, /"sub": "grüße"/);
  assert.match(alt, /exp \(läuft ab\): 2023-11-14 22:13:20 UTC → abgelaufen/);
  // JSON.parse would lose all three; the raw line keeps them.
  const roh = '{"id":12345678901234567890,"rolle":"user","rolle":"admin","v":1.0}';
  assert.ok(jwtLesen(token(roh), jetzt).includes(roh));
  assert.match(jwtLesen(token({exp: 4000000000}), jetzt), /→ noch gültig/);
  assert.match(jwtLesen(token({exp: 1e20}), jetzt), /exp .*kein lesbares Datum/);
  assert.match(jwtLesen(token({exp: "x"}), jetzt), /exp .*kein lesbares Datum/);
});

test("hashes match node, also around the MD5 block borders", async () => {
  for (const laenge of [0, 1, 55, 56, 63, 64, 65, 119, 120, 1000]) {
    const daten = new Uint8Array(laenge).map((_, i) => (i * 7) % 256);
    assert.equal(md5(daten), createHash("md5").update(daten).digest("hex"), `MD5 ${laenge}`);
  }
  for (const [name, art] of [["MD5", "md5"], ["SHA-1", "sha1"], ["SHA-256", "sha256"]]) {
    assert.equal(await lauf(name, "Grüße"), createHash(art).update("Grüße").digest("hex"));
  }
});

test("security headers: present with value, missing as null", () => {
  const befund = headerBefund([{name: "X-Frame-Options", value: "DENY"}]);
  assert.equal(befund.find((h) => h.name === "x-frame-options").wert, "DENY");
  assert.equal(befund.find((h) => h.name === "content-security-policy").wert, null);
});

test("cookies: flags by name, never a value", () => {
  const befund = cookieFlaggen([
    {name: "Set-Cookie", value: "sid=geheim; Path=/; Secure; HttpOnly; SameSite=Lax\nrolle=geheim"},
    {name: "set-cookie", value: "geheim-ohne-name; secure"},
    {name: "Server", value: "x"},
  ]);
  assert.deepEqual(befund, [
    {name: "sid", secure: true, httpOnly: true, sameSite: "Lax"},
    {name: "rolle", secure: false, httpOnly: false, sameSite: null},
    {name: "(ohne Namen)", secure: true, httpOnly: false, sameSite: null},
  ]);
  assert.ok(!JSON.stringify(befund).includes("geheim"));
});

test("container name is safe as a header value", () => {
  assert.equal(headerWert("Admin 1"), "Admin 1");
  assert.equal(headerWert("Büro\r\nX: 1"), "B%C3%BCro%0D%0AX: 1");
  assert.equal(headerWert("🎩"), "%F0%9F%8E%A9");
});
