// Invoice of a Kleinunternehmer. All content comes from daten.json, written by rechnung.py.
#let d = json("daten.json")
#let f = d.firma
#set page(paper: "a4", margin: 2.2cm)
#set text(font: "DejaVu Sans", size: 10pt, lang: "de")

#grid(columns: (1fr, 1fr),
  text(size: 9pt)[#f.name \ #f.fach \ #f.strasse \ #f.ort \ E-Mail: #f.mail],
  align(right, text(size: 20pt, weight: "bold", d.titel)),
)

#v(1.5cm)
#d.kunde.join(linebreak())
#v(1cm)

#grid(columns: (auto, auto), column-gutter: 1em, row-gutter: 0.5em,
  [Rechnungsnummer:], strong(d.nummer),
  [Rechnungsdatum:], d.datum,
  [Leistungsdatum:], d.leistung,
)
#if d.storno != none [#v(0.3cm) Diese Rechnung hebt die Rechnung #d.storno auf.]

#v(0.8cm)
#table(
  columns: (1fr, auto, auto, auto),
  align: (left, right, right, right),
  stroke: (x, y) => if y == 0 { (bottom: 0.6pt) } else { none },
  [*Leistung*], [*Menge*], [*Einzelpreis*], [*Betrag*],
  ..d.posten.flatten(),
  table.hline(stroke: 0.6pt),
  [], [], [*Gesamt*], strong(d.summe),
)

#v(0.5cm)
Umsatzsteuerfrei aufgrund der Kleinunternehmerregelung gemäß § 6 Abs. 1 Z 27 UStG.

#if d.storno == none [
  #v(0.5cm)
  Bitte überweisen Sie den Betrag bis #d.faellig auf: \
  IBAN: #f.iban \
  Verwendungszweck: #d.nummer

  #v(1cm)
  Vielen Dank für Ihren Auftrag!
]
