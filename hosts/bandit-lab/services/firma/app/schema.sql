-- Ledger of the Firmenzentrale. Bookings are append-only: a correction is a reversal row plus a new row.
CREATE TABLE IF NOT EXISTS vorschlag (
  id INTEGER PRIMARY KEY,
  paperless_id INTEGER NOT NULL UNIQUE,
  titel TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL CHECK (status IN ('wartet-ki', 'offen', 'bestaetigt', 'abgelegt')),
  werte TEXT NOT NULL DEFAULT '{}',     -- JSON: field -> value or null
  unsicher TEXT NOT NULL DEFAULT '{}',  -- JSON: field -> reason
  zitate TEXT NOT NULL DEFAULT '{}',    -- JSON: field -> quote from the document
  erstellt_am TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS buchung (
  id INTEGER PRIMARY KEY,
  jahr INTEGER NOT NULL,
  lfd INTEGER NOT NULL,
  paperless_id INTEGER,
  zahlungsdatum TEXT NOT NULL,
  art TEXT NOT NULL CHECK (art IN ('einnahme', 'ausgabe')),
  brutto_cent INTEGER NOT NULL,         -- negative only in reversal rows
  anteil_pct INTEGER NOT NULL CHECK (anteil_pct BETWEEN 0 AND 100),
  lieferant TEXT NOT NULL,
  kategorie TEXT NOT NULL,
  rc TEXT NOT NULL CHECK (rc IN ('nein', 'dienst', 'ware_eu')),
  leistungsdatum TEXT,                  -- only for rc <> 'nein': decides the VAT quarter (UStG § 19 Abs 2)
  nutzungsdauer INTEGER,                -- years, only for assets that are written off
  notiz TEXT NOT NULL DEFAULT '',
  storno_von INTEGER UNIQUE REFERENCES buchung (id),
  bestaetigt_am TEXT NOT NULL,
  UNIQUE (jahr, lfd),
  CHECK ((brutto_cent > 0 AND storno_von IS NULL) OR (brutto_cent < 0 AND storno_von IS NOT NULL))
);
CREATE TRIGGER IF NOT EXISTS buchung_fest BEFORE UPDATE ON buchung
BEGIN SELECT RAISE(ABORT, 'Buchungen sind unveränderlich, bitte stornieren'); END;
CREATE TRIGGER IF NOT EXISTS buchung_bleibt BEFORE DELETE ON buchung
BEGIN SELECT RAISE(ABORT, 'Buchungen werden nie gelöscht, bitte stornieren'); END;

CREATE TABLE IF NOT EXISTS rechnung (
  id INTEGER PRIMARY KEY,
  status TEXT NOT NULL CHECK (status IN ('entwurf', 'offen', 'bezahlt', 'storniert', 'storno')),
  nummer TEXT UNIQUE,                   -- NULL while it is a draft
  kunde TEXT NOT NULL,                  -- name and address, one line each
  leistung TEXT NOT NULL,
  posten TEXT NOT NULL,                 -- JSON: [[text, quantity, single price in cent], ...]
  summe_cent INTEGER NOT NULL,
  datum TEXT,
  faellig_am TEXT,
  buchung_id INTEGER REFERENCES buchung (id),
  storno_zu INTEGER REFERENCES rechnung (id),
  paperless_ok INTEGER NOT NULL DEFAULT 0
);
CREATE TRIGGER IF NOT EXISTS rechnung_bleibt BEFORE DELETE ON rechnung WHEN OLD.nummer IS NOT NULL
BEGIN SELECT RAISE(ABORT, 'Rechnungen mit Nummer werden nie gelöscht'); END;
CREATE TRIGGER IF NOT EXISTS rechnung_fest BEFORE UPDATE OF nummer, kunde, leistung, posten, summe_cent, datum ON rechnung
WHEN OLD.nummer IS NOT NULL
BEGIN SELECT RAISE(ABORT, 'Rechnungen mit Nummer sind unveränderlich'); END;
CREATE TABLE IF NOT EXISTS nummernkreis (jahr INTEGER PRIMARY KEY, letzte INTEGER NOT NULL);

CREATE TABLE IF NOT EXISTS frist (       -- single deadlines; the yearly ones come from regeln.toml
  schluessel TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  faellig_am TEXT NOT NULL,
  quelle TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS post (        -- mails from authorities, done ones are in erledigt
  schluessel TEXT PRIMARY KEY,
  amt TEXT NOT NULL,
  absender TEXT NOT NULL,
  konto TEXT NOT NULL,
  betreff TEXT NOT NULL,
  datum TEXT NOT NULL,                  -- of the mail itself
  art TEXT NOT NULL CHECK (art IN ('tun', 'ruhig', 'alt')),
  tun TEXT NOT NULL,                    -- one sentence for the owner
  text TEXT NOT NULL,
  anhaenge TEXT NOT NULL                -- JSON: [[name, file in post/], ...]
);
CREATE TABLE IF NOT EXISTS erledigt (schluessel TEXT PRIMARY KEY, am TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS meldung (schluessel TEXT PRIMARY KEY, gesendet_am TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS databox (
  applkey TEXT PRIMARY KEY,
  betreff TEXT NOT NULL,
  zugestellt TEXT NOT NULL,
  dateiart TEXT NOT NULL,
  geholt_am TEXT,
  datei TEXT,                           -- stored original
  paperless_ok INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS merker (name TEXT PRIMARY KEY, wert TEXT NOT NULL);
