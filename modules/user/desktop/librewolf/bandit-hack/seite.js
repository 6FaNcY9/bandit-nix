// Pure helpers for the page panel and the container header (no browser API, tested with node).

// name: what the header protects from, shown in the sidebar.
export const pruefHeader = [
  ["content-security-policy", "bremst eingeschleuste Skripte (XSS)"],
  ["strict-transport-security", "erzwingt HTTPS (zählt nur bei https)"],
  ["x-frame-options", "gegen Einbetten in fremde Seiten"],
  ["x-content-type-options", "Browser rät den Datei-Typ nicht"],
  ["referrer-policy", "was andere Seiten über die Adresse erfahren"],
  ["permissions-policy", "Kamera, Mikrofon, Standort sperren"],
  ["cross-origin-opener-policy", "trennt Fenster fremder Seiten"],
  ["cross-origin-resource-policy", "wer Dateien der Seite laden darf"],
];

export function headerBefund(responseHeaders) {
  return pruefHeader.map(([name, zweck]) => {
    const werte = responseHeaders.filter((h) => h.name.toLowerCase() === name).map((h) => h.value ?? "");
    return {name, zweck, wert: werte.length ? werte.join(" | ") : null};
  });
}

// Name and flags only; the value is dropped here and never stored.
export function cookieFlaggen(responseHeaders) {
  return responseHeaders
    .filter((h) => h.name.toLowerCase() === "set-cookie")
    .flatMap((h) => (h.value ?? "").split("\n")) // Firefox joins several Set-Cookie lines with \n
    .filter((zeile) => zeile.trim())
    .map((zeile) => {
      const [paar, ...rest] = zeile.split(";");
      const flaggen = new Map(
        rest.map((teil) => {
          const [name, ...wert] = teil.split("=");
          return [name.trim().toLowerCase(), wert.join("=").trim()];
        }),
      );
      return {
        // A cookie without "=" has only a value, so its text must not be shown as a name.
        name: paar.includes("=") ? paar.slice(0, paar.indexOf("=")).trim() || "(ohne Namen)" : "(ohne Namen)",
        secure: flaggen.has("secure"),
        httpOnly: flaggen.has("httponly"),
        sameSite: flaggen.get("samesite") || null,
      };
    });
}

export const CONTAINER_HEADER = "X-Bandit-Container";

// Header values must be plain ASCII: everything else (umlauts, emoji, line breaks) becomes %XX.
export const headerWert = (name) => name.toWellFormed().replace(/[^\x20-\x7e]/gu, encodeURIComponent);
