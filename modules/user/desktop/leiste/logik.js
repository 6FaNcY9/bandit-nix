.pragma library
// Every decision of the bar, plain JavaScript without Qt so that logik.test.js can run it in node.
// A button ("Knopf") is an object: id, art (look), zeichen (drawn sign), wort (dim), wert (bright), links/rechts
// (padding, border included), nach (gap to the next button, still clickable), klick and mitte (see Daten.tun).

var FENSTER_POLSTER = 10, KNOPF_POLSTER = 12;
var PFEIL = 4; // the font has no ↑ and ↓: the one that steps in is this much wider
var ZEICHEN = 15, ZEICHEN_ABSTAND = 8, WORT_ABSTAND = 9;
var RAND = 8; // free space at the left and right end of the bar
var MIN_ZEICHEN = 4, MAX_ZEICHEN = 12;

function kurz(text, n) {
    return text.length > n ? text.slice(0, n - 1) + "…" : text;
}

// width in px; ch: advance of one character of the (monospaced) font
function breite(k, ch) {
    return Math.ceil(k.links + (k.zeichen ? ZEICHEN + ZEICHEN_ABSTAND : 0) + (k.wort ? k.wort.length * ch + (k.wert ? WORT_ABSTAND : 0) : 0)
        + k.wert.length * ch + k.wert.replace(/[^↑↓]/g, "").length * PFEIL + k.rechts + k.nach);
}

function summe(knoepfe, ch) {
    return knoepfe.reduce((s, k) => s + breite(k, ch), 0);
}

// ── windows ──

var PROGRAMME = [
    [/^(firefox|librewolf|brave-browser|cockpit-browser)$/, "Web"],
    [/^thunderbird$/, "Mail"],
    [/^pcmanfm$/, "Datei"],
    [/^(okular|obsidian|libreoffice.*|soffice.*)$/, "Doku"],
    [/^(vesktop|discord|org\.telegram\.desktop)$/, "Chat"],
    [/^(mpv|spotify)$/, "Musik"],
    [/^(scrcpy|\.scrcpy-wrapped)$/, "Handy"],
    [/^(steam|steam_app_.*|prism.*|(com\.mojang\.)?minecraft.*|factorio|gamescope|heroic.*|lutris)$/, "Spiel"]
];

function istTerminal(appId) {
    return /^(kitty|cockpit|foot)$/.test(appId);
}

// the session a terminal shows: tmux sets the window title to the session name
function sitzungVon(appId, title, sitzungen) {
    return istTerminal(appId) && title ? sitzungen.find(s => s.tmux === title) : undefined;
}

function letzterTeil(name) {
    return name.slice(name.lastIndexOf("/") + 1);
}

// verborgen: stream mode. A terminal says nothing about its session, folder or file; an unknown program may be a web app
// with a host in its id.
function fensterName(appId, title, sitzungen, verborgen) {
    if (verborgen && istTerminal(appId))
        return "Terminal";
    const sitzung = sitzungVon(appId, title, sitzungen);
    if (sitzung)
        return letzterTeil(sitzung.tmux);
    if (istTerminal(appId))
        return /^nvim/.test(title) ? "nvim" : title === "lage" ? "lage" : "Terminal";
    if (appId === "claude-zeigt")
        return "zeigt";
    const teil = appId.slice(appId.lastIndexOf(".") + 1);
    const treffer = PROGRAMME.find(p => p[0].test(appId.toLowerCase()) || p[0].test(teil.toLowerCase()));
    return treffer ? treffer[1] : verborgen ? "Fenster" : kurz(teil || appId || "Fenster", MAX_ZEICHEN);
}

// HEAD waits for the owner all day, that is not news; a question of HEAD is
function ruft(s) {
    return s.zustand === "fragt" || (s.zustand === "wartet" && s.art !== "head");
}

function rufZeichen(s) {
    return s.zustand === "fragt" ? "frage" : "dreieck";
}

// What needs the owner first; the longest first within a state. The words are those of `arbeit`.
function nachBedarf(a, b) {
    const rang = s => (["fragt", "wartet", "arbeitet", "fertig"].indexOf(s.zustand) + 5) % 5; // any other word: last
    const seit = s => s.seit === null ? Infinity : s.seit;
    return rang(a) - rang(b) || (seit(a) === seit(b) ? 0 : seit(a) - seit(b));
}

function rufer(sitzungen) {
    return sitzungen.filter(ruft).sort(nachBedarf);
}

// "2 arbeiten": arbeit's word with its number
function anzahl(n, zustand) {
    return n + " " + (n === 1 ? zustand : {fragt: "fragen", wartet: "warten", arbeitet: "arbeiten"}[zustand]);
}

// what `arbeit hin` takes
function sitzungsZiel(s) {
    return s.wild ? s.sid : s.name;
}

// Super+N: the first that calls, or the one after the session the owner looks at (titel: of the active terminal, else ""); null = none
function naechsteSitzung(sitzungen, titel) {
    const alle = rufer(sitzungen).filter(s => s.wild || s.tmux); // one on another tmux server is never found by its title
    return alle.length ? alle[(alle.findIndex(s => s.tmux !== "" && s.tmux === titel) + 1) % alle.length] : null;
}

// roh: [{adr, appId, title, alter, flaeche, flaecheName, aktiv}] -> the same windows with name and sign, sorted by
// workspace (scratchpad, id < 0, last) and age
function fensterListe(roh, sitzungen, verborgen) {
    const platz = f => f.flaeche < 0 ? 1e9 : f.flaeche;
    return roh.map(f => {
        const s = sitzungVon(f.appId, f.title, sitzungen);
        return {
            adr: f.adr, alter: f.alter, flaeche: f.flaeche, flaecheName: f.flaecheName, aktiv: f.aktiv,
            name: fensterName(f.appId, f.title, sitzungen, verborgen),
            zeichen: s && ruft(s) ? rufZeichen(s) : ""
        };
    }).sort((a, b) => platz(a) - platz(b) || a.flaeche - b.flaeche || a.alter - b.alter);
}

function fensterKnoepfe(liste, n) {
    const knoepfe = [];
    liste.forEach((f, i) => {
        if (i === 0 || liste[i - 1].flaeche !== f.flaeche)
            knoepfe.push({
                id: "n" + f.flaeche, art: "flaeche", flaeche: f.flaeche, zeichen: "", wort: "", wert: f.flaeche < 0 ? "G" : String(f.flaeche),
                links: i === 0 ? 2 : 12, rechts: 6, nach: 0, klick: ["flaeche", f.flaeche, f.flaecheName]
            });
        knoepfe.push({
            id: "f" + f.adr, art: f.aktiv ? "aktiv" : "", flaeche: f.flaeche, zeichen: f.zeichen, wort: "", wert: kurz(f.name, n),
            links: FENSTER_POLSTER, rechts: FENSTER_POLSTER, nach: 4, klick: ["fenster", f.adr], mitte: ["zu", f.adr]
        });
    });
    return knoepfe;
}

// the sign of each arrangement, as in kacheln.lua
var ANORDNUNGEN = {
    auto: "[\\]", haupt: "[]=", mitte: "|M|", oben: "TTT", raster: "###", spalten: "|||", einzeln: "[M]", reiter: "[T]", stapel: "[S]"
};

// stand: the content of kacheln.json; flaeche: the workspace in front
function anordnung(stand, flaeche) {
    const name = (stand.flaechen || {})[flaeche] || stand.standard;
    return ANORDNUNGEN[name] ? name : "";
}

function anordnungsKnopf(name) {
    return !name ? [] : [{
        id: "anordnung", art: "leise", zeichen: "", wort: "", wert: ANORDNUNGEN[name], links: 2, rechts: 4, nach: 2,
        klick: ["befehl", "anordnungVor"], mitte: ["befehl", "anordnungZurueck"], schlicht: true
    }];
}

// Both halves for a bar of `platz` px. When room is short, buttons on the right leave, the highest `weg` first. Each step
// [from which weg, characters] goes on until every window has that many: from 20 what is only good to know, from 10 what the
// menu shows as well, below that (0 characters: only the active window and "+N" are left) the warnings. A button without `weg` always stays.
var GUT = 8;
var STUFEN = [[20, GUT], [10, MIN_ZEICHEN], [1, 0]];
function zeilen(liste, rechts, platz, ch, name) {
    const vorn = anordnungsKnopf(name);
    const da = rechts.slice();
    const frei = () => platz - RAND - summe(vorn, ch) - summe(da, ch);
    const eng = n => summe(n ? fensterKnoepfe(liste, n) : fensterZeile(liste, frei(), ch), ch) > frei();
    for (const [ab, n] of STUFEN) {
        while (eng(n)) {
            const weg = da.reduce((a, k) => (k.weg || 0) >= (a ? a.weg + 1 : ab) ? k : a, null);
            if (!weg)
                break;
            da.splice(da.indexOf(weg), 1);
        }
    }
    return {links: vorn.concat(fensterZeile(liste, frei(), ch)), rechts: da};
}

// the left half: all windows in `platz` px, names cut to 12..4 characters; what still does not fit becomes +N, never the
// active window
function fensterZeile(liste, platz, ch) {
    const plus = weg => weg === 0 ? [] : [{
        id: "plus", art: "", zeichen: "", wort: "", wert: "+" + weg, links: FENSTER_POLSTER, rechts: FENSTER_POLSTER, nach: 4,
        klick: ["befehl", "fensterSuche"]
    }];
    const da = liste.slice();
    for (;;) {
        for (let n = MAX_ZEICHEN; n >= MIN_ZEICHEN; n--) {
            const knoepfe = fensterKnoepfe(da, n).concat(plus(liste.length - da.length));
            if (summe(knoepfe, ch) <= platz)
                return knoepfe;
        }
        let i = da.length - 1;
        while (i >= 0 && da[i].aktiv)
            i--;
        if (i < 0)
            return fensterKnoepfe(da, MIN_ZEICHEN).concat(plus(liste.length - da.length));
        da.splice(i, 1);
    }
}

// ── the right half ──

function knopf(id, wort, wert, klick, art, zeichen) {
    return {
        id: id, art: art || "", zeichen: zeichen || "", wort: wort, wert: wert,
        links: KNOPF_POLSTER, rechts: KNOPF_POLSTER, nach: 6, klick: klick
    };
}

// adds to a button: farbe = the meaning that colours its word and sign (Konfig.bedeutung), weg = see zeilen()
function mit(k, farbe, weg) {
    if (farbe)
        k.farbe = farbe;
    if (weg)
        k.weg = weg;
    return k;
}

// "main ±3 ↑1 ↓2": changed files, commits to push and to pull
function gitText(g) {
    return kurz(g.zweig, 16) + (g.geaendert ? " ±" + g.geaendert : "") + (g.vor ? " ↑" + g.vor : "") + (g.nach ? " ↓" + g.nach : "");
}

// the ports others reach come first; one that only this laptop reaches is in brackets
function portsText(ports) {
    const da = ports.slice(0, 3).map(p => p.offen ? String(p.port) : "(" + p.port + ")");
    return da.join(" ") + (ports.length > 3 ? " +" + (ports.length - 3) : "");
}

// b: {an, verbunden: how many devices, akku: of the first that tells it, else null}
function btText(b) {
    return !b.an ? "aus" : b.verbunden === 0 ? "an" : b.akku !== null ? b.akku + "%" : b.verbunden === 1 ? "1 Gerät" : b.verbunden + " Geräte";
}

function dauerText(s) {
    return s < 60 ? s + " s" : s < 3600 ? Math.floor(s / 60) + " min" : Math.floor(s / 3600) + " h " + Math.floor(s % 3600 / 60) + " min";
}

function sitzungsKnopf(sitzungen, verborgen) {
    const alle = rufer(sitzungen);
    if (alle.length > 0) {
        const s = alle[0];
        const rest = alle.length > 1 ? "+" + (alle.length - 1) + " warten" : s.zustand;
        return knopf("sitzung", "", (verborgen ? "Sitzung" : kurz(letzterTeil(s.name), MAX_ZEICHEN)) + " " + rest, ["befehl", "hin", sitzungsZiel(s)], "ruf", rufZeichen(s));
    }
    const n = sitzungen.filter(s => s.zustand === "arbeitet" && s.art !== "head").length;
    return n === 0 ? null : mit(knopf("sitzung", "", anzahl(n, "arbeitet"), ["menue", "sitzungen"], "leise", "punkt"), "gut");
}

// The newest step of a Claude session (`lage bar schritt`: its sign, then the text). When room is short it leaves first of what only the bar shows, after the words the menu has too.
function schrittKnopf(s) {
    const wort = fremdText((s.text ?? "").replace(/^\S+ ?/, ""), 24);
    const [art, zeichen] = {laeuft: ["", "punkt"], fund: ["achtung", "dreieck"], warn: ["fehler", "dreieck"]}[s.class] ?? ["leise", "ring"];
    return wort === "" ? null : mit(knopf("schritt", "", wort, ["befehl", "schrittZeigen"], art, zeichen), "gut", 26);
}

function uhrText(d, einsatz) {
    const zwei = n => String(n).padStart(2, "0");
    const zeit = zwei(d.getHours()) + ":" + zwei(d.getMinutes());
    if (einsatz)
        return zeit;
    return ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"][d.getDay()] + " " + zwei(d.getDate()) + "." + zwei(d.getMonth() + 1) + ". " + zeit;
}

// z: what Daten.qml knows; null = not known (yet), such a button is left out
function rechteZeile(z) {
    const nichts = []; // no section and no command for it: plain text
    const einsatz = z.ziel !== "" || z.vpn !== "";
    const reihe = [];
    const an = name => (z.eigene || {})["leiste." + name] !== false; // the owner's settings (tools/schreibtisch)
    const warnung = (id, wort, wert, weg, klick, art) => reihe.push(mit(knopf(id, wort, wert, klick || nichts, art || "achtung", "dreieck"), "", weg));
    const last = (id, wort, wert) => {
        if (wert >= 80)
            warnung(id, wort, wert + "%", id === "ram" ? 7 : 6);
        else if (wert !== null && !einsatz && an("last"))
            reihe.push(mit(knopf(id, wort, wert + "%", nichts), "", id === "ram" ? 24 : 23));
    };
    const adresse = (id, wort, wert, farbe, weg) => {
        if (wert !== "")
            reihe.push(mit(knopf(id, wort, z.kopiert === id ? "kopiert" : z.verborgen ? "verborgen" : wert, ["kopieren", id]), farbe, weg));
    };

    const sitzung = sitzungsKnopf(z.sitzungen, z.verborgen);
    if (sitzung)
        reihe.push(sitzung);
    const schritt = z.verborgen ? null : schrittKnopf(z.schritt || {});
    if (schritt)
        reihe.push(schritt);
    if (z.stream)
        reihe.push(knopf("stream", "", "Stream", z.streamManuell ? ["befehl", "streamAus"] : []));
    adresse("ziel", "Ziel", z.ziel, "ziel");
    // the address others reach this laptop at: the VPN's, else that of the LAN
    adresse("vpn", "VPN", z.vpn, "netz");
    if (z.vpn === "" && an("adresse"))
        adresse("lan", "LAN", z.lan, "netz", einsatz ? 0 : 30);
    if (!z.verborgen && an("ports")) { // also without one, it opens the menu; then it leaves first when room is short
        const ports = mit(knopf("ports", "Ports", portsText(z.ports) || "–", ["ports"]), "ziel", z.ports.length ? 21 : 32);
        ports.mitte = ["befehl", "portsZeigen"];
        reihe.push(ports);
    }
    if (z.git && !z.verborgen && an("git"))
        reihe.push(mit(knopf("git", "git", gitText(z.git), ["befehl", "gitZeigen", z.git.ordner]), "git", 22));
    if (z.bau !== null && an("bau"))
        reihe.push(mit(knopf("bau", "Bau", dauerText(z.bau), nichts, "", "punkt"), "gut", 13));
    if (z.mikro)
        reihe.push(knopf("mikro", "", "MIC an", nichts));
    if (z.kamera)
        reihe.push(knopf("kamera", "", "Kamera an", nichts));
    if (z.bild)
        reihe.push(knopf("bild", "", "Bild geteilt", nichts));
    if (z.stumm)
        reihe.push(mit(knopf("ton", "", "Stumm", ["tonAn"]), "", 8));
    else if (z.ton !== null && (z.tonZeigen || an("geraete")))
        reihe.push(mit(knopf("ton", "Ton", z.ton + "%", ["menue", ""]), "", z.tonZeigen ? 0 : 27));
    if (z.bt && an("geraete"))
        reihe.push(mit(knopf("bt", "BT", btText(z.bt), ["menue", "bluetooth"]), "", 28));
    if (!z.netz)
        reihe.push(mit(knopf("netz", "", "Netz weg", ["menue", "wlan"]), "", 3));
    else if (z.tempo && an("geraete"))
        reihe.push(mit(knopf("netz", "Netz", "↓" + tempoKurz(z.tempo.rein) + " ↑" + tempoKurz(z.tempo.raus), ["menue", "wlan"]), "", 29));
    if (z.dns === "offen")
        reihe.push(mit(knopf("dns", "", "DNS offen", nichts), "", 2));
    else if (z.dns === "ok" && an("geraete"))
        reihe.push(mit(knopf("dns", "DNS", "an", ["menue", "system"]), "gut", 31));
    if (z.hitze >= 85)
        warnung("hitze", "Heiß", z.hitze + "°", 5);
    if (z.platte >= 90)
        warnung("platte", "Platte", z.platte + "%", 4);
    if (z.fehler === null || z.fehler > 0) // null: systemd did not answer
        warnung("fehler", "Fehler", z.fehler === null ? "?" : String(z.fehler), 1, ["befehl", "fehlerZeigen"], "fehler");
    if (z.meldungen > 0)
        reihe.push(mit(knopf("meldung", "Meldung", String(z.meldungen), ["menue", "meldungen"]), "", 9));
    if (z.ruhe)
        reihe.push(mit(knopf("ruhe", "", "Nicht stören", ["befehl", "ruheAus"]), "", 11));
    if (z.ki !== null && (an("ki") || z.ki >= 85))
        reihe.push(mit(z.ki >= 85 ? knopf("ki", "KI", z.ki + "%", nichts, "achtung", "dreieck") : knopf("ki", "KI", z.ki + "%", nichts), "", z.ki >= 85 ? 8 : 12));
    last("cpu", "CPU", z.cpu);
    last("ram", "RAM", z.ram);
    if (z.akku !== null) {
        if (z.akku < 20 && !z.laedt)
            warnung("akku", "Akku", z.akku + "%"); // always stays
        else
            reihe.push(mit(knopf("akku", "Akku", z.akku + "%" + (z.laedt ? " lädt" : ""), nichts), "", 10));
    }
    reihe.push(knopf("uhr", "", uhrText(z.jetzt, einsatz), ["menue", "kalender"]));
    reihe.push(knopf("los", "", "Los", ["befehl", "los"], "aktiv"));
    const menue = knopf("menue", "", "Menü", ["menue", ""], "aktiv");
    menue.nach = RAND; // the corner pixel belongs to the button
    reihe.push(menue);
    return reihe;
}

// ── parsing ──

// /proc/stat -> {ruhe, alles} in ticks (guest time is already part of user time)
function cpuLesen(text) {
    const z = text.split("\n")[0].trim().split(/\s+/).slice(1, 9).map(Number);
    return {ruhe: z[3] + z[4], alles: z.reduce((a, b) => a + b, 0)};
}

// busy share in % between two readings; null without a difference
function cpuAnteil(alt, neu) {
    const alles = alt ? neu.alles - alt.alles : 0;
    return alles > 0 ? Math.round(100 * (1 - (neu.ruhe - alt.ruhe) / alles)) : null;
}

function ramAnteil(text) {
    const wert = name => Number((new RegExp("^" + name + ":\\s+(\\d+)", "m").exec(text) || [])[1]);
    const anteil = Math.round(100 * (1 - wert("MemAvailable") / wert("MemTotal")));
    return isNaN(anteil) ? null : anteil;
}

function grad(text) {
    const wert = parseInt(text, 10);
    return isNaN(wert) ? null : Math.round(wert / 1000);
}

// the parsed JSON when it has the type of `alt`, else `alt`: a broken answer keeps the old value
function jsonOder(text, alt) {
    try {
        const neu = JSON.parse(text);
        return neu !== null && typeof neu === "object" && Array.isArray(neu) === Array.isArray(alt) ? neu : alt;
    } catch (e) {
        return alt;
    }
}

function kiAnteil(daten) {
    const p = daten.seven_day ? daten.seven_day.used_percentage : null;
    return typeof p === "number" ? Math.round(p) : null;
}

// /proc/net/dev -> {rein, raus} in bytes, only real devices: what goes through a tunnel or a container's bridge is in them already
function netzwerkLesen(text) {
    const zeilen = text.split("\n").map(z => /^\s*([^:\s]+):\s*(.*)$/.exec(z)).filter(m => m && !/^(lo$|tun|tap|wg|ppp|tailscale|docker|podman|br-|virbr|veth|vnet)/.test(m[1]));
    const summe = i => zeilen.reduce((s, m) => s + Number(m[2].split(/\s+/)[i]), 0);
    return {rein: summe(0), raus: summe(8)};
}

// bytes per second between two readings {rein, raus, um (ms)}; null without a first one or right after it
function tempo(alt, neu) {
    const s = alt ? (neu.um - alt.um) / 1000 : 0;
    return s >= 1 ? {rein: Math.max(0, neu.rein - alt.rein) / s, raus: Math.max(0, neu.raus - alt.raus) / s} : null;
}

function tempoText(b) {
    return b >= 1e6 ? (b / 1e6).toFixed(1).replace(".", ",") + " MB/s" : Math.round(b / 1e3) + " kB/s";
}

// always four characters, for the bar
function tempoKurz(b) {
    const text = b >= 9.95e6 ? Math.round(b / 1e6) + "M" : b >= 999500 ? (b / 1e6).toFixed(1).replace(".", ",") + "M" : Math.round(b / 1e3) + "k";
    return text.padStart(4);
}

// the JSON of waybar-containers -> their names
function containerNamen(d) {
    return d.tooltip ? d.tooltip.split("\n").map(z => fremdText(z.split(" ")[0], 40)) : [];
}

// the JSON of waybar-logs -> journal errors of the last 15 minutes; null: the journal did not answer
function protokollFehler(d) {
    const n = /last 15 min: (\d+)/.exec(d.tooltip ?? "");
    return n && !/^ *journalctl \(15 min\)/m.test(d.tooltip) ? Number(n[1]) : null;
}

// ── the menu ──
// Its state is {zeile, spalte, frage, offen, seite, tag}: the focused line, the focused button in it, the command that waits for
// a yes ("" = none; "zu" = closing the session of the focused line), the number of the open section (0 = all closed) and the page of its list,
// in the calendar the months from now and the chosen day of that month (0 = none yet).

var FUSS = [
    {wort: "Sperren", befehl: "sperren"},
    {wort: "Schlafen", befehl: "schlafen"},
    {wort: "Neu starten", befehl: "neustart", frage: "Wirklich neu starten?", ja: "Ja, neu starten"},
    {wort: "Aus", befehl: "aus", frage: "Wirklich ausschalten?", ja: "Ja, ausschalten"},
    {wort: "Abmelden", befehl: "abmelden", frage: "Wirklich abmelden?", ja: "Ja, abmelden"}
];

function menueStart() {
    return {zeile: "ton", spalte: 0, frage: "", offen: 0, seite: 0, tag: 0};
}

// the same state with the focus on another line; an open question is taken back
function menueGehe(z, zeile, spalte) {
    return {zeile: zeile, spalte: spalte, frage: "", offen: z.offen, seite: z.seite, tag: z.tag};
}

function bereichsZeile(bereiche, id) {
    return bereiche.reduce((s, b) => s || b.zeilen.find(z => z.id === id), undefined);
}

// the buttons of a line, each with what it does (Daten.menueTun); ausgaben: number of sound outputs
function menueKnoepfe(zeile, frage, ausgaben, bereiche) {
    const inBereich = bereichsZeile(bereiche || [], zeile);
    if (inBereich && frage === "zu" && inBereich.zu)
        return [{wort: "Nein", tat: ["frage", ""]}, {wort: "Ja", tat: ["zu", inBereich.zu.name]}];
    if (inBereich)
        return inBereich.knoepfe;
    if (zeile === "ausgabe")
        return (ausgaben > 1 ? [{wort: "Wechseln", tat: ["ausgabe"]}] : []).concat([{wort: "Mehr …", tat: ["befehl", "tonMehr"]}]);
    if (zeile !== "fuss")
        return [];
    const gefragt = FUSS.find(k => k.befehl === frage);
    if (gefragt) // "Nein" comes first and has the focus: a second Enter by accident does nothing
        return [{wort: "Nein", tat: ["frage", ""]}, {wort: gefragt.ja, tat: ["befehl", gefragt.befehl]}];
    return FUSS.map(k => ({wort: k.wort, tat: k.frage ? ["frage", k.befehl] : ["befehl", k.befehl]}));
}

function menueFrage(frage) {
    return (FUSS.find(k => k.befehl === frage) || {frage: ""}).frage;
}

// ["frage", x] only changes the state: asks for x, or takes the question back when x is ""
function menueFragen(z, befehl) {
    const neu = menueGehe(z, "fuss", befehl ? 0 : FUSS.findIndex(k => k.befehl === z.frage));
    neu.frage = befehl;
    return neu;
}

function menueZeilen(da) {
    return ["ton", "ausgabe"].concat(da.licht ? ["hell"] : [], ...da.bereiche.map(b => ["b" + b.nr].concat(b.zeilen.map(z => z.id))), ["fuss"]);
}

// The focused line. A device or network can vanish while it has the focus: then the head of its section has it, where a
// stray Enter only closes the section.
function menueFokus(z, da) {
    return menueZeilen(da).includes(z.zeile) ? z.zeile : da.bereiche.some(b => b.nr === z.offen) ? "b" + z.offen : "ton";
}

// Opens a section (0: closes it). For Bluetooth the number key puts the focus in front of the first entry of its list, so "3, down,
// Enter" connects the first device. Elsewhere it stays on the section's own line: "4, Enter" closes and never cuts the WLAN by accident.
function menueBereich(z, nr, mitListe) {
    return {zeile: nr && mitListe && BEREICHE[nr].auf ? "b" + nr + BEREICHE[nr].auf : "b" + (nr || z.offen), spalte: 0, frage: "", offen: nr, seite: 0, tag: 0};
}

// The focus is in the list of sessions, not only on the section's own line: the digits mean sessions and no sections.
function inSitzungen(zeile) {
    return zeile.startsWith("b1:");
}

// the state of a menu that opens at section nr; "Sitzungen" has the focus in its list at once
function menueBei(nr, da) {
    const z = menueTaste(menueStart(), String(nr), da).z;
    return nr === 1 ? menueGehe(z, "b1:head", 0) : z;
}

function menueHinweis(zeile) {
    return inSitzungen(zeile) ? "0 HEAD · 1–9 Sitzung · Enter springt · Entf schließt · Esc zu"
        : zeile === "b9:tag" ? "← → Tag · ↑ ↓ Woche · Pos1 heute · Enter öffnet Thunderbird · Esc zu"
        : zeile === "b9:monat" ? "← → Monat · Pos1 heute · Zahl öffnet · Esc zu" : "Pfeile wählen · Enter löst aus · Zahl öffnet · M stumm · Esc zu";
}

// um: months, 0 = back to this one
function kalenderSeite(z, zeile, um) {
    const neu = menueGehe(z, zeile, 0);
    neu.seite = um && z.seite + um;
    neu.tag = 0;
    return neu;
}

// this day of the month `seite` months from now is the chosen one
function kalenderTag(z, seite, tag) {
    const neu = menueGehe(z, "b9:tag", 0);
    neu.seite = seite;
    neu.tag = tag;
    return neu;
}

// one key: {z: the new state, tat: what to do or null}
// taste: links rechts hoch runter enter entf stumm pos1 0..9, and an/aus for a click on one half of a switch
// da: {ausgaben: number of outputs, licht: is there a brightness, bereiche: see bereiche(), bedenkzeit: the question has just
// appeared: the second half of a double-click lands on "Ja", so it takes no answer yet; or it has just gone from a session: the
// second half would jump there}
function menueTaste(z, taste, da) {
    const zeilen = menueZeilen(da);
    const zeile = menueFokus(z, da);
    const inBereich = bereichsZeile(da.bereiche, zeile);
    const knoepfe = menueKnoepfe(zeile, z.frage, da.ausgaben, da.bereiche);
    const spalte = Math.min(z.spalte, Math.max(0, knoepfe.length - 1)); // an output can vanish while the menu is open
    const richtung = {links: -1, rechts: 1, hoch: -1, runter: 1}[taste];
    if (taste === "stumm")
        return {z: z, tat: ["stumm"]};
    const imKalender = z.offen === 9 && /^b9/.test(zeile);
    const ziel = zeile === "b9:tag" && inBereich.ziele[taste]; // up and down leave the days at the month's first and last week
    if (ziel)
        return {z: kalenderTag(z, ziel[0], ziel[1]), tat: null};
    if (taste === "pos1" || (imKalender && /^(links|rechts)$/.test(taste)))
        return {z: imKalender ? kalenderSeite(z, zeile, taste === "pos1" ? 0 : richtung) : z, tat: null};
    if (/^[0-9]$/.test(taste)) {
        if (inSitzungen(zeile)) { // here the digits are the sessions
            const ziel = da.bereiche.find(b => b.nr === 1).zeilen.find(s => s.nummer === taste);
            return ziel && ziel.knoepfe.length ? {z: menueGehe(z, ziel.id, 0), tat: ziel.knoepfe[0].tat} : {z: z, tat: null}; // none: it has ended
        }
        // 2 is missing while mako shows the notifications
        return {z: da.bereiche.some(b => b.nr === Number(taste)) ? menueBereich(z, Number(taste), true) : z, tat: null};
    }
    if (taste === "hoch" || taste === "runter") {
        const i = Math.max(0, Math.min(zeilen.length - 1, zeilen.indexOf(zeile) + richtung));
        return {z: zeilen[i] === z.zeile ? z : menueGehe(z, zeilen[i], 0), tat: null};
    }
    if (inBereich && inBereich.schalter !== null) { // [an, aus]: Enter turns it over, a click asks for one of them
        const wahl = taste === "enter" ? (inBereich.schalter ? 1 : 0) : ["an", "aus"].indexOf(taste);
        return {z: z, tat: wahl < 0 || (wahl === 0) === inBereich.schalter ? null : knoepfe[wahl].tat};
    }
    if (taste === "entf") {
        const gefragt = menueGehe(z, zeile, 0);
        gefragt.frage = "zu";
        return {z: inBereich && inBereich.zu && z.frage !== "zu" ? gefragt : z, tat: null};
    }
    if (taste === "enter") {
        if (da.bedenkzeit && (z.frage || inSitzungen(zeile)))
            return {z: z, tat: null};
        const kopf = /^b(\d)$/.exec(zeile);
        if (kopf)
            return {z: menueBereich(z, Number(kopf[1]) === z.offen ? 0 : Number(kopf[1]), false), tat: null};
        const tat = zeile === "ton" ? ["stumm"] : knoepfe.length ? knoepfe[spalte].tat : null;
        if (tat && tat[0] === "frage")
            return {z: inBereich ? menueGehe(z, zeile, 0) : menueFragen(z, tat[1]), tat: null};
        if (tat && tat[0] === "zu")
            return {z: menueGehe(z, zeile, 0), tat: tat};
        if (tat && tat[0] === "monat")
            return {z: kalenderSeite(z, zeile, tat[1]), tat: null};
        if (tat && tat[0] === "blaettern") {
            const weiter = menueGehe(z, zeile, 0);
            weiter.seite++;
            return {z: weiter, tat: null};
        }
        if (tat && /^programm./.test(tat[0])) { // another menu: from its first page
            const vorn = menueGehe(z, zeile, spalte);
            vorn.seite = 0;
            return {z: vorn, tat: tat};
        }
        return {z: z, tat: tat};
    }
    if (zeile === "ton" || zeile === "hell")
        return {z: z, tat: [zeile, richtung * 5]};
    const seitlich = menueGehe(z, zeile, Math.max(0, Math.min(knoepfe.length - 1, spalte + richtung)));
    seitlich.frage = z.frage;
    return {z: seitlich, tat: null};
}

// a click on button i of a line is the same as going there and pressing Enter
function menueKlick(z, zeile, i, da) {
    const dort = menueGehe(z, zeile, i);
    if (zeile === "fuss" || (z.frage && zeile === z.zeile)) {
        if (z.frage && da.bedenkzeit) // "Nein" keeps the focus
            return {z: z, tat: null};
        dort.frage = z.frage;
    }
    return menueTaste(dort, "enter", da);
}

// ── the sections of the menu ──
// The numbers are fixed (plan, section 3); the missing one comes in the next steps. auf: the line its number key goes to, "" = its own.

var BEREICHE = {
    1: {name: "sitzungen", titel: "Sitzungen", auf: ""},
    2: {name: "meldungen", titel: "Meldungen", auf: ""},
    3: {name: "bluetooth", titel: "Bluetooth", auf: ":schalter"},
    4: {name: "wlan", titel: "WLAN", auf: ""},
    5: {name: "vpn", titel: "VPN", auf: ""},
    7: {name: "programme", titel: "Programme", auf: ""},
    8: {name: "system", titel: "System", auf: ""},
    9: {name: "kalender", titel: "Kalender", auf: ":monat"}
};
var MAX_ZEILEN = 12; // lines in an open section

function bereichNummern() {
    return Object.keys(BEREICHE).map(Number);
}

function bereichNummer(name) {
    return bereichNummern().find(nr => BEREICHE[nr].name === name) || 0;
}

// A name from outside (a network, a device) in one line: no line breaks and no signs that turn the writing direction.
function einzeilig(name, leer) {
    return name.replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]/g, " ").trim() || (leer ?? "ohne Namen");
}

function staerkeWort(anteil) {
    return anteil >= 0.6 ? "gut" : anteil >= 0.35 ? "mittel" : "schwach";
}

// The ids: "b4:mehr" and the like are the menu's own lines. A network can have any name, so its id is "b4:netz:" + name;
// a Bluetooth device ("b3:/org/bluez/…") and a VPN ("b5:" + UUID) never look like one of them.
// A line of a section. punkt: null or the sign in front; schalter: null or on/off, its buttons are then [an, aus].
// unten: null or a second, dim line of text; such a line has no visible button, a click anywhere on it is its first one.
// ganz: a click anywhere on it is its first button, a right click its last one. unter: belongs to the line above, so it
// starts further right. bild: "" or the picture in front. nummer: the digit that jumps to it. zu: null or {name, frage}: Delete
// asks this and closes the session.
function zeile(id, text, zustand, knoepfe, mehr) {
    return Object.assign({id: id, punkt: "", text: text, zustand: zustand, fehler: false, schalter: null, unten: null, ganz: false, unter: false, bild: "", nummer: "", zu: null, knoepfe: knoepfe}, mehr);
}

function schalterZeile(id, text, an, tat, zustand, mehr) {
    return zeile(id, text, zustand, [{wort: "an", tat: tat(true)}, {wort: "aus", tat: tat(false)}], Object.assign({schalter: an}, mehr));
}

// `platz` lines of a list; a longer list ends with "5 weitere …", which shows the next page
function blaettern(nr, zeilen, platz, seite) {
    if (zeilen.length <= platz)
        return zeilen;
    const n = platz - 1;
    const ab = seite % Math.ceil(zeilen.length / n) * n;
    const rest = zeilen.length - ab - n;
    return zeilen.slice(ab, ab + n).concat([zeile("b" + nr + ":weitere", "", "", [{wort: rest > 0 ? rest + " weitere …" : "Von vorn …", tat: ["blaettern"]}])]);
}

var nachName = (a, b) => a.name.toLowerCase() < b.name.toLowerCase() ? -1 : a.name.toLowerCase() > b.name.toLowerCase() ? 1 : a.id < b.id ? -1 : 1;

// One device, network or VPN: what a failed or a running attempt looks like is the same for all.
// d: {name, lauf: "" | "verbindet" | "trennt", verbunden, fehler}
function verbindungsZeile(id, d, name, zustand, knopf) {
    return zeile(id, name, d.lauf ? d.lauf + " …" : d.fehler ? "klappt nicht" : zustand, d.lauf ? [] : [knopf], {
        punkt: d.fehler && !d.lauf ? "dreieck" : d.verbunden ? "punkt" : "ring", fehler: d.fehler && !d.lauf
    });
}

function bluetooth(bt, name, seite) {
    if (!bt)
        return {zustand: "kein Gerät", zeilen: []};
    const verbunden = bt.geraete.filter(g => g.verbunden);
    const mehr = {wort: "Mehr …", tat: ["befehl", "bluetoothMehr"]};
    // Sorted by name and not by state: a line that jumps away under the mouse makes the second click hit another device.
    const liste = bt.geraete.filter(g => g.gekoppelt || g.verbunden || g.lauf || g.fehler || (bt.sucht && g.name !== ""))
        .sort((a, b) => a.gekoppelt !== b.gekoppelt ? (a.gekoppelt ? -1 : 1) : nachName(a, b))
        .map(g => verbindungsZeile("b3:" + g.id, g, name(g.name),
            g.verbunden ? "verbunden" + (g.akku === null ? "" : ", Akku " + g.akku + "%") : g.gekoppelt ? "nicht verbunden" : "neu",
            g.verbunden ? {wort: "Trennen", tat: ["btAus", g.id]} : {wort: "Verbinden", tat: ["btAn", g.id]}));
    return {
        zustand: bt.gesperrt ? "gesperrt" : !bt.an ? "aus" : verbunden.length > 1 ? verbunden.length + " Geräte verbunden"
            : verbunden.length ? name(verbunden[0].name) + " verbunden" : "an, nichts verbunden",
        zeilen: (bt.gesperrt ? [] : [schalterZeile("b3:schalter", "Bluetooth", bt.an, an => ["btSchalter", an], bt.sucht ? "sucht …" : "")])
            .concat(bt.an ? blaettern(3, liste, MAX_ZEILEN - 2, seite) : [])
            .concat([zeile("b3:mehr", "", "", (bt.an ? [{wort: bt.sucht ? "Suche beenden" : "Neues Gerät suchen", tat: ["btSuche", !bt.sucht]}] : []).concat([mehr]))])
    };
}

function wlan(w, d, name, seite) {
    if (!w)
        return {zustand: "kein Gerät", zeilen: []};
    const rang = n => ["gut", "mittel", "schwach"].indexOf(staerkeWort(n.staerke));
    const jetzt = w.netze.find(n => n.verbunden) || w.netze.find(n => n.lauf === "verbindet");
    const mehr = {wort: "Mehr …", tat: ["befehl", "wlanMehr"]};
    const liste = w.netze.map(n => Object.assign({id: n.name}, n))
        .sort((a, b) => a.bekannt !== b.bekannt ? (a.bekannt ? -1 : 1) : a.bekannt ? nachName(a, b) : rang(a) - rang(b) || nachName(a, b))
        .map(n => verbindungsZeile("b4:netz:" + n.name, n, name(n.name), (n.verbunden ? "verbunden, " : "") + staerkeWort(n.staerke) + (n.bekannt ? "" : n.offen ? ", offen" : ", neu"),
            n.verbunden ? {wort: "Trennen", tat: ["wlanAus", n.name]}
                : n.bekannt || n.offen ? {wort: "Verbinden", tat: ["wlanAn", n.name]} : mehr)); // needs a password: not here
    const adresse = (id, titel, wert) => zeile("b4:" + id, wert === "" ? "keine " + titel : d.kopiert === id ? "kopiert" : d.verborgen ? "verborgen" : wert, "",
        wert === "" ? [] : [{wort: titel + " kopieren", tat: ["kopieren", id]}]);
    return {
        zustand: w.gesperrt ? "gesperrt" : !w.an ? "aus" : !jetzt ? "nicht verbunden"
            : name(jetzt.name) + (jetzt.verbunden ? ", " + staerkeWort(jetzt.staerke) : " verbindet …"),
        zeilen: (w.gesperrt ? [] : [schalterZeile("b4:schalter", "WLAN", w.an, an => ["wlanSchalter", an], "")])
            .concat(w.an ? blaettern(4, liste, MAX_ZEILEN - 4, seite) : [])
            .concat([adresse("lan", "LAN-IP", d.lan), adresse("tailscale", "Tailscale-IP", d.tailscale), zeile("b4:mehr", "", "", [mehr])])
    };
}

function vpn(liste, name, seite) {
    const an = liste.filter(v => v.verbunden);
    const lauf = liste.find(v => v.lauf);
    return {
        zustand: lauf ? name(lauf.name) + " " + lauf.lauf + " …" : an.length > 1 ? an.length + " an" : an.length ? name(an[0].name) + " an"
            : liste.length ? "aus" : "keins eingerichtet",
        zeilen: blaettern(5, liste.slice().sort(nachName).map(v => schalterZeile("b5:" + v.id, name(v.name), v.lauf ? v.lauf === "verbindet" : v.verbunden,
            ja => [ja ? "vpnAn" : "vpnAus", v.id], v.lauf ? v.lauf + " …" : v.fehler ? "klappt nicht" : "",
            {punkt: v.fehler && !v.lauf ? "dreieck" : v.verbunden ? "punkt" : "ring", fehler: v.fehler && !v.lauf})), MAX_ZEILEN, seite)
    };
}

// ── sessions ──
// The rows of `arbeit zeilen --json`. Names, tasks, steps and questions come from other programs: cut, cleaned, plain text.

var MAX_SITZUNGEN = 9; // below HEAD, each with its digit

// arbeit's own steps; "" when nobody knows since when
function seitWort(seit, jetzt) {
    if (seit === null)
        return "";
    const s = Math.floor(jetzt.getTime() / 1000) - seit;
    return s < 60 ? " gerade" : " seit " + (s < 3600 ? Math.floor(s / 60) + " min" : s < 86400 ? Math.floor(s / 3600) + " h" : Math.floor(s / 86400) + " T");
}

// doppelt: another session has the same name
function sitzungsZeile(id, s, jetzt, verborgen, doppelt) {
    const kopf = s.art === "head";
    const text = (s.zustand === "fragt" && s.frage) || s.schritt || s.auftrag || "";
    const eltern = doppelt && s.wild && s.ordner ? " (" + fremdText(s.ordner.split("/").slice(-2, -1)[0] || "/", 40) + ")" : "";
    return zeile(id, verborgen ? "Sitzung" : (fremdText(s.name, 80) || "ohne Namen") + eltern, s.zustand + seitWort(s.seit, jetzt),
        // `arbeit head` also starts one that is not there or was closed, whatever the list knows
        [{wort: "Hin", tat: kopf ? ["befehl", "head"] : ["hin", sitzungsZiel(s)]}], {
            // one that arbeit did not start has no claim, and maybe no tmux: `arbeit zu` cannot close it
            zu: s.wild || !s.tmux ? null : {name: s.name, frage: s.zustand === "arbeitet" ? "Arbeitet gerade. Trotzdem schließen?" : "Sitzung schließen?"},
            punkt: ruft(s) ? rufZeichen(s) : s.zustand === "arbeitet" ? "punkt" : "ring",
            unten: verborgen ? "" : fremdText([s.wild ? "ohne arbeit" : "", s.schliesst, text].filter(Boolean).join(" · "), 200)
        });
}

// The places of an open list, [{id: of its line, sid, name, wild}]: `reihe` as it was, then the new sessions, sorted. So a digit
// or a click never hits another session than the one that was there. A session is the same one while its conversation or
// its name is: `arbeit` names it after its first prompt, and /clear starts a new conversation.
function sitzungsReihe(reihe, liste) {
    const frei = (liste || []).filter(s => s.art !== "head");
    const nimm = passt => {
        const i = frei.findIndex(passt);
        return i < 0 ? null : frei.splice(i, 1)[0];
    };
    const merke = (id, s) => ({id: id, sid: s.sid, name: s.name, wild: s.wild});
    const gleich = reihe.map(e => e.sid ? nimm(s => s.sid === e.sid) : null);
    const neu = reihe.map((e, i) => {
        const s = gleich[i] || (e.wild ? null : nimm(x => !x.wild && x.name === e.name));
        return s ? merke(e.id, s) : e;
    });
    for (const s of frei.sort(nachBedarf)) {
        let id = (s.wild ? "b1:w:" : "b1:s:") + sitzungsZiel(s);
        while (neu.some(e => e.id === id))
            id += "'";
        neu.push(merke(id, s));
    }
    return neu;
}

// liste: null = not read yet; reihe: the places so far (sitzungsReihe)
function sitzungen(liste, jetzt, verborgen, seite, reihe) {
    const da = liste || [];
    const kopf = da.find(s => s.art === "head") || {name: "HEAD", art: "head", wild: false, zustand: liste ? "zu" : "", seit: null, auftrag: liste ? "startet, wenn du hingehst" : ""};
    const ruf = ["fragt", "wartet"].map(z => [da.filter(s => ruft(s) && s.zustand === z).length, z]).filter(r => r[0] > 0);
    const rest = sitzungsReihe(reihe || [], da).map(e => {
        const s = da.find(x => x.art !== "head" && x.wild === e.wild && x.sid === e.sid && x.name === e.name);
        return s ? sitzungsZeile(e.id, s, jetzt, verborgen, da.some(x => x !== s && x.name === s.name)) : zeile(e.id, "beendet", "", [], {unten: ""});
    });
    return {
        zustand: !liste ? "noch nicht gelesen" : ruf.length ? ruf.map(r => anzahl(r[0], r[1])).join(", ") : "keine wartet",
        zeilen: [sitzungsZeile("b1:head", kopf, jetzt, verborgen)].concat(blaettern(1, rest, MAX_SITZUNGEN, seite))
            .map((z, i) => z.unten === null ? z : Object.assign(z, {nummer: String(i)}))
    };
}

// ── notifications ──
// Everything in them comes from other programs: it is cut and cleaned here, shown as plain text and never run.
// The history is a list, newest first, of {id, programm, titel, text, dringend, leise, aktionen: [{id, wort}], zeit (ms),
// neu: unread, offen: the sender's notification still lives, so its popup may show, fluechtig: "transient", only a popup: it is
// no news and leaves the history when it closes, but only when it was gezeigt: its popup was there, with its words}.

var MAX_VERLAUF = 50;
var MAX_FENSTER = 3; // popups at once
var MAX_AKTIONEN = 3;

// Cut before cleaning, so that a huge text costs nothing. `zeilen`: keeps line breaks, without empty lines.
function fremdText(text, n, zeilen) {
    const roh = String(text).slice(0, 2 * n);
    const teile = (zeilen ? roh.split("\n") : [roh]).map(z => einzeilig(z, "").replace(/\s+/g, " ")).filter(z => z !== "");
    return kurz(teile.join("\n"), n).replace(/[\ud800-\udbff](?=…?$)/, ""); // no half emoji at the cut
}

// n: {id, programm, titel, text, dringlichkeit: 0..2, fluechtig, aktionen: [{id, wort}]}
function meldung(n, zeit) {
    return {
        id: n.id,
        programm: fremdText(n.programm, 30) || "Programm",
        titel: fremdText(n.titel, 200),
        text: fremdText(n.text, 600, true),
        dringend: n.dringlichkeit === 2,
        leise: n.dringlichkeit === 0,
        // "default" is the click on the popup itself (Meldungen.ausloesen)
        aktionen: n.aktionen.filter(a => a.id !== "default").slice(0, MAX_AKTIONEN).map(a => ({id: a.id, wort: fremdText(a.wort, 20) || "Öffnen"})),
        zeit: zeit, neu: !n.fluechtig, offen: true, fluechtig: n.fluechtig === true, gezeigt: false
    };
}

// How long a popup stays, in ms; 0 = until it is closed. As with mako: the sender's wish (-1 = none), else 5 s and 10 s.
// Other than there an urgent one always stays, whatever the sender wants.
function meldungDauer(dringlichkeit, wunsch) {
    return dringlichkeit === 2 ? 0 : wunsch >= 0 ? Math.min(wunsch, 86400000) : dringlichkeit === 0 ? 5000 : 10000;
}

// A new or a replaced notification goes to the top. Too many: the oldest goes, an urgent one that is still open last.
function meldungRein(liste, m) {
    const neu = [m].concat(liste.filter(x => x.id !== m.id));
    while (neu.length > MAX_VERLAUF) {
        let i = neu.length - 1;
        while (i > 0 && neu[i].offen && neu[i].dringend)
            i--;
        neu.splice(i || neu.length - 1, 1);
    }
    return neu;
}

// closed; `gesehen`: by the owner, so it is no news any more
function meldungZu(liste, id, gesehen) {
    return liste.filter(m => m.id !== id || !m.fluechtig || !m.gezeigt)
        .map(m => m.id === id ? Object.assign({}, m, {offen: false, neu: (m.neu || m.fluechtig) && !gesehen, aktionen: []}) : m);
}

// notes that the popups `ids` are on the screen; the same list when that is known already
function meldungenGezeigt(liste, ids) {
    const da = m => !m.gezeigt && ids.includes(m.id);
    return liste.some(da) ? liste.map(m => da(m) ? Object.assign({}, m, {gezeigt: true}) : m) : liste;
}

function meldungenGelesen(liste) {
    return liste.some(m => m.neu) ? liste.map(m => Object.assign({}, m, {neu: false})) : liste;
}

function meldungenNeu(liste) {
    return liste.filter(m => m.neu).length;
}

// The popups: {zeilen: at most MAX_FENSTER, urgent ones first, then the newest; mehr: how many more wait}.
// ruhe: do not disturb, only urgent ones show; verborgen: stream mode, no word of the sender; the program's name is one too, any sender can choose it.
function meldungsFenster(liste, ruhe, verborgen) {
    const offen = liste.filter(m => m.offen && (m.dringend || !ruhe));
    const alle = offen.filter(m => m.dringend).concat(offen.filter(m => !m.dringend));
    return {
        zeilen: alle.slice(0, MAX_FENSTER).map(m => ({
            id: m.id, dringend: m.dringend, leise: m.leise, programm: verborgen ? "Meldung" : m.programm,
            titel: verborgen ? "verborgen" : m.titel || (m.text ? "" : "ohne Text"),
            text: verborgen ? "" : m.text,
            aktionen: verborgen ? [] : m.aktionen
        })),
        mehr: Math.max(0, alle.length - MAX_FENSTER)
    };
}

function meldungsZeit(zeit, jetzt) {
    const d = new Date(zeit);
    const tag = d.toDateString() === jetzt.toDateString() ? "" : uhrText(d, false).slice(3, 10);
    return tag + uhrText(d, true);
}

// m: {liste, ruhe, jetzt}
function meldungen(m, verborgen, seite) {
    const neu = meldungenNeu(m.liste);
    const liste = m.liste.map(x => zeile("b2:" + x.id, verborgen ? "Meldung" : x.programm + ": " + (x.titel || x.text.split("\n")[0] || "ohne Text"),
        (x.dringend ? "dringend, " : "") + (x.neu ? "neu, " : "") + meldungsZeit(x.zeit, m.jetzt), [], {punkt: x.dringend ? "dreieck" : x.neu ? "punkt" : "ring"}));
    return {
        zustand: neu ? neu + " neu" : "keine",
        zeilen: [schalterZeile("b2:schalter", "Nicht stören", m.ruhe, an => ["ruhe", an], "")]
            .concat(blaettern(2, liste, MAX_ZEILEN - 2, seite))
            .concat(liste.length ? [zeile("b2:weg", "", "", [{wort: "Alle weg", tat: ["meldungenWeg"]}])] : [])
    };
}

// ── programs in the background (the tray) ──
// Titles and menus come from other programs: cut, cleaned, plain text. The menu comes first: many (all with libappindicator,
// such as rquickshare) have nothing to open and do not say so.

// ids: what the programs call themselves; two can have the same name, then the later one gets a mark
function programmSchluessel(ids) {
    return ids.map((id, i) => id + "'".repeat(ids.slice(0, i).filter(x => x === id).length));
}

// p: {liste: [{id, name, bild, nurMenue, hatMenue, ruft}], offen: id of the one whose menu is shown, tiefe: submenus the owner went into,
// eintraege: [{nr, text, aktiv, an: null or on/off, mehr: has a submenu}]}
function programme(p, verborgen, seite) {
    const name = (n, leer) => verborgen ? "verborgen" : fremdText(n, 60) || leer;
    const eintrag = e => zeile("b7:m:" + e.nr + ":" + e.text, name(e.text, "ohne Namen"), "",
        e.aktiv ? [{wort: e.mehr ? "Mehr …" : "Wählen", tat: ["programmEintrag", {nr: e.nr, text: e.text}]}] : [], {ganz: true, unter: true, punkt: e.an === null ? "" : e.an ? "punkt" : "ring"});
    const zeilen = p.liste.map(x => [zeile("b7:p:" + x.id, name(x.name, "ohne Namen"), "",
        (x.hatMenue ? [{wort: "Menü", tat: ["programmMenue", x.id]}] : []).concat(x.nurMenue ? [] : [{wort: "Öffnen", tat: ["programm", x.id]}]), {ganz: true, punkt: x.ruft ? "dreieck" : "", bild: verborgen || x.ruft ? "" : x.bild})]
        .concat(x.id !== p.offen ? [] : (p.tiefe ? [zeile("b7:zurueck", "", "", [{wort: "Zurück", tat: ["programmZurueck"]}], {ganz: true})] : []).concat(p.eintraege.map(eintrag))));
    return {zustand: p.liste.length + " im Hintergrund", zeilen: blaettern(7, [].concat(...zeilen), MAX_ZEILEN, seite)};
}

// ── system ──

var PROFILE = {sparen: "Sparen", normal: "Normal", leistung: "Leistung"};

// s: {cpu, ram, hitze, platte, dns, fehler: failed units, as in rechteZeile; tempo, container: names, protokoll: errors in 15
// minutes: null = not known (yet); profil: a key of PROFILE, profile: those this laptop has; akku: null without a battery,
// rest: seconds until empty or full, 0 = not known}
function system(s, verborgen) {
    const wert = (id, text, zustand, knoepfe) => zeile("b8:" + id, text, zustand, knoepfe || []);
    const prozent = n => n === null ? "–" : n + "%";
    return {
        zustand: (s.fehler === null ? "Dienste unklar" : s.fehler > 0 ? s.fehler + " Fehler" : "alles ruhig") + (s.hitze === null ? "" : " · " + s.hitze + "°"),
        zeilen: [
            wert("strom", "Strom", PROFILE[s.profil], s.profile.map(p => ({wort: PROFILE[p], tat: ["profil", p]}))),
            wert("last", "Last", "CPU " + prozent(s.cpu) + " · RAM " + prozent(s.ram)),
            wert("netz", "Netz", s.tempo ? "↓ " + tempoText(s.tempo.rein) + " · ↑ " + tempoText(s.tempo.raus) : "misst …"),
            wert("hitze", "Temperatur", s.hitze === null ? "–" : s.hitze + "°"),
            wert("platte", "Platte", s.platte === null ? "–" : s.platte + "% voll"),
            wert("container", "Container", !s.container ? "liest …" : s.container.length === 0 ? "keine" : verborgen ? s.container.length + " laufen" : s.container.length + ": " + kurz(s.container.join(", "), 40)),
            wert("fehler", "Fehler in 15 min", s.protokoll === null ? "?" : s.protokoll === 0 ? "keine" : String(s.protokoll), [{wort: "Zeigen", tat: ["befehl", "fehlerZeigen"]}])
        ].concat(s.dns === "" ? [] : [wert("dns", "DNS-Filter", s.dns === "ok" ? "an" : "aus")])
            .concat(!s.akku ? [] : [wert("akku", "Akku", [
                s.akku.prozent + "%",
                s.akku.rest > 0 ? (s.akku.laedt ? "voll in " : "noch ") + dauerText(s.akku.rest) : "",
                s.akku.watt > 0 ? s.akku.watt.toFixed(1).replace(".", ",") + " W" : ""
            ].filter(Boolean).join(" · "))])
    };
}

// ── calendar ──

var MONATE = ["Jänner", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"];
var WOCHENTAGE = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"];

// the ISO week: that of its Thursday
function kalenderWoche(d) {
    const donnerstag = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 3 - (d.getDay() + 6) % 7);
    return 1 + Math.floor(tageZwischen(new Date(donnerstag.getFullYear(), 0, 1), donnerstag) / 7);
}

// calendar days, also over the change to summer time
function tageZwischen(von, bis) {
    const nr = d => Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 864e5;
    return nr(bis) - nr(von);
}

// wochen: rows of seven {tag: "" outside the month, heute, wahl}, Monday first; seite: months from now; gewaehlt: the chosen
// day, 0 = none yet: today, in another month its first. ziele of the day's line: arrow -> [seite, tag]
function kalender(jetzt, seite, gewaehlt) {
    const spalte = d => (d.getDay() + 6) % 7;
    const erster = new Date(jetzt.getFullYear(), jetzt.getMonth() + seite, 1);
    const tage = new Date(erster.getFullYear(), erster.getMonth() + 1, 0).getDate();
    const wahl = Math.min(tage, gewaehlt || (seite === 0 ? jetzt.getDate() : 1)); // midnight can bring a shorter month
    const tag = new Date(erster.getFullYear(), erster.getMonth(), wahl);
    const um = tageZwischen(jetzt, tag);
    const abstand = {"-1": "gestern", "0": "heute", "1": "morgen"}[um] || (um < 0 ? "vor " + -um : "in " + um) + " Tagen";
    const name = d => WOCHENTAGE[spalte(d)] + " " + d.getDate() + ". " + MONATE[d.getMonth()];
    const vormonat = new Date(erster.getFullYear(), erster.getMonth(), 0).getDate();
    const wochen = [];
    for (let tag = 1 - spalte(erster); tag <= tage; tag += 7)
        wochen.push(WOCHENTAGE.map((_, i) => ({tag: tag + i >= 1 && tag + i <= tage ? String(tag + i) : "", heute: seite === 0 && tag + i === jetzt.getDate(), wahl: tag + i === wahl})));
    return {
        zustand: name(jetzt), wochen: wochen,
        zeilen: [zeile("b9:monat", MONATE[erster.getMonth()] + " " + erster.getFullYear(), "", [{wort: "heute", tat: ["monat", 0]}, {wort: "‹", tat: ["monat", -1]}, {wort: "›", tat: ["monat", 1]}]),
            zeile("b9:tag", name(tag), abstand + " · KW " + kalenderWoche(tag), [{wort: "Öffnen", tat: ["befehl", "kalenderMehr"]}], {ziele: {
                links: wahl > 1 ? [seite, wahl - 1] : [seite - 1, vormonat],
                rechts: wahl < tage ? [seite, wahl + 1] : [seite + 1, 1],
                hoch: wahl > 7 ? [seite, wahl - 7] : null,
                runter: wahl + 7 <= tage ? [seite, wahl + 7] : null
            }})]
    };
}

// d: what Daten.qml knows (funk); offen/seite/tag: from the menu's state. Every section has its head; only the open one has lines.
// Without d.meldungen (mako shows them) there is no section 2, without d.sitzungen (null: not read yet) no section 1, without
// a program in the background no section 7.
// Stream mode replaces every name and address by "verborgen"; the ids keep the real ones, they are never shown.
function bereiche(d, offen, seite, tag) {
    const name = n => d.verborgen ? "verborgen" : einzeilig(n);
    const inhalt = {1: () => sitzungen(d.sitzungen, d.jetzt, d.verborgen, seite, d.reihe), 2: () => meldungen(d.meldungen, d.verborgen, seite), 3: () => bluetooth(d.bluetooth, name, seite), 4: () => wlan(d.wlan, d, name, seite), 5: () => vpn(d.vpn, name, seite),
        7: () => programme(d.programme, d.verborgen, seite), 8: () => system(d.system, d.verborgen), 9: () => kalender(d.jetzt, seite, tag)};
    return bereichNummern().filter(nr => nr === 1 ? d.sitzungen !== undefined : nr === 7 ? d.programme && d.programme.liste.length > 0 : nr === 8 ? d.system !== undefined
        : nr === 9 ? d.jetzt !== undefined : nr !== 2 || d.meldungen).map(nr => {
        const b = inhalt[nr]();
        // "verborgen verbunden" reads like one state
        const zustand = d.verborgen ? b.zustand.replace(/^verborgen(, | )/, "Name verborgen · ") : b.zustand;
        return {nr: nr, titel: BEREICHE[nr].titel, zustand: zustand, zeilen: nr === offen ? b.zeilen : [], wochen: nr === offen ? b.wochen : undefined};
    });
}

// `nmcli -t -f UUID,TYPE,STATE,NAME connection show` -> [{id, name, zustand}], only VPNs. nmcli writes ":" in a name as "\:".
function vpnLesen(text) {
    return text.split("\n").map(z => /^([^:]*):([^:]*):([^:]*):(.*)$/.exec(z)).filter(m => m && /^(vpn|wireguard)$/.test(m[2])).map(m => ({
        id: m[1], name: m[4].replace(/\\(.)/g, "$1"), zustand: {activated: "an", activating: "verbindet", deactivating: "trennt"}[m[3]] || "aus"
    }));
}

// one step of a slider; a value that is already outside (sound at 120 %) never jumps against the direction
function schritt(wert, um, min, max) {
    return um > 0 ? Math.max(wert, Math.min(max, wert + um)) : Math.min(wert, Math.max(min, wert + um));
}

// The name of a sound output. The built-in card has one output for speaker and cable, so "Laptop" is always true.
// verborgen: stream mode; the name of a headset is the owner's own word
function ausgabeName(name, beschreibung, verborgen) {
    if (/^alsa_output\.pci.*analog/.test(name))
        return "Laptop";
    if (/^alsa_output\..*(hdmi|displayport)/i.test(name))
        return "Bildschirm";
    return verborgen ? "verborgen" : beschreibung || name;
}

// the output after `jetzt` in a fixed order
function naechsteAusgabe(alle, jetzt) {
    const namen = alle.slice().sort();
    return namen.length ? namen[(namen.indexOf(jetzt) + 1) % namen.length] : "";
}

// brightness in %; null when there is no display to dim, `alt` while the file is being written
function lichtAnteil(text, max, alt) {
    const wert = parseInt(text, 10), ganz = parseInt(max, 10);
    return !(ganz > 0) ? null : isNaN(wert) ? alt : Math.round(100 * wert / ganz);
}

// ── the menu of the ports (PortsMenue.qml); its data come from tools/leiste-ports.py ──

// the columns of the table; n: width in characters, zahl: on the right side of it
var PORT_SPALTEN = [
    {titel: "", n: 3}, {titel: "Port", n: 6, zahl: true}, {titel: "Prot", n: 6}, {titel: "Name", n: 24}, {titel: "Programm", n: 14}, {titel: "PID", n: 9},
    {titel: "Offen für", n: 12}, {titel: "Läuft", n: 8}, {titel: "↓ rein", n: 10, zahl: true}, {titel: "↑ raus", n: 10, zahl: true}, {titel: "Summe", n: 10, zahl: true}, {titel: "Verb", n: 6, zahl: true}
];
var PORT_GRUPPEN = [
    {id: "hand", titel: "Von Hand gestartet", satz: "Programme, die in einem Terminal laufen. Diese Ports zeigt auch das Feld in der Leiste."},
    {id: "dienst", titel: "Deine Dienste", satz: "Deine Programme ohne Terminal: Dienste, Apps und was eine Sitzung im Hintergrund gestartet hat."},
    {id: "sitzung", titel: "Claude-Sitzungen", satz: "Jede Sitzung öffnet einen Port für sich selbst."},
    {id: "system", titel: "System", satz: "Dienste des Systems. Ihre Programme gehören nicht dir, darum steht hier die Haupt-PID des Dienstes."}
];
// the widest first; ganz: the words for the details
var REICHWEITE = {
    alle: {wort: "alle Netze", ganz: "alle Netze dieses Laptops", farbe: "achtung"},
    lan: {wort: "LAN", ganz: "das Netz, in dem der Laptop ist", farbe: "netz"},
    vpn: {wort: "VPN", ganz: "das VPN", farbe: "netz"},
    tailscale: {wort: "Tailscale", ganz: "deine Geräte im Tailscale", farbe: "netz"},
    vm: {wort: "VM-Netz", ganz: "virtuelle Maschinen auf diesem Laptop", farbe: "netz"},
    laptop: {wort: "nur Laptop", ganz: "nur dieser Laptop", farbe: "leise"}
};
var PORT_ORT = {laptop: "dieser Laptop", lan: "LAN", vpn: "VPN", tailscale: "Tailscale", vm: "VM-Netz", fern: "Internet"};
var PORT_DETAIL = 9; // lines below the table, so that it never moves

function mengeText(b) {
    return b < 1000 ? b + " B" : b < 1e6 ? Math.round(b / 1e3) + " kB" : (b / (b < 1e9 ? 1e6 : 1e9)).toFixed(1).replace(".", ",") + (b < 1e9 ? " MB" : " GB");
}

// null: the first look, a rate needs two
function portsTempo(b) {
    return b === null ? "misst …" : b < 0.5 ? "0" : b < 1000 ? Math.round(b) + " B/s" : tempoText(b);
}

// zeile: the id with the focus, index: where it was, von: the first line in sight, zu: the closed groups
function portsStart() {
    return {zeile: "", index: 0, von: 0, spalte: 0, zu: {sitzung: true, system: true}};
}

function portsRang(p) {
    return Object.keys(REICHWEITE).indexOf(p.reichweite);
}

function portsFuerAndere(ports) {
    const n = ports.filter(p => p.reichweite !== "laptop").length;
    return n ? n + " für andere" : "alle nur Laptop";
}

// More than three UDP ports of one program with the same reach are one line, their numbers are in the details.
function udpGebuendelt(ports) {
    const art = p => p.proto === "udp" ? [p.name, p.programm, p.pid, p.reichweite].join("\n") : p.id;
    const gruppen = new Map();
    ports.forEach(p => gruppen.set(art(p), (gruppen.get(art(p)) || []).concat(p)));
    // the engine of QML has no flatMap
    return [].concat(...[...gruppen.values()].map(g => g.length < 4 ? g : Object.assign({}, g[0], {id: "udp:" + art(g[0]), nummern: g.map(p => p.port)})));
}

// The lines of the table, a flat list: the heads of the groups and the ports of the open ones. Never sorted by traffic, so that
// no line jumps away under the mouse. zellen: as PORT_SPALTEN; farbe: a role, see PortsMenue.qml
function portsZeilen(daten, z) {
    const jetzt = new Date(daten.um * 1000);
    return [].concat(...PORT_GRUPPEN.map((g, i) => {
        const roh = daten.ports.filter(p => p.gruppe === g.id);
        if (roh.length === 0)
            return [];
        const kopf = {id: "g:" + g.id, art: "gruppe", nr: i + 1, titel: g.titel, offen: !z.zu[g.id], zustand: (roh.length === 1 ? "1 Port" : roh.length + " Ports") + " · " + portsFuerAndere(roh),
            achtung: roh.some(p => p.reichweite === "alle"), satz: g.satz};
        if (z.zu[g.id])
            return [kopf];
        const ports = udpGebuendelt(roh.slice().sort((a, b) => portsRang(a) - portsRang(b) || a.proto.localeCompare(b.proto) || a.port - b.port || a.id.localeCompare(b.id)));
        return [kopf].concat(ports.map(p => {
            const tcp = p.proto === "tcp";
            const tempo = b => tcp ? {text: portsTempo(b), farbe: b >= 0.5 ? "gut" : "leise"} : {text: "–", farbe: "leise"};
            return {
                id: p.id, art: "port", port: p, zeichen: !tcp ? "" : p.verbindungen > 0 ? "punkt" : "ring",
                zellen: [
                    {text: "", farbe: "text"},
                    {text: p.nummern.length > 1 ? "×" + p.nummern.length : String(p.port), farbe: "text", fett: true},
                    {text: p.proto, farbe: "leise"},
                    {text: fremdText(p.name, 60), farbe: "text"},
                    {text: fremdText(p.programm, 40) || "–", farbe: p.programm ? "text" : "leise"},
                    {text: p.pid === null ? "–" : String(p.pid), farbe: "leise"},
                    {text: REICHWEITE[p.reichweite].wort, farbe: REICHWEITE[p.reichweite].farbe},
                    {text: portsSeit(p, jetzt) || "–", farbe: "leise"},
                    tempo(p.rein),
                    tempo(p.raus),
                    {text: tcp ? mengeText(p.summeRein + p.summeRaus) : "–", farbe: p.summeRein + p.summeRaus > 0 ? "text" : "leise"},
                    {text: tcp ? String(p.verbindungen) : "–", farbe: p.verbindungen > 0 ? "text" : "leise"}
                ]
            };
        }));
    }));
}

function portsSeit(p, jetzt) {
    return seitWort(p.seit, jetzt).replace(/^ (seit )?/, "");
}

// where the focus is: on its line, or where that was when it is gone
function portsFokus(z, zeilen) {
    const i = zeilen.findIndex(l => l.id === z.zeile);
    return i >= 0 ? i : Math.max(0, Math.min(zeilen.length - 1, z.index));
}

// The first line in sight: as little movement as possible, and never the focus under "▲ 3 weitere" or "▼ 3 weitere".
function portsVon(z, zeilen, platz) {
    const n = zeilen.length, i = portsFokus(z, zeilen);
    if (n <= platz)
        return 0;
    let von = Math.min(z.von, n - platz);
    if (i <= von)
        von = i <= 1 ? 0 : i - 1;
    if (i >= von + platz - 1)
        von = Math.min(n - platz, i - platz + 2);
    return von;
}

// the lines in sight; the first and the last say how many are beyond them
function portsSicht(z, zeilen, platz) {
    const von = portsVon(z, zeilen, platz);
    const mehr = (art, n) => ({id: art, art: "mehr", titel: (art === "oben" ? "▲ " : "▼ ") + n + " weitere"});
    return zeilen.slice(von, von + platz).map((l, i, da) => i === 0 && von > 0 ? mehr("oben", von + 1)
        : i === da.length - 1 && von + platz < zeilen.length ? mehr("unten", zeilen.length - von - platz + 1) : l);
}

function portsKopf(daten) {
    if (daten.ports.length === 0)
        return "";
    const tcp = daten.ports.filter(p => p.proto === "tcp");
    const summe = f => tcp.some(p => p[f] === null) ? null : tcp.reduce((s, p) => s + p[f], 0);
    const rein = summe("rein"), raus = summe("raus");
    return daten.ports.length + (daten.ports.length === 1 ? " Port" : " Ports") + " · " + portsFuerAndere(daten.ports)
        + (tcp.length === 0 ? "" : " · jetzt " + (rein === null || raus === null ? "misst …" : "↓ " + portsTempo(rein) + "  ↑ " + portsTempo(raus) + " (nur TCP)"));
}

// "14:32", when the counting began
function portsAb(daten) {
    return uhrText(new Date(daten.start * 1000), true);
}

// What is below the table: [{wort, text, farbe}], the first line is the title.
function portsDetail(zeile, daten) {
    if (!zeile)
        return [];
    if (zeile.art === "gruppe")
        return [{wort: zeile.titel, text: "", farbe: "text"}, {wort: "", text: zeile.satz, farbe: "text"}, {wort: "", text: zeile.zustand, farbe: "leise"}];
    const p = zeile.port, tcp = p.proto === "tcp";
    const aus = [];
    const dazu = (wort, text, farbe) => aus.push({wort: wort, text: text, farbe: farbe || "text"});
    dazu(p.nummern.length > 1 ? p.nummern.length + " Ports " + p.proto : ":" + p.port + " " + p.proto, fremdText(p.name, 80));

    const pid = p.pid === null ? "" : p.pidArt === "dienst" ? "Haupt-PID des Dienstes " + p.pid : "PID " + p.pid;
    const heisst = p.comm && p.comm !== p.programm ? "Prozessname " + p.comm : "";
    const klammer = [heisst, pid].filter(Boolean).join(", ");
    const was = [(fremdText(p.programm, 60) || "Programm nicht lesbar") + (klammer ? " (" + klammer + ")" : ""), (p.ebene === "system" ? "Systemdienst " : "Dienst ") + p.einheit, "Benutzer " + p.benutzer];
    const seit = portsSeit(p, new Date(daten.um * 1000));
    dazu("Was", was.filter((t, i) => i !== 1 || p.einheit).concat(seit ? "läuft " + (seit === "gerade" ? "seit eben" : "seit " + seit) : []).join(" · "));
    if (p.privat) {
        dazu("Ordner", "Ordner und Befehl nicht gelesen (Einsatz)", "leise");
    } else {
        if (p.befehl)
            dazu("Befehl", fremdText(p.befehl, 180));
        if (p.ordner)
            dazu("Ordner", fremdText(p.ordner, 180));
    }
    if (p.nummern.length > 1)
        dazu("Ports", p.nummern.join(" "));
    dazu("Offen für", REICHWEITE[p.reichweite].ganz + "  (" + p.adressen.map(a => a.adresse + (a.geraet && a.geraet !== "lo" ? " " + a.geraet : "")).join(", ") + ")" + (p.reichweite === "laptop" ? "" : " · Firewall nicht geprüft"), REICHWEITE[p.reichweite].farbe === "leise" ? "text" : REICHWEITE[p.reichweite].farbe);
    if (!tcp) {
        dazu("Traffic", "Bei UDP zählt der Kernel nicht pro Port. Ohne Root gibt es hier keine Zahl.", "leise");
        return aus;
    }
    dazu("Traffic", "jetzt ↓ " + portsTempo(p.rein) + "  ↑ " + portsTempo(p.raus) + " · Summe ↓ " + mengeText(p.summeRein) + "  ↑ " + mengeText(p.summeRaus) + " (Verbindungen, die seit " + portsAb(daten) + " offen waren)");
    if (p.privat)
        dazu("Mit wem", "nicht gezeigt (Einsatz)", "leise");
    else if (p.mit.length === 0)
        dazu("Mit wem", "gerade niemand", "leise");
    const platz = PORT_DETAIL - aus.length, alle = p.mit.length + p.mitMehr;
    const da = p.mit.slice(0, alle > platz ? platz - 1 : platz);
    da.forEach((m, i) => dazu(i ? "" : "Mit wem", (m.art === "laptop" ? (fremdText(m.wer, 40) || "ein Programm") + " (dieser Laptop)" : (m.wer ? fremdText(m.wer, 40) + " " : "") + m.adresse + " (" + PORT_ORT[m.art] + ")")
        + " · " + (m.n ? m.n + " offen" : "eben beendet") + " · ↓ " + mengeText(m.summeRein) + "  ↑ " + mengeText(m.summeRaus), m.n ? "text" : "leise"));
    if (alle > da.length)
        dazu("", "+ " + (alle - da.length) + " weitere", "leise");
    return aus;
}

function portsKnoepfe(zeile) {
    const roh = {wort: "Rohe Liste", tat: ["roh"]};
    if (!zeile)
        return [roh];
    if (zeile.art === "gruppe")
        return [{wort: zeile.offen ? "Zuklappen" : "Aufklappen", tat: ["gruppe", zeile.id.slice(2)]}, roh];
    const p = zeile.port;
    return [{wort: "Adresse kopieren", tat: ["kopieren", p.kopie]}]
        .concat(p.proto === "tcp" ? {wort: "Im Browser öffnen", tat: ["browser", (/443$/.test(p.port) ? "https://" : "http://") + p.kopie]} : [], roh);
}

function portsGehe(z, zeilen, i, platz) {
    const ziel = Math.max(0, Math.min(zeilen.length - 1, i));
    const neu = Object.assign({}, z, {zeile: zeilen.length ? zeilen[ziel].id : "", index: ziel, spalte: ziel === portsFokus(z, zeilen) ? z.spalte : 0});
    return Object.assign(neu, {von: portsVon(neu, zeilen, platz)});
}

function portsKlappe(z, gruppe) {
    return Object.assign({}, z, {zeile: "g:" + gruppe, spalte: 0, zu: Object.assign({}, z.zu, {[gruppe]: !z.zu[gruppe]})});
}

// -> {z, tat}: tat is for Daten.portsTun, null for nothing
function portsTaste(z, taste, zeilen, platz) {
    const i = portsFokus(z, zeilen);
    const knoepfe = portsKnoepfe(zeilen[i]);
    const spalte = Math.min(z.spalte, knoepfe.length - 1);
    const weit = {hoch: -1, runter: 1, seitehoch: 2 - platz, seiterunter: platz - 2, pos1: -zeilen.length, ende: zeilen.length, radhoch: -3, radrunter: 3}[taste];
    if (weit)
        return {z: portsGehe(z, zeilen, i + weit, platz), tat: null};
    if (taste === "links" || taste === "rechts")
        return {z: Object.assign({}, z, {spalte: Math.max(0, Math.min(knoepfe.length - 1, spalte + (taste === "links" ? -1 : 1)))}), tat: null};
    if (/^[1-4]$/.test(taste)) {
        const g = PORT_GRUPPEN[taste - 1].id;
        return {z: zeilen.some(l => l.id === "g:" + g) ? portsKlappe(z, g) : z, tat: null};
    }
    return taste === "enter" ? portsDruck(z, knoepfe[spalte].tat) : {z: z, tat: null};
}

function portsDruck(z, tat) {
    return tat[0] === "gruppe" ? {z: portsKlappe(z, tat[1]), tat: null} : {z: z, tat: tat};
}

// a click on a line of the table: a group opens or closes, a port gets the focus, "3 weitere" moves on
function portsKlick(z, id, zeilen, platz) {
    if (id === "oben" || id === "unten")
        return portsTaste(z, id === "oben" ? "seitehoch" : "seiterunter", zeilen, platz);
    if (id.startsWith("g:"))
        return {z: portsKlappe(z, id.slice(2)), tat: null};
    return {z: portsGehe(z, zeilen, zeilen.findIndex(l => l.id === id), platz), tat: null};
}
