// Tests for logik.js. Run: node --test logik.test.js
const {test} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

// ".pragma library" is QML, not JavaScript
const quelle = fs.readFileSync(path.join(__dirname, "logik.js"), "utf8").replace(/^\.pragma library/, "");
const L = new Function(quelle + "; return {kalenderTag, kurz, breite, summe, fensterName, fensterListe, fensterZeile, zeilen, anordnung, ANORDNUNGEN, sitzungsKnopf, uhrText, rechteZeile, cpuLesen, cpuAnteil, ramAnteil, grad, jsonOder, kiAnteil, RAND, menueStart, menueKnoepfe, menueFrage, menueTaste, menueKlick, menueFokus, menueGehe, bereiche, bereichNummer, staerkeWort, vpnLesen, schritt, ausgabeName, naechsteAusgabe, lichtAnteil, fremdText, meldung, meldungDauer, meldungRein, meldungZu, meldungenGezeigt, meldungenGelesen, meldungenNeu, meldungsFenster, naechsteSitzung, sitzungsReihe, sitzungsZiel, menueBei, menueHinweis, netzwerkLesen, tempo, tempoText, tempoKurz, containerNamen, protokollFehler, programmSchluessel, PORT_SPALTEN, PORT_DETAIL, mengeText, portsTempo, portsStart, portsZeilen, portsFokus, portsVon, portsSicht, portsKopf, portsDetail, portsKnoepfe, portsTaste, portsKlick, portsDruck};")();

const CH = 16 * 4 / 3 * 0.62; // 0xProto at 16 pt
const sitzung = (name, zustand, seit = 0, mehr = {}) => ({name, tmux: name, zustand, seit, art: name === "HEAD" ? "head" : "projekt", wild: false, sid: "s-" + name, ...mehr});
const fenster = (adr, name, flaeche, aktiv = false, zeichen = "") => ({adr, name, flaeche, flaecheName: String(flaeche), aktiv, zeichen});
const alltag = {
    sitzungen: [sitzung("aiia", "wartet")], stream: false, streamManuell: false, verborgen: false, ziel: "", vpn: "", netz: true, kopiert: "",
    mikro: false, bild: false, stumm: false, ton: 45, tonZeigen: false, dns: "ok", platte: 41, fehler: 0, hitze: 54, ki: 62, cpu: 12, ram: 41,
    akku: 78, laedt: false, lan: "", git: null, ports: [], bau: null, eigene: {}, jetzt: new Date(2026, 11, 24, 14, 32)
};
const einsatz = {...alltag, ziel: "192.0.2.42", vpn: "198.51.100.7"};
const zeile = z => L.rechteZeile({...alltag, ...z});
const text = k => [{dreieck: "▲", frage: "?", punkt: "●"}[k.zeichen], k.wort, k.wert].filter(Boolean).join(" ");
const texte = z => zeile(z).map(text);
const finde = (z, id) => zeile(z).find(k => k.id === id);

test("window names", () => {
    const s = [sitzung("HEAD", "arbeitet"), sitzung("bandit-nix/desktop-neu", "arbeitet"), sitzung("wiki", "zu", null, {tmux: "", wild: true})];
    const name = (a, t = "") => L.fensterName(a, t, s);
    assert.equal(name("cockpit", "HEAD"), "HEAD");
    assert.equal(name("kitty", "bandit-nix/desktop-neu"), "desktop-neu");
    assert.equal(name("kitty", "wiki"), "Terminal");
    assert.equal(name("kitty", ""), "Terminal"); // a wild session has no tmux name
    assert.equal(name("kitty", "nvim shell.qml"), "nvim");
    assert.equal(name("foot", "lage"), "lage");
    assert.equal(name("firefox", "HEAD"), "Web");
    assert.equal(name("claude-zeigt", "Claude zeigt"), "zeigt");
    for (const [wort, ...apps] of [
        ["Web", "firefox", "librewolf", "brave-browser", "cockpit-browser"], ["Mail", "thunderbird"], ["Datei", "pcmanfm"],
        ["Doku", "org.kde.okular", "obsidian", "libreoffice-writer", "soffice"], ["Chat", "vesktop", "discord", "org.telegram.desktop"],
        ["Musik", "mpv", "spotify", "Spotify"], ["Handy", "scrcpy", ".scrcpy-wrapped"],
        ["Spiel", "steam", "steam_app_570", "org.prismlauncher.PrismLauncher", "Minecraft 1.21", "com.mojang.minecraft", "com.factorio.Factorio", "gamescope", "heroic", "net.lutris.Lutris"]
    ]) for (const a of apps)
        assert.equal(name(a), wort, a);
    assert.equal(name("com.example.SehrLangerName"), "SehrLangerN…");
    assert.equal(name("org.gimp.GIMP"), "GIMP");
    assert.equal(name(""), "Fenster");
});

test("stream mode: no window and no session button shows a name", () => {
    const s = [sitzung("HEAD", "arbeitet"), sitzung("aiia/kasse", "fragt", 5), sitzung("wiki", "wartet"), sitzung("wild", "arbeitet", 0, {tmux: "", wild: true})];
    const roh = [["cockpit", "HEAD"], ["kitty", "aiia/kasse"], ["foot", "~/src/laden"], ["kitty", "nvim geheim.js"], ["kitty", "lage"], ["claude-zeigt", "x"],
        ["librewolf", "Bank"], ["brave-intern.example.com__-Default", "Seite"], ["", "x"]].map(([appId, title], i) => ({adr: "w" + i, appId, title, flaeche: 1, flaecheName: "1", alter: i, aktiv: false}));
    const l = L.fensterListe(roh, s, true);
    assert.deepEqual(l.map(f => f.name), ["Terminal", "Terminal", "Terminal", "Terminal", "Terminal", "zeigt", "Web", "Fenster", "Fenster"]);
    assert.equal(l[1].zeichen, "frage"); // the sign stays
    assert.equal(L.fensterListe(roh, s, false)[1].name, "kasse");
    const k = (...x) => L.sitzungsKnopf(x, true);
    assert.equal(text(k(s[1])), "? Sitzung fragt");
    assert.equal(text(k(s[2])), "▲ Sitzung wartet");
    assert.equal(text(k(...s)), "? Sitzung +1 warten");
    assert.equal(text(k(s[3])), "● 1 arbeitet");
    assert.deepEqual(k(s[1]).klick, ["befehl", "hin", "aiia/kasse"]); // it still goes there
    assert.doesNotMatch(texte({...einsatz, sitzungen: s, verborgen: true, mikro: true, stumm: true, netz: false, dns: "offen"}).join(" "), /aiia|kasse|wiki|wild|192|198/);
});

test("windows: sorted by workspace and age, scratchpad last, sign of a session that calls", () => {
    const s = [sitzung("HEAD", "wartet"), sitzung("laden", "wartet"), sitzung("wiki", "fragt")];
    const roh = (adr, title, flaeche, alter) => ({adr, appId: "kitty", title, flaeche, flaecheName: "", alter, aktiv: false});
    const l = L.fensterListe([roh("a", "x", -98, 1), roh("b", "laden", 5, 9), roh("c", "wiki", 5, 2), roh("d", "HEAD", 1, 3), roh("e", "x", 10, 4)], s);
    assert.deepEqual(l.map(f => f.adr), ["d", "c", "b", "e", "a"]);
    assert.deepEqual(l.map(f => f.zeichen), ["", "frage", "dreieck", "", ""]); // a waiting HEAD is no news
    assert.deepEqual(L.fensterZeile(l, 9999, CH).filter(k => k.art === "flaeche").map(k => k.wert), ["1", "5", "10", "G"]);
});

test("width: the cases of leiste-breite.py, CPU and RAM shown in everyday use", () => {
    const lang = {sitzungen: [sitzung("bandit-nix", "wartet"), sitzung("b", "wartet", 1), sitzung("c", "wartet", 1)], ki: 100, akku: 100};
    const weit = {ziel: "255.255.255.255", vpn: "255.255.255.255"};
    // [case, state, windows, workspaces, shown windows, characters]
    for (const [fall, z, n, flaechen, gezeigt, zeichen] of [
        ["everyday, usual", alltag, 8, 4, 8, 8],
        ["everyday, usual, 12 windows", alltag, 12, 6, 12, 4],
        ["everyday, longest", {...alltag, ...lang, cpu: 79, ram: 79}, 8, 8, 8, 5],
        ["target, usual", einsatz, 8, 4, 8, 7],
        ["target, longest", {...alltag, ...lang, ...weit}, 8, 4, 8, 4],
        ["target, longest, 8 workspaces", {...alltag, ...lang, ...weit}, 8, 8, 7, 4],
        ["target, muted, microphone", {...einsatz, stumm: true, mikro: true}, 8, 4, 8, 5],
        ["target, everything high", {...alltag, ...lang, ...weit, cpu: 100, ram: 100, stumm: true, mikro: true}, 8, 8, 2, 5]
    ]) {
        // without the words that leave first ("little room" has them)
        const platz = 2256 - L.RAND - L.summe(L.rechteZeile({...alltag, ...z, eigene: {"leiste.geraete": false, "leiste.ports": false}}), CH);
        // the active window is the last one: it must stay
        const l = Array.from({length: n}, (_, i) => fenster("w" + i, "ABCDEFGHIJKLMNOP", 1 + Math.floor(i * flaechen / n), i === n - 1));
        const k = L.fensterZeile(l, platz, CH);
        const f = k.filter(x => x.id.startsWith("f"));
        assert.ok(L.summe(k, CH) <= platz, `${fall}: ${L.summe(k, CH)} px in ${platz} px`);
        assert.ok(f.some(x => x.art === "aktiv"), fall);
        assert.deepEqual([f.length, f[0].wert.length], [gezeigt, zeichen], fall);
        assert.equal(k.at(-1).wert, gezeigt === n ? f.at(-1).wert : "+" + (n - gezeigt), fall);
    }
});

test("width: a sign counts, short names need no cut, no room at all keeps the active window", () => {
    const l = [fenster("a", "Web", 1), fenster("b", "laden", 1, true, "dreieck"), fenster("c", "Mail", 2)];
    const k = L.fensterZeile(l, 1000, CH);
    assert.deepEqual(k.map(x => x.wert), ["1", "Web", "laden", "2", "Mail"]);
    assert.equal(L.breite(k[2], CH) - L.breite({...k[2], zeichen: ""}, CH), 23);
    assert.equal(L.breite({...k[2], wert: "↓1 ↑2"}, CH) - L.breite({...k[2], wert: "a1 b2"}, CH), 8); // arrows are wider
    assert.deepEqual(k[2].klick, ["fenster", "b"]);
    assert.deepEqual(k[2].mitte, ["zu", "b"]);
    assert.deepEqual(L.fensterZeile(l, 10, CH).map(x => x.id), ["n1", "fb", "plus"]);
    assert.deepEqual(L.fensterZeile([], 1000, CH), []);
});

const arbeit = {
    lan: "lan-adresse", git: {ordner: "/home/x/laden", zweig: "kasse", geaendert: 3, vor: 1, nach: 0}, bau: 250,
    ports: [{port: 4444, offen: true}, {port: 3000, offen: false}]
};

test("address, git, ports, build", () => {
    const nur = (z, ...ids) => zeile({...arbeit, ...z}).filter(k => ids.includes(k.id)).map(text);
    const neue = ["ziel", "vpn", "lan", "ports", "git", "bau"];
    assert.deepEqual(nur({}, ...neue), ["LAN lan-adresse", "Ports 4444 (3000)", "git kasse ±3 ↑1", "● Bau 4 min"]);
    // the address others reach: the VPN's when there is one
    assert.deepEqual(nur({ziel: einsatz.ziel}, "ziel", "vpn", "lan"), ["Ziel " + einsatz.ziel, "LAN lan-adresse"]);
    assert.deepEqual(nur({vpn: einsatz.vpn}, "vpn", "lan"), ["VPN " + einsatz.vpn]);
    assert.deepEqual(nur({ports: [1, 2, 3, 4, 5].map(port => ({port, offen: true}))}, "ports"), ["Ports 1 2 3 +2"]);
    assert.deepEqual(nur({git: {ordner: "", zweig: "ein-sehr-langer-zweig", geaendert: 0, vor: 0, nach: 2}}, "git"), ["git ein-sehr-langer… ↓2"]);
    for (const [s, wort] of [[5, "5 s"], [60, "1 min"], [3700, "1 h 1 min"]])
        assert.deepEqual(nur({bau: s}, "bau"), ["● Bau " + wort]);
    assert.deepEqual(finde(arbeit, "git").klick, ["befehl", "gitZeigen", "/home/x/laden"]);
});

test("DNS, net speed, sound and Bluetooth, as the bar at the bottom had them", () => {
    const geraete = {tempo: {rein: 1.25e6, raus: 30400}, bt: {an: true, verbunden: 1, akku: 80}};
    const nur = z => zeile({...geraete, ...z}).filter(k => ["ton", "bt", "netz", "dns"].includes(k.id));
    assert.deepEqual(nur({}).map(text), ["Ton 45%", "BT 80%", "Netz ↓1,3M ↑ 30k", "DNS an"]);
    assert.deepEqual(nur({}).map(k => k.klick), [["menue", ""], ["menue", "bluetooth"], ["menue", "wlan"], ["menue", "system"]]);
    for (const [bt, wort] of [[{an: false, verbunden: 0, akku: null}, "BT aus"], [{an: true, verbunden: 0, akku: null}, "BT an"], [{an: true, verbunden: 2, akku: null}, "BT 2 Geräte"], [{an: true, verbunden: 1, akku: null}, "BT 1 Gerät"]])
        assert.equal(text(finde({bt}, "bt")), wort);
    // nothing known, no adapter, no output: no word
    assert.deepEqual(nur({tempo: null, bt: null, ton: null, tonZeigen: true, dns: ""}), []);
    // what is wrong is said also when the owner switched the words off, and the sound while it is turned
    assert.deepEqual(nur({eigene: {"leiste.geraete": false}}), []);
    assert.deepEqual(nur({eigene: {"leiste.geraete": false}, netz: false, dns: "offen", tonZeigen: true}).map(text), ["Ton 45%", "Netz weg", "DNS offen"]);
    assert.deepEqual(nur({stumm: true, netz: false, dns: "offen"}).map(text), ["Stumm", "BT 80%", "Netz weg", "DNS offen"]);
    // the numbers keep their width, so the bar does not jump
    assert.deepEqual([0, 999499, 999600, 1.25e6, 9.96e6, 1.2e8].map(L.tempoKurz), ["  0k", "999k", "1,0M", "1,3M", " 10M", "120M"]);
    // the order they leave in: before the step, git, CPU and RAM
    const reihe = zeile({...arbeit, ...geraete, schritt: {text: "● a", class: "laeuft"}});
    assert.deepEqual(reihe.filter(k => k.weg > 24).sort((a, b) => b.weg - a.weg).map(k => k.id), ["dns", "lan", "netz", "bt", "ton", "schritt"]);
    assert.equal(finde({tonZeigen: true}, "ton").weg, undefined);
});

test("stream mode: no address, branch, folder or port", () => {
    const k = zeile({...arbeit, verborgen: true});
    assert.doesNotMatch(JSON.stringify(k), /lan-adresse|kasse|laden|4444|3000/);
    assert.equal(text(k.find(x => x.id === "lan")), "LAN verborgen");
});

test("the owner's settings switch buttons off, warnings stay", () => {
    const eigene = Object.fromEntries(["adresse", "ports", "git", "bau", "last", "ki", "geraete"].map(n => ["leiste." + n, false]));
    assert.deepEqual(texte({...arbeit, sitzungen: [], eigene}), ["Akku 78%", "Do 24.12. 14:32", "Los", "Menü"]);
    assert.deepEqual(texte({...arbeit, sitzungen: [], eigene, cpu: 90, ki: 90}).slice(0, 2), ["▲ KI 90%", "▲ CPU 90%"]);
});

test("arrangement: the sign of the workspace in front, the same signs as kacheln.lua", () => {
    const stand = {standard: "auto", flaechen: {"3": "haupt", "4": "quatsch"}};
    assert.deepEqual([1, 3, 4].map(n => L.anordnung(stand, n)), ["auto", "haupt", ""]);
    assert.equal(L.anordnung({}, 1), "");
    const k = L.zeilen([], [], 1000, CH, "haupt").links;
    assert.deepEqual([k.length, k[0].wert, k[0].klick, k[0].mitte], [1, "[]=", ["befehl", "anordnungVor"], ["befehl", "anordnungZurueck"]]);
    assert.deepEqual(L.zeilen([], [], 1000, CH, "").links, []);
    const lua = fs.readFileSync(path.join(__dirname, "../hyprland/kacheln.lua"), "utf8");
    const dort = Object.fromEntries([...lua.matchAll(/name = "(\w+)".*zeichen = "([^"]*)"/g)].map(m => [m[1], m[2].replace("\\\\", "\\")]));
    assert.deepEqual({...L.ANORDNUNGEN}, dort);
});

test("little room: what is only good to know leaves first, the windows stay readable", () => {
    const l = n => Array.from({length: n}, (_, i) => fenster("w" + i, "ABCDEFGHIJKLMNOP", 1 + Math.floor(i / 2), i === 0));
    const bei = (n, platz, z = {}) => L.zeilen(l(n), zeile({...arbeit, ...z}), platz, CH, "auto");
    const ids = r => r.rechts.map(k => k.id).join(" ");
    const geraete = {tempo: {rein: 1, raus: 1}, bt: {an: false, verbunden: 0, akku: null}};
    assert.equal(ids(bei(2, 2256)), "sitzung ports git bau ton ki cpu ram akku uhr los menue");
    assert.equal(ids(bei(1, 2256, {...geraete, lan: "", ports: [], bau: null})), "sitzung ports git ton bt netz dns ki cpu ram akku uhr los menue");
    assert.equal(ids(bei(4, 2256, {...geraete, ports: [], bau: null})), "sitzung git ton bt ki cpu ram akku uhr los menue");
    assert.equal(ids(bei(12, 2256)), "sitzung bau ki akku uhr los menue");
    assert.ok(ids(bei(12, 1280, {ziel: einsatz.ziel})).includes("ziel lan")); // in an engagement the address stays
    for (const [n, platz] of [[2, 2256], [6, 2256], [12, 2256], [8, 1920]]) {
        const r = bei(n, platz);
        assert.ok(L.RAND + L.summe(r.links, CH) + L.summe(r.rechts, CH) <= platz, n + " windows in " + platz);
        assert.equal(r.links.filter(k => k.id.startsWith("f")).length, n);
    }
});

test("little room: everything at once still fits in one line", () => {
    const l = (n, k = 1) => Array.from({length: n}, (_, i) => fenster("w" + i, "ABCDEFGHIJKLMNOP", 1 + Math.floor(i / k), i === n - 1));
    const lang = {sitzungen: [sitzung("bandit-nix", "wartet"), sitzung("b", "wartet", 1)], ziel: "255.255.255.255", vpn: "255.255.255.255", ports: [1, 2, 3, 4].map(i => ({port: 10000 + i, offen: true})),
        git: {ordner: "", zweig: "ein-sehr-langer-zweig", geaendert: 33, vor: 11, nach: 12}, bau: 36000, schritt: {text: "● Links im Wiki prüfen und noch mehr", class: "laeuft"}};
    const anruf = {...lang, stream: true, mikro: true, kamera: true, bild: true, stumm: true};
    const schlimm = {...anruf, netz: false, dns: "offen", hitze: 99, platte: 99, fehler: 12, meldungen: 12, ruhe: true, ki: 100, cpu: 100, ram: 100, akku: 9};
    const ids = (z, n, platz = 2256) => {
        const r = L.zeilen(l(n), zeile(z), platz, CH, "auto");
        assert.ok(L.RAND + L.summe(r.links, CH) + L.summe(r.rechts, CH) <= platz);
        assert.ok(r.links.some(k => k.art === "aktiv"));
        return r.rechts.map(k => k.id).join(" ");
    };
    for (const n of [1, 8, 12, 30]) {
        ids(lang, n);
        // what others see or hear of the owner, the target and the two buttons never leave
        for (const z of [anruf, schlimm])
            for (const id of ["stream", "ziel", "vpn", "mikro", "kamera", "bild", "uhr", "los", "menue"])
                assert.ok(ids(z, n).split(" ").includes(id), id + " with " + n + " windows");
    }
    assert.match(ids(schlimm, 1), /fehler/); // the last warning to leave
    // of the rest the step goes first
    const rest = {...arbeit, lan: "", schritt: lang.schritt, eigene: {"leiste.geraete": false}};
    const alle = zeile(rest).map(k => k.id);
    const summe = L.summe(zeile(rest), CH) + L.RAND;
    assert.equal(L.zeilen([], zeile(rest), summe, CH, "").rechts.length, alle.length);
    assert.deepEqual(L.zeilen(l(1), zeile(rest), summe, CH, "").rechts.map(k => k.id), alle.filter(id => id !== "schritt"));
});

test("the button Los: always there, left of the menu", () => {
    for (const z of [{}, einsatz, {stream: true, verborgen: true}, {eigene: {"leiste.ki": false}}])
        assert.deepEqual(zeile(z).slice(-2).map(k => [text(k), k.klick]), [["Los", ["befehl", "los"]], ["Menü", ["menue", ""]]]);
});

test("the step of a session", () => {
    const k = (t, c, z = {}) => finde({schritt: {text: t, class: c}, ...z}, "schritt");
    assert.deepEqual(["laeuft", "fund", "warn", "zu"].map(c => [k("● Links prüfen", c).zeichen, k("● Links prüfen", c).art]),
        [["punkt", ""], ["dreieck", "achtung"], ["dreieck", "fehler"], ["ring", "leise"]]);
    assert.equal(k("● Links prüfen", "laeuft").wert, "Links prüfen"); // lage's own sign is drawn instead
    assert.equal(k("● " + "x".repeat(40), "laeuft").wert.length, 24);
    assert.deepEqual(k("● a", "laeuft").klick, ["befehl", "schrittZeigen"]);
    assert.equal(k("", undefined), undefined);
    assert.equal(k("●", "laeuft"), undefined); // stream mode of lage
    assert.equal(k("● Geheim", "laeuft", {verborgen: true}), undefined);
});

test("camera: a word only while it films, also in stream mode", () => {
    assert.equal(text(finde({kamera: true}, "kamera")), "Kamera an");
    assert.equal(text(finde({kamera: true, verborgen: true}, "kamera")), "Kamera an");
    assert.equal(finde({kamera: false}, "kamera"), undefined);
});

test("network speed: only real devices, two readings", () => {
    const text = (w, t) => `Inter-|   Receive\n face |bytes\n    lo: 5 0 0 0 0 0 0 0 5 0\n wlan0: ${w} 1 0 0 0 0 0 0 500 1\n  tun0:${t} 1 0 0 0 0 0 0 ${t} 1\ndocker0: 9 1 0 0 0 0 0 0 9 1\n enp1s0: 0 0 0 0 0 0 0 0 0 0\n`;
    assert.deepEqual(L.netzwerkLesen(text(1000, 77)), {rein: 1000, raus: 500});
    assert.deepEqual(L.netzwerkLesen(""), {rein: 0, raus: 0});
    assert.equal(L.tempo(null, {um: 5, rein: 1, raus: 1}), null);
    assert.equal(L.tempo({um: 5, rein: 1, raus: 1}, {um: 5, rein: 9, raus: 9}), null);
    assert.equal(L.tempo({um: 0, rein: 1, raus: 1}, {um: 2, rein: 1501, raus: 1}), null); // two reads at the start
    assert.deepEqual(L.tempo({um: 0, rein: 1000, raus: 500}, {um: 2000, rein: 5000, raus: 100}), {rein: 2000, raus: 0}); // a device that was unplugged takes its bytes along
    assert.deepEqual([0, 30400, 999499, 1.25e6, 2e7].map(L.tempoText), ["0 kB/s", "30 kB/s", "999 kB/s", "1,3 MB/s", "20,0 MB/s"]);
});

test("containers and journal: what waybar-containers and waybar-logs print", () => {
    assert.deepEqual(L.containerNamen({text: "CTR 2", tooltip: "wiki (example/wiki:1)\nablage (example/db:2) [podman]"}), ["wiki", "ablage"]);
    assert.deepEqual(L.containerNamen({text: ""}), []);
    const logs = (n, rest = "") => ({tooltip: `Failed units: 0\n  none\n\nJournal errors, last 15 min: ${n}\n\nLast errors this boot:\n${rest}`});
    assert.deepEqual([0, 12].map(n => L.protokollFehler(logs(n))), [0, 12]);
    assert.equal(L.protokollFehler(logs(0, "\n\nHealth check incomplete:\n  journalctl (15 min) timed out")), null);
    assert.equal(L.protokollFehler(logs(2, "\n\nHealth check incomplete:\n  journalctl (this boot) timed out")), 2);
    assert.equal(L.protokollFehler({}), null);
});

test("session button", () => {
    const knopf = (...s) => L.sitzungsKnopf(s);
    const k = knopf(sitzung("a/laden", "wartet", 50), sitzung("wiki", "arbeitet"));
    assert.equal(text(k), "▲ laden wartet");
    assert.equal(k.art, "ruf");
    assert.deepEqual(k.klick, ["befehl", "hin", "a/laden"]);
    assert.equal(text(knopf(sitzung("neu", "wartet", 90), sitzung("alt", "wartet", 10), sitzung("ohne", "wartet", null))), "▲ alt +2 warten");
    // the wild ones come last in the data, but a question goes first
    const wild = knopf(sitzung("laden", "wartet", 1), sitzung("wiki", "fragt", null, {wild: true, tmux: ""}));
    assert.equal(text(wild), "? wiki +1 warten");
    assert.deepEqual(wild.klick, ["befehl", "hin", "s-wiki"]);
    assert.equal(text(knopf(sitzung("HEAD", "fragt"))), "? HEAD fragt");
    assert.equal(knopf(sitzung("HEAD", "wartet"), sitzung("a", "fertig"), sitzung("b", "zu")), null);
    assert.equal(knopf(sitzung("HEAD", "arbeitet")), null);
    const eine = knopf(sitzung("HEAD", "arbeitet"), sitzung("a", "arbeitet"));
    assert.equal(text(eine), "● 1 arbeitet");
    assert.equal(eine.art, "leise");
    assert.equal(text(knopf(sitzung("a", "arbeitet"), sitzung("b", "arbeitet"), sitzung("c", "arbeitet", 1, {wild: true}))), "● 3 arbeiten");
});

test("right half: everyday, target, stream", () => {
    assert.deepEqual(texte({}), ["▲ aiia wartet", "Ports –", "Ton 45%", "DNS an", "KI 62%", "CPU 12%", "RAM 41%", "Akku 78%", "Do 24.12. 14:32", "Los", "Menü"]);
    assert.deepEqual(texte(einsatz), ["▲ aiia wartet", "Ziel 192.0.2.42", "VPN 198.51.100.7", "Ports –", "Ton 45%", "DNS an", "KI 62%", "Akku 78%", "14:32", "Los", "Menü"]);
    assert.deepEqual(texte({...einsatz, vpn: "", cpu: 80}).slice(1), ["Ziel 192.0.2.42", "Ports –", "Ton 45%", "DNS an", "KI 62%", "▲ CPU 80%", "Akku 78%", "14:32", "Los", "Menü"]);
    const strom = texte({...einsatz, stream: true, verborgen: true});
    assert.deepEqual(strom.slice(1, 4), ["Stream", "Ziel verborgen", "VPN verborgen"]);
    assert.ok(!JSON.stringify(zeile({...einsatz, verborgen: true})).includes("192.0.2.42")); // also before the flag files are read
    assert.equal(text(finde({...einsatz, kopiert: "ziel", verborgen: true}, "ziel")), "Ziel kopiert");
    assert.deepEqual(finde({stream: true, streamManuell: true}, "stream").klick, ["befehl", "streamAus"]);
    assert.deepEqual(finde({stream: true}, "stream").klick, []);
});

test("right half: only when it counts", () => {
    assert.deepEqual(texte({sitzungen: [], mikro: true, bild: true, stumm: true, tonZeigen: true, netz: false, dns: "offen", hitze: 91, platte: 92, fehler: 2, ki: 88, cpu: 93, ram: 91, akku: 19}),
        ["Ports –", "MIC an", "Bild geteilt", "Stumm", "Netz weg", "DNS offen", "▲ Heiß 91°", "▲ Platte 92%", "▲ Fehler 2", "▲ KI 88%", "▲ CPU 93%", "▲ RAM 91%", "▲ Akku 19%", "Do 24.12. 14:32", "Los", "Menü"]);
    assert.equal(finde({fehler: 1}, "fehler").art, "fehler");
    assert.equal(text(finde({fehler: null}, "fehler")), "▲ Fehler ?");
    assert.equal(finde({hitze: 85}, "hitze").art, "achtung");
    for (const [z, id] of [[{hitze: 84}, "hitze"], [{hitze: null}, "hitze"], [{platte: 89}, "platte"], [{platte: null}, "platte"], [{ki: null}, "ki"], [{cpu: null}, "cpu"], [{akku: null}, "akku"]])
        assert.equal(finde(z, id), undefined, id);
    assert.equal(finde({ki: 84}, "ki").art, "");
    assert.equal(finde({ki: 85}, "ki").art, "achtung");
    assert.equal(finde({cpu: 79}, "cpu").art, "");
    assert.equal(text(finde({akku: 20}, "akku")), "Akku 20%");
    assert.equal(text(finde({akku: 12, laedt: true}, "akku")), "Akku 12% lädt");
    assert.equal(text(finde({tonZeigen: true}, "ton")), "Ton 45%");
    assert.equal(zeile({}).at(-1).nach, L.RAND); // the corner belongs to the menu button
});

test("every button does something that exists, or is plain text", () => {
    const voll = {sitzungen: [], stream: true, mikro: true, bild: true, netz: false, dns: "offen", hitze: 91, platte: 92, fehler: 2, meldungen: 3, ruhe: true};
    const zustaende = [voll, {...voll, stumm: true, streamManuell: true, ki: 88, cpu: 93, ram: 91, akku: 9}, {...voll, tonZeigen: true, ziel: "x", vpn: "y", sitzungen: [sitzung("a", "arbeitet")]}, {}];
    for (const k of zustaende.flatMap(zeile)) {
        const [was, wohin] = k.klick;
        assert.ok(["menue", "befehl", "kopieren", "tonAn", "ports", undefined].includes(was), k.id);
        if (was === "menue" && wohin !== "")
            assert.ok(L.bereichNummer(wohin) > 0, k.id + " opens " + wohin);
    }
    assert.deepEqual(finde({fehler: 1}, "fehler").klick, ["befehl", "fehlerZeigen"]);
    assert.deepEqual(finde({}, "uhr").klick, ["menue", "kalender"]);
    for (const id of ["ki", "cpu", "ram", "akku", "hitze", "platte", "mikro", "bild", "dns"]) // the old bar had no click there
        assert.deepEqual(zeile({...voll, ki: 1, cpu: 1, ram: 1, akku: 50}).find(k => k.id === id).klick, [], id);
});

test("calendar: weeks from Monday, today marked, months back and forth", () => {
    const k = (d, seite = 0) => L.bereiche({...funk, jetzt: d}, 9, seite).find(b => b.nr === 9);
    const wochen = b => b.wochen.map(w => w.map(t => t.heute ? "[" + t.tag + "]" : t.tag).join(" "));
    const xmas = new Date(2026, 11, 25, 9, 0);
    assert.deepEqual([k(xmas).titel, k(xmas).zustand, k(xmas).zeilen[0].text], ["Kalender", "Fr 25. Dezember", "Dezember 2026"]);
    assert.deepEqual(wochen(k(xmas)), [" 1 2 3 4 5 6", "7 8 9 10 11 12 13", "14 15 16 17 18 19 20", "21 22 23 24 [25] 26 27", "28 29 30 31   "]);
    assert.deepEqual([k(xmas, 1).zeilen[0].text, k(xmas, -12).zeilen[0].text, k(xmas, 1).zustand], ["Jänner 2027", "Dezember 2025", "Fr 25. Dezember"]);
    assert.doesNotMatch(wochen(k(xmas, 1)).join(), /\[/); // the 25th of another month is not today
    assert.equal(k(new Date(2028, 0, 31), 1).wochen.flat().at(-6).tag, "29"); // from the 31st into a leap February
    assert.equal(k(new Date(2026, 1, 1)).wochen[0][6].tag, "1"); // a Sunday
    assert.equal(k(new Date(2027, 1, 1)).wochen.length, 4);
    assert.equal(L.bereiche({...funk, jetzt: xmas}, 0, 0).find(b => b.nr === 9).wochen, undefined); // closed

    const d = {...funk, jetzt: xmas};
    assert.deepEqual(drueck("9", d), {zeile: "b9:monat", offen: 9, seite: 0, taten: []});
    assert.equal(drueck("9 rechts rechts links", d).seite, 1);
    assert.equal(drueck("9 links links links", d).seite, -3);
    assert.equal(drueck("9 links pos1", d).seite, 0);
    assert.equal(drueck("9 links enter", d).seite, 0); // "heute"
    assert.equal(drueck("9 hoch rechts", d).seite, 1); // on its head too
    assert.equal(drueck("9 enter 9", d).offen, 9);
    assert.deepEqual(drueck("4 pos1 runter pos1", d), {zeile: "b4:schalter", offen: 4, seite: 0, taten: []});
    const da = {...alles, bereiche: L.bereiche(d, 9, 2)};
    const z = {...L.menueGehe(L.menueStart(), "b9:monat", 0), offen: 9, seite: 2};
    assert.deepEqual([0, 1, 2].map(i => L.menueKlick(z, "b9:monat", i, da).z.seite), [0, 1, 3]); // heute ‹ ›
    assert.match(L.menueHinweis("b9:monat"), /Pos1/);
});

test("calendar: a day can be chosen, with the mouse and with the arrows", () => {
    const xmas = new Date(2026, 11, 25, 9, 0);
    const b = (seite = 0, tag = 0, d = xmas) => L.bereiche({...funk, jetzt: d}, 9, seite, tag).find(b => b.nr === 9);
    const zeile = (...a) => { const z = b(...a).zeilen.find(z => z.id === "b9:tag"); return z.text + " | " + z.zustand; };
    const wahl = (...a) => b(...a).wochen.flat().filter(t => t.wahl).map(t => t.tag);
    assert.equal(zeile(), "Fr 25. Dezember | heute · KW 52"); // nothing chosen yet: today
    assert.equal(zeile(1), "Fr 1. Jänner | in 7 Tagen · KW 53"); // in another month its first; the ISO week of the old year
    assert.equal(zeile(0, 26), "Sa 26. Dezember | morgen · KW 52");
    assert.equal(zeile(0, 24), "Do 24. Dezember | gestern · KW 52");
    assert.equal(zeile(0, 1), "Di 1. Dezember | vor 24 Tagen · KW 49");
    assert.equal(zeile(3, 29, new Date(2026, 0, 25)), "Mi 29. April | in 94 Tagen · KW 18"); // over the change to summer time
    assert.equal(zeile(0, 1, new Date(2029, 0, 5)), "Mo 1. Jänner | vor 4 Tagen · KW 1");
    assert.deepEqual([wahl(), wahl(0, 3), wahl(1)], [["25"], ["3"], ["1"]]);

    const d = {...funk, jetzt: xmas};
    const stand = tasten => {
        const z = tasten.split(" ").reduce((z, t) => L.menueTaste(z, t, {...alles, bereiche: L.bereiche(d, z.offen, z.seite, z.tag)}).z, L.menueStart());
        return [z.zeile, z.seite, z.tag];
    };
    assert.deepEqual(stand("9 runter"), ["b9:tag", 0, 0]);
    assert.deepEqual(stand("9 runter rechts"), ["b9:tag", 0, 26]);
    assert.deepEqual(stand("9 runter links links"), ["b9:tag", 0, 23]);
    assert.deepEqual(stand("9 runter" + " rechts".repeat(7)), ["b9:tag", 1, 1]); // into the next month
    assert.deepEqual(stand("9 rechts runter links"), ["b9:tag", 0, 31]); // and back into the last one
    assert.deepEqual(stand("9 runter hoch"), ["b9:tag", 0, 18]); // a week
    assert.deepEqual(stand("9 runter hoch hoch hoch hoch"), ["b9:monat", 0, 4]); // from the first week back to the month
    assert.deepEqual(stand("9 runter runter"), ["fuss", 0, 0]); // from the last week on to the end
    assert.deepEqual(stand("9 runter hoch runter"), ["b9:tag", 0, 25]);
    assert.deepEqual(stand("9 runter rechts pos1"), ["b9:tag", 0, 0]);
    assert.deepEqual(stand("9 runter links hoch hoch hoch hoch rechts"), ["b9:monat", 1, 0]); // another month starts afresh
    assert.deepEqual(drueck("9 runter enter", d).taten, ["befehl kalenderMehr"]);

    const z = {...L.menueGehe(L.menueStart(), "ton", 0), offen: 9, seite: 1};
    const geklickt = L.kalenderTag(z, 1, 14);
    assert.deepEqual([geklickt.zeile, geklickt.offen, geklickt.seite, geklickt.tag], ["b9:tag", 9, 1, 14]);
    assert.match(L.menueHinweis("b9:tag"), /Thunderbird/);
});

test("clock is German without LANG", () => {
    assert.equal(L.uhrText(new Date(2027, 2, 7, 4, 5), false), "So 07.03. 04:05");
    assert.equal(L.uhrText(new Date(2027, 2, 7, 4, 5), true), "04:05");
});

test("parsing", () => {
    const a = L.cpuLesen("cpu  100 0 50 800 50 0 0 0 7 0\ncpu0 1 2 3\n");
    assert.deepEqual(a, {ruhe: 850, alles: 1000});
    assert.equal(L.cpuAnteil(null, a), null);
    assert.equal(L.cpuAnteil(a, a), null);
    assert.equal(L.cpuAnteil(a, L.cpuLesen("cpu 125 0 50 860 65 0 0 0 0 0")), 25);
    assert.equal(L.ramAnteil("MemTotal:       1000 kB\nMemFree: 1 kB\nMemAvailable:    590 kB\n"), 41);
    assert.equal(L.ramAnteil(""), null);
    assert.equal(L.grad("54600\n"), 55);
    assert.equal(L.grad(""), null);
    const alt = [1];
    for (const kaputt of ["", "{", "null", "{}", "3"])
        assert.equal(L.jsonOder(kaputt, alt), alt);
    assert.deepEqual(L.jsonOder("[2]", alt), [2]);
    assert.equal(L.kiAnteil({seven_day: {used_percentage: 61.6}}), 62);
    assert.equal(L.kiAnteil({}), null);
    assert.equal(L.kiAnteil({seven_day: {used_percentage: null}}), null);
});

const alles = {ausgaben: 2, licht: true, bereiche: []};
// presses the keys one after the other: the last state and everything that was done
const tippe = (tasten, da = alles, z = L.menueStart()) => {
    const taten = [];
    for (const t of tasten.split(" ")) {
        const r = L.menueTaste(z, t, da);
        z = r.z;
        if (r.tat)
            taten.push(r.tat.join(" "));
    }
    return {...z, taten};
};

test("menu: keys on the sliders", () => {
    assert.deepEqual(tippe("rechts links enter stumm").taten, ["ton 5", "ton -5", "stumm", "stumm"]);
    assert.deepEqual(tippe("runter runter rechts links enter stumm").taten, ["hell 5", "hell -5", "stumm"]);
    assert.equal(tippe("hoch").zeile, "ton");
    assert.equal(tippe("runter runter runter runter").zeile, "fuss");
    assert.equal(tippe("runter runter", {...alles, licht: false}).zeile, "fuss");
});

test("menu: output line", () => {
    assert.deepEqual(tippe("runter enter rechts rechts enter").taten, ["ausgabe", "befehl tonMehr"]);
    assert.deepEqual(tippe("runter enter", {...alles, ausgaben: 1}).taten, ["befehl tonMehr"]);
    // the second output went away while the focus was on the second button
    assert.deepEqual(tippe("enter", {...alles, ausgaben: 1}, L.menueGehe(L.menueStart(), "ausgabe", 1)).taten, ["befehl tonMehr"]);
});

test("menu: the footer asks before off, restart and logging out, and only then", () => {
    const fuss = "runter runter runter ";
    assert.deepEqual(L.menueKnoepfe("fuss", "", 2).map(k => k.wort), ["Sperren", "Schlafen", "Neu starten", "Aus", "Abmelden"]);
    assert.deepEqual(tippe(fuss + "enter").taten, ["befehl sperren"]);
    assert.deepEqual(tippe(fuss + "rechts enter").taten, ["befehl schlafen"]);
    for (const [weg, befehl, frage] of [["rechts rechts", "neustart", "Wirklich neu starten?"], ["rechts rechts rechts", "aus", "Wirklich ausschalten?"],
        ["rechts rechts rechts rechts", "abmelden", "Wirklich abmelden?"]]) {
        const gefragt = tippe(fuss + weg + " enter");
        assert.deepEqual(gefragt, {zeile: "fuss", spalte: 0, frage: befehl, offen: 0, seite: 0, tag: 0, taten: []});
        assert.equal(L.menueFrage(gefragt.frage), frage);
        assert.deepEqual(tippe(fuss + weg + " enter rechts enter").taten, ["befehl " + befehl]);
        // Enter twice says no, and the focus is back where it was
        assert.deepEqual(tippe(fuss + weg + " enter enter"), {zeile: "fuss", spalte: weg.split(" ").length, frage: "", offen: 0, seite: 0, tag: 0, taten: []});
        assert.deepEqual(tippe(fuss + weg + " enter hoch"), {zeile: "hell", spalte: 0, frage: "", offen: 0, seite: 0, tag: 0, taten: []});
        assert.equal(tippe(fuss + weg + " enter runter").frage, befehl);
    }
    assert.equal(tippe(fuss + "rechts rechts rechts rechts rechts enter").frage, "abmelden"); // the last one, further right is nothing
    assert.equal(L.menueFrage(""), "");
});

test("menu: right after the question a click or Enter in the footer does nothing", () => {
    const frisch = {...alles, bedenkzeit: true};
    for (const [i, befehl] of [[2, "neustart"], [3, "aus"], [4, "abmelden"]]) {
        const {z} = L.menueKlick(L.menueStart(), "fuss", i, alles);
        assert.equal(z.frage, befehl);
        for (const knopf of [0, 1]) // the focus stays on "Nein" too
            assert.deepEqual(L.menueKlick(z, "fuss", knopf, frisch), {z, tat: null});
        assert.deepEqual(tippe("enter", frisch, z), {...z, taten: []});
        assert.deepEqual(tippe("rechts enter", frisch, z), {...z, spalte: 1, taten: []});
        assert.deepEqual(L.menueKlick(z, "fuss", 1, alles).tat, ["befehl", befehl]);
        assert.equal(L.menueKlick(z, "fuss", 0, alles).z.frage, "");
        assert.deepEqual(L.menueKlick(z, "ton", 0, frisch), {z: L.menueStart(), tat: ["stumm"]}); // elsewhere a click works
    }
});

test("menu: steps, outputs, brightness", () => {
    assert.equal(L.schritt(45, 5, 0, 100), 50);
    assert.equal(L.schritt(98, 5, 0, 100), 100);
    assert.equal(L.schritt(120, 5, 0, 100), 120);
    assert.equal(L.schritt(120, -5, 0, 100), 115);
    assert.equal(L.schritt(3, -5, 0, 100), 0);
    assert.equal(L.schritt(8, -5, 5, 100), 5);
    assert.equal(L.schritt(2, -5, 5, 100), 2);
    assert.equal(L.ausgabeName("alsa_output.pci-0000_c1_00.6.analog-stereo", "HD Audio Controller Analog Stereo"), "Laptop");
    assert.equal(L.ausgabeName("alsa_output.pci-0000_c1_00.1.hdmi-stereo", "HD Audio HDMI"), "Bildschirm");
    assert.equal(L.ausgabeName("bluez_output.1", "Kopfhörer"), "Kopfhörer");
    assert.equal(L.ausgabeName("x", ""), "x");
    assert.equal(L.ausgabeName("bluez_output.1", "Kopfhörer", true), "verborgen");
    assert.equal(L.ausgabeName("alsa_output.pci-0000_c1_00.6.analog-stereo", "HD Audio", true), "Laptop");
    assert.equal(L.naechsteAusgabe(["b", "a", "c"], "a"), "b");
    assert.equal(L.naechsteAusgabe(["b", "a", "c"], "c"), "a");
    assert.equal(L.naechsteAusgabe(["b", "a"], "weg"), "a");
    assert.equal(L.naechsteAusgabe([], ""), "");
    assert.equal(L.lichtAnteil("179\n", "255\n", null), 70);
    assert.equal(L.lichtAnteil("", "255", 70), 70); // read in the middle of a write
    assert.equal(L.lichtAnteil("", "", 70), null);
});

const geraet = (id, name, mehr) => ({id, name, verbunden: false, gekoppelt: true, lauf: "", akku: null, fehler: false, ...mehr});
const netz = (name, staerke, mehr) => ({name, staerke, verbunden: false, bekannt: false, offen: false, lauf: "", fehler: false, ...mehr});
const vpn = (id, name, mehr) => ({id, name, verbunden: false, lauf: "", fehler: false, ...mehr});
const funk = {
    verborgen: false, kopiert: "", lan: "192.0.2.17", tailscale: "198.51.100.23",
    bluetooth: {an: true, gesperrt: false, sucht: false, geraete: [
        geraet("m", "Maus", {verbunden: true, akku: 80}), geraet("k", "Kopfhörer"), geraet("n", "Fernseher", {gekoppelt: false}), geraet("x", "", {gekoppelt: false})]},
    wlan: {an: true, gesperrt: false, netze: [
        netz("Nachbar", 0.2), netz("Zug", 0.9, {offen: true}), netz("Werkstatt", 0.4, {bekannt: true}), netz("Heimnetz", 0.8, {bekannt: true, verbunden: true}), netz("Garten", 0.7)]},
    vpn: [vpn("v2", "Labor"), vpn("v1", "Büro")]
};
const offen = (nr, d = funk, seite = 0) => L.bereiche(d, nr, seite).find(b => b.nr === nr);
// each line as "id | text | state | buttons"
const bild = b => b.zeilen.map(z => [z.id, z.text, z.zustand, z.knoepfe.map(k => k.wort).join(",")].join(" | "));
// presses keys with the lines following the state, as Menue.qml does
const drueck = (tasten, d = funk, z = L.menueStart()) => {
    const taten = [];
    for (const t of tasten.split(" ")) {
        const r = L.menueTaste(z, t, {...alles, bereiche: L.bereiche(d, z.offen, z.seite, z.tag)});
        z = r.z;
        if (r.tat)
            taten.push(r.tat.join(" "));
    }
    return {zeile: z.zeile, offen: z.offen, seite: z.seite, taten};
};

test("sections: closed, one line each with its state in words", () => {
    assert.deepEqual(L.bereiche(funk, 0, 0).map(b => [b.nr, b.titel, b.zustand, b.zeilen.length]),
        [[3, "Bluetooth", "Maus verbunden", 0], [4, "WLAN", "Heimnetz, gut", 0], [5, "VPN", "aus", 0]]);
    const zustand = d => L.bereiche({...funk, ...d}, 0, 0).map(b => b.zustand);
    assert.deepEqual(zustand({bluetooth: null, wlan: null, vpn: []}), ["kein Gerät", "kein Gerät", "keins eingerichtet"]);
    assert.deepEqual(zustand({bluetooth: {...funk.bluetooth, an: false}, wlan: {...funk.wlan, an: false}, vpn: [vpn("a", "Labor", {verbunden: true})]}), ["aus", "aus", "Labor an"]);
    assert.deepEqual(zustand({bluetooth: {...funk.bluetooth, gesperrt: true}, wlan: {...funk.wlan, netze: []}, vpn: [vpn("a", "A", {verbunden: true}), vpn("b", "B", {verbunden: true})]}),
        ["gesperrt", "nicht verbunden", "2 an"]);
    assert.deepEqual(zustand({bluetooth: {...funk.bluetooth, geraete: []}, wlan: {...funk.wlan, netze: [netz("Zug", 1, {lauf: "verbindet"})]}, vpn: [vpn("a", "Labor", {lauf: "trennt", verbunden: true})]}),
        ["an, nichts verbunden", "Zug verbindet …", "Labor trennt …"]);
    assert.equal(L.bereichNummer("wlan"), 4);
    assert.equal(L.bereichNummer("quatsch"), 0);
});

test("sections: what an open one shows", () => {
    assert.deepEqual(bild(offen(3)), ["b3:schalter | Bluetooth |  | an,aus", "b3:k | Kopfhörer | nicht verbunden | Verbinden",
        "b3:m | Maus | verbunden, Akku 80% | Trennen", "b3:mehr |  |  | Neues Gerät suchen,Mehr …"]);
    // while searching, new devices come after the known ones, and only those that say their name
    assert.deepEqual(bild(offen(3, {...funk, bluetooth: {...funk.bluetooth, sucht: true}})).slice(2),
        ["b3:m | Maus | verbunden, Akku 80% | Trennen", "b3:n | Fernseher | neu | Verbinden", "b3:mehr |  |  | Suche beenden,Mehr …"]);
    assert.deepEqual(bild(offen(3, {...funk, bluetooth: {...funk.bluetooth, an: false}})), ["b3:schalter | Bluetooth |  | an,aus", "b3:mehr |  |  | Mehr …"]);
    assert.deepEqual(bild(offen(4)), ["b4:schalter | WLAN |  | an,aus", "b4:netz:Heimnetz | Heimnetz | verbunden, gut | Trennen", "b4:netz:Werkstatt | Werkstatt | mittel | Verbinden",
        "b4:netz:Garten | Garten | gut, neu | Mehr …", "b4:netz:Zug | Zug | gut, offen | Verbinden", "b4:netz:Nachbar | Nachbar | schwach, neu | Mehr …",
        "b4:lan | 192.0.2.17 |  | LAN-IP kopieren", "b4:tailscale | 198.51.100.23 |  | Tailscale-IP kopieren", "b4:mehr |  |  | Mehr …"]);
    assert.deepEqual(bild(offen(4, {...funk, lan: "", kopiert: "tailscale", wlan: {...funk.wlan, an: false}})).slice(1, 3), ["b4:lan | keine LAN-IP |  | ", "b4:tailscale | kopiert |  | Tailscale-IP kopieren"]);
    assert.deepEqual(bild(offen(5)), ["b5:v1 | Büro |  | an,aus", "b5:v2 | Labor |  | an,aus"]);
    assert.deepEqual([0, 0.34, 0.35, 0.59, 0.6, 1].map(L.staerkeWort), ["schwach", "schwach", "mittel", "mittel", "gut", "gut"]);
    // names from outside stay in one line
    assert.equal(offen(4, {...funk, wlan: {...funk.wlan, netze: [netz("a\nb\u202ec", 1)]}}).zeilen[1].text, "a b c");
});

test("sections: a network named like one of the menu's own lines stays a network", () => {
    const eigene = ["lan", "mehr", "schalter", "tailscale", "weitere"];
    const d = {...funk, wlan: {...funk.wlan, netze: eigene.map(n => netz(n, 1, {bekannt: true}))}};
    const ids = offen(4, d).zeilen.map(z => z.id);
    assert.equal(new Set(ids).size, ids.length, ids.join(" "));
    eigene.forEach((n, i) => assert.deepEqual(drueck("4 runter " + "runter ".repeat(i + 1) + "enter", d).taten, ["wlanAn " + n]));
    assert.deepEqual(drueck("4 runter enter", d).taten, ["wlanSchalter false"]);
    assert.deepEqual(drueck("4 " + "runter ".repeat(7) + "enter runter enter runter enter", d).taten, ["kopieren lan", "kopieren tailscale", "befehl wlanMehr"]);
});

test("sections: running and failed attempts", () => {
    const mit = (g, w, v) => ({...funk, bluetooth: {...funk.bluetooth, geraete: [geraet("k", "Kopfhörer", g)]}, wlan: {...funk.wlan, netze: [netz("Zug", 1, w)]}, vpn: [vpn("v", "Labor", v)]});
    const laeuft = mit({lauf: "verbindet", fehler: true}, {lauf: "verbindet"}, {lauf: "verbindet"});
    assert.deepEqual([bild(offen(3, laeuft))[1], bild(offen(4, laeuft))[1], bild(offen(5, laeuft))[0]],
        ["b3:k | Kopfhörer | verbindet … | ", "b4:netz:Zug | Zug | verbindet … | ", "b5:v | Labor | verbindet … | an,aus"]);
    assert.deepEqual(drueck("3 runter enter enter", laeuft).taten, []); // a second Enter does not undo the first
    assert.deepEqual(drueck("5 runter enter", laeuft).taten, ["vpnAus v"]); // a VPN that hangs can be stopped
    const kaputt = mit({fehler: true}, {fehler: true, bekannt: true}, {fehler: true});
    for (const [nr, i] of [[3, 1], [4, 1], [5, 0]]) {
        const z = offen(nr, kaputt).zeilen[i];
        assert.deepEqual([z.zustand, z.fehler, z.punkt], ["klappt nicht", true, "dreieck"]);
    }
});

test("sections: long lists have at most 12 lines and turn pages", () => {
    const viele = n => Array.from({length: n}, (_, i) => String(i).padStart(2, "0"));
    const d = {...funk, bluetooth: {...funk.bluetooth, geraete: viele(14).map(i => geraet(i, i))}, wlan: {...funk.wlan, netze: viele(12).map(i => netz(i, 1))}, vpn: viele(12).map(i => vpn(i, i))};
    assert.deepEqual([3, 4, 5].map(nr => offen(nr, d).zeilen.length), [12, 12, 12]);
    assert.equal(offen(3, d).zeilen[10].knoepfe[0].wort, "5 weitere …");
    assert.equal(offen(4, d).zeilen[8].knoepfe[0].wort, "5 weitere …");
    assert.equal(offen(5, d).zeilen[11].text, "11"); // twelve just fit
    assert.deepEqual(bild(offen(3, d, 1)).slice(1, 7).map(z => z.slice(0, 5)), ["b3:09", "b3:10", "b3:11", "b3:12", "b3:13", "b3:we"]);
    assert.equal(offen(3, d, 1).zeilen[6].knoepfe[0].wort, "Von vorn …");
    assert.deepEqual(bild(offen(3, d, 2)), bild(offen(3, d)));
    const z = drueck("3 " + "runter ".repeat(10) + "enter", d);
    assert.deepEqual(z, {zeile: "b3:weitere", offen: 3, seite: 1, taten: []});
    assert.equal(drueck("4", d, {...L.menueStart(), ...z}).seite, 0);
});

test("sections: keys", () => {
    // the plan: headphones = 3, down, Enter
    assert.deepEqual(drueck("3 runter enter"), {zeile: "b3:k", offen: 3, seite: 0, taten: ["btAn k"]});
    assert.deepEqual(drueck("3 runter runter enter").taten, ["btAus m"]);
    assert.deepEqual(drueck("3 enter").taten, ["btSchalter false"]);
    assert.deepEqual(drueck("3 runter runter runter enter rechts enter").taten, ["btSuche true", "befehl bluetoothMehr"]);
    assert.deepEqual(drueck("4 runter runter enter runter enter runter enter runter enter").taten, ["wlanAus Heimnetz", "wlanAn Werkstatt", "befehl wlanMehr", "wlanAn Zug"]);
    // WLAN: the focus stays on the section's own line, Enter closes it; the switch is one line down
    assert.deepEqual(drueck("4"), {zeile: "b4", offen: 4, seite: 0, taten: []});
    assert.deepEqual(drueck("4 enter"), {zeile: "b4", offen: 0, seite: 0, taten: []});
    assert.deepEqual(drueck("4 runter enter").taten, ["wlanSchalter false"]);
    assert.deepEqual(drueck("4 " + "runter ".repeat(7) + "enter runter enter runter enter").taten, ["kopieren lan", "kopieren tailscale", "befehl wlanMehr"]);
    assert.deepEqual(drueck("5 enter").taten, []); // the head: a stray Enter switches no VPN
    assert.deepEqual(drueck("5 runter enter").taten, ["vpnAn v1"]);
    assert.deepEqual(drueck("5 runter an aus links rechts").taten, ["vpnAn v1"]); // it is off already
    // moving and opening never does anything
    assert.deepEqual(drueck("3 4 5 1 9 hoch hoch runter runter runter runter").taten, []);
    assert.equal(drueck("3 5").offen, 5);
    assert.deepEqual(drueck("5 1"), drueck("5"));
    // arrows and Enter: a second Enter closes; the next section opens and closes the first
    assert.deepEqual(drueck("runter runter runter enter"), {zeile: "b3", offen: 3, seite: 0, taten: []});
    assert.deepEqual(drueck("runter runter runter enter enter"), {zeile: "b3", offen: 0, seite: 0, taten: []});
    assert.deepEqual(drueck("runter runter runter runter enter"), {zeile: "b4", offen: 4, seite: 0, taten: []});
    assert.equal(drueck("runter ".repeat(6).trim()).zeile, "fuss");
    // the focused network is gone: the head has the focus, Enter only closes
    const weg = L.menueGehe({...L.menueStart(), offen: 4}, "b4:netz:gibtsnicht", 0);
    assert.equal(L.menueFokus(weg, {...alles, bereiche: L.bereiche(funk, 4, 0)}), "b4");
    assert.deepEqual(drueck("enter", funk, weg), {zeile: "b4", offen: 0, seite: 0, taten: []});
});

test("sections: stream mode shows no name and no address, but still acts", () => {
    const geheim = {...funk, verborgen: true, bluetooth: {...funk.bluetooth, sucht: true}, vpn: [vpn("v1", "Büro", {verbunden: true}), vpn("v2", "Labor")]};
    for (const nr of [0, 3, 4, 5]) {
        const sichtbar = JSON.stringify(L.bereiche(geheim, nr, 0).map(b => [b.titel, b.zustand, b.zeilen.map(z => [z.text, z.zustand, z.knoepfe.map(k => k.wort)])]));
        assert.doesNotMatch(sichtbar, /Maus|Kopfhörer|Fernseher|Heimnetz|Werkstatt|Zug|Garten|Nachbar|Büro|Labor|192|198/);
        assert.match(sichtbar, /Name verborgen · verbunden.*Name verborgen · gut.*Name verborgen · an/);
    }
    assert.deepEqual(drueck("4 " + "runter ".repeat(7) + "enter", geheim).taten, ["kopieren lan"]);
    assert.deepEqual(drueck("3 runter enter", geheim).taten, ["btAn k"]);
});

test("sections: the VPN list of nmcli", () => {
    assert.deepEqual(L.vpnLesen("u1:vpn:activated:Labor\nu2:802-11-wireless:activated:Heimnetz\nu3:wireguard::Büro\\: Wien\\\\1\nu4:vpn:activating:A\nu5:vpn:deactivating:B\n\n"), [
        {id: "u1", name: "Labor", zustand: "an"}, {id: "u3", name: "Büro: Wien\\1", zustand: "aus"},
        {id: "u4", name: "A", zustand: "verbindet"}, {id: "u5", name: "B", zustand: "trennt"}]);
    assert.deepEqual(L.vpnLesen(""), []);
});

// ── programs in the background, system ──
const prog = (id, mehr) => ({id, name: id, bild: "image://icon/" + id, nurMenue: false, hatMenue: true, ruft: false, ...mehr});
const eintrag = (nr, text, mehr) => ({nr, text, aktiv: true, an: null, mehr: false, ...mehr});
const mitProg = (mehr = {}, liste = [prog("versand"), prog("wolke", {nurMenue: true}), prog("alt", {hatMenue: false})]) => ({...funk, programme: {liste, offen: "", tiefe: 0, eintraege: [], ...mehr}});

test("programs: none, no section; one that comes later is there by itself", () => {
    assert.equal(offen(7), undefined);
    assert.equal(offen(7, mitProg({}, [])), undefined);
    assert.equal(drueck("7", mitProg({}, [])).offen, 0);
    assert.deepEqual([offen(7, mitProg()).titel, offen(7, mitProg()).zustand], ["Programme", "3 im Hintergrund"]);
    // the last one ends while its section is open: the focus goes to the top, nothing is stuck
    assert.equal(L.menueFokus({...L.menueStart(), zeile: "b7:p:x", offen: 7}, {...alles, bereiche: L.bereiche(funk, 7, 0)}), "ton");
});

test("programs: lines, buttons and the menu of one", () => {
    assert.deepEqual(bild(offen(7, mitProg())), ["b7:p:versand | versand |  | Menü,Öffnen", "b7:p:wolke | wolke |  | Menü", "b7:p:alt | alt |  | Öffnen"]);
    assert.ok(offen(7, mitProg()).zeilen.every(z => z.ganz && z.bild === "image://icon/" + z.text));
    const ruft = offen(7, mitProg({}, [prog("a", {ruft: true})])).zeilen[0];
    assert.deepEqual([ruft.punkt, ruft.bild], ["dreieck", ""]);
    const d = mitProg({offen: "versand", tiefe: 1, eintraege: [eintrag(0, "Sichtbar", {an: true}), eintrag(2, "Aus", {an: false}), eintrag(3, "Grau", {aktiv: false}), eintrag(4, "Ordner", {mehr: true})]});
    assert.deepEqual(bild(offen(7, d)).slice(1, 6), ["b7:zurueck |  |  | Zurück", "b7:m:0:Sichtbar | Sichtbar |  | Wählen", "b7:m:2:Aus | Aus |  | Wählen", "b7:m:3:Grau | Grau |  | ", "b7:m:4:Ordner | Ordner |  | Mehr …"]);
    assert.deepEqual(offen(7, d).zeilen.slice(2, 5).map(z => [z.punkt, z.unter]), [["punkt", true], ["ring", true], ["", true]]);
    assert.deepEqual(drueck("7 runter enter rechts enter", mitProg()).taten, ["programmMenue versand", "programm versand"]);
    assert.deepEqual(drueck("7 enter", mitProg()).taten, []);
    assert.deepEqual(L.menueKlick({...L.menueStart(), offen: 7}, "b7:m:0:Sichtbar", 0, {...alles, bereiche: L.bereiche(d, 7, 0)}).tat, ["programmEintrag", {nr: 0, text: "Sichtbar"}]);
    assert.equal(offen(7, mitProg({}, Array.from({length: 20}, (_, i) => prog("p" + i)))).zeilen.length, 12);
    // a long menu on its second page: what opens from there starts on the first
    const lang = mitProg({offen: "versand", eintraege: Array.from({length: 15}, (_, i) => eintrag(i, "e" + i, {mehr: true}))});
    assert.deepEqual(["runter enter", "runter runter enter"].map(t => drueck(t, lang, {...L.menueStart(), zeile: "b7", offen: 7, seite: 1}).seite), [0, 0]);
    assert.equal(drueck("7 " + "runter ".repeat(12) + "enter", lang).seite, 1);
    // names come from outside
    assert.equal(offen(7, mitProg({}, [prog("a", {name: "x\u202ey\nz"})])).zeilen[0].text, "x y z");
    assert.equal(offen(7, mitProg({}, [prog("a", {name: ""})])).zeilen[0].text, "ohne Namen");
    assert.deepEqual(L.programmSchluessel(["a", "b", "a", "a"]), ["a", "b", "a'", "a''"]);
});

test("programs: stream mode shows no name and no icon, but still acts", () => {
    const d = {...mitProg({offen: "versand", eintraege: [eintrag(0, "Sichtbar")]}), verborgen: true};
    assert.doesNotMatch(JSON.stringify(offen(7, d).zeilen.map(z => [z.text, z.bild, z.zustand, z.knoepfe.map(k => k.wort)])), /versand|wolke|alt|Sichtbar|image/);
    assert.deepEqual(drueck("7 runter enter", d).taten, ["programmMenue versand"]);
});

const sys = {cpu: 12, ram: 41, hitze: 54, platte: 41, dns: "ok", fehler: 0, tempo: {rein: 1.2e6, raus: 30000}, container: ["wiki", "ablage"], protokoll: 3, profil: "normal", profile: ["sparen", "normal", "leistung"]};

test("system: what the bar at the bottom showed", () => {
    const s = (mehr, d) => offen(8, {...funk, system: {...sys, ...mehr}, ...d});
    assert.deepEqual(bild(s()), ["b8:strom | Strom | Normal | Sparen,Normal,Leistung", "b8:last | Last | CPU 12% · RAM 41% | ", "b8:netz | Netz | ↓ 1,2 MB/s · ↑ 30 kB/s | ",
        "b8:hitze | Temperatur | 54° | ", "b8:platte | Platte | 41% voll | ", "b8:container | Container | 2: wiki, ablage | ", "b8:fehler | Fehler in 15 min | 3 | Zeigen", "b8:dns | DNS-Filter | an | "]);
    assert.deepEqual([s().zustand, s({fehler: 2}).zustand, s({fehler: null, hitze: null}).zustand], ["alles ruhig · 54°", "2 Fehler · 54°", "Dienste unklar"]);
    // nothing read yet
    assert.deepEqual(bild(s({cpu: null, ram: null, hitze: null, dns: "", tempo: null, container: null, protokoll: null, profile: ["sparen", "normal"]})).map(z => z.split(" | ")[2]),
        ["Normal", "CPU – · RAM –", "misst …", "–", "41% voll", "liest …", "?"]);
    assert.deepEqual([s({container: []}), s({protokoll: 0})].map((b, i) => b.zeilen[5 + i].zustand), ["keine", "keine"]);
    assert.equal(s({}, {verborgen: true}).zeilen[5].zustand, "2 laufen");
    assert.deepEqual(drueck("8 runter rechts rechts enter", {...funk, system: sys}).taten, ["profil leistung"]);
    // what the battery's tooltip said
    const akku = a => s({akku: a}).zeilen.at(-1);
    assert.deepEqual(bild({zeilen: [akku({prozent: 78, laedt: false, rest: 11400, watt: 8.24})]}), ["b8:akku | Akku | 78% · noch 3 h 10 min · 8,2 W | "]);
    assert.equal(akku({prozent: 60, laedt: true, rest: 2400, watt: 45}).zustand, "60% · voll in 40 min · 45,0 W");
    assert.equal(akku({prozent: 100, laedt: false, rest: 0, watt: 0}).zustand, "100%");
    assert.equal(akku(null).id, "b8:dns");
    assert.equal(offen(8), undefined);
});

// ── notifications ──
const um = (h, m) => new Date(2026, 11, 24, h, m).getTime();
const post = (id, mehr = {}, zeit = um(14, id)) => L.meldung({id, programm: "Mail", titel: "Titel " + id, text: "Text " + id, dringlichkeit: 1, aktionen: [], ...mehr}, zeit);
const verlauf = (...m) => m.reduce(L.meldungRein, []);
const mitMeldungen = (liste, mehr = {}) => ({...funk, meldungen: {liste, ruhe: false, jetzt: new Date(2026, 11, 24, 15, 0)}, ...mehr});
const ids = f => f.zeilen.map(z => z.id);

test("notifications: newest first, unread count, reading", () => {
    let l = verlauf(post(1), post(2), post(3));
    assert.deepEqual(l.map(m => m.id), [3, 2, 1]);
    assert.equal(L.meldungenNeu(l), 3);
    l = L.meldungZu(l, 2, false); // timed out: nobody has read it
    assert.equal(L.meldungenNeu(l), 3);
    l = L.meldungZu(l, 3, true); // clicked away
    assert.equal(L.meldungenNeu(l), 2);
    const mitKnopf = verlauf(post(1, {aktionen: [{id: "i".repeat(1e6), wort: "Ja"}]}));
    assert.equal(mitKnopf[0].aktionen[0].id.length, 1e6); // the id goes back to the sender as it came
    assert.deepEqual(L.meldungZu(mitKnopf, 1, false)[0].aktionen, []); // closed: nobody can press it, so nothing stays
    assert.deepEqual(ids(L.meldungsFenster(l, false, false)), [1]);
    assert.equal(l.length, 3);
    l = L.meldungenGelesen(l);
    assert.equal(L.meldungenNeu(l), 0);
    assert.equal(L.meldungenGelesen(l), l); // the same list: nothing to redraw
    assert.deepEqual(ids(L.meldungsFenster(l, false, false)), [1]); // read, but still open
    // a replaced one is news again, once, on top
    l = verlauf(post(1), post(2), post(1, {titel: "anders"}));
    assert.deepEqual(l.map(m => [m.id, m.titel]), [[1, "anders"], [2, "Titel 2"]]);
});

test("notifications: the history has an end, an open urgent one goes last", () => {
    const viele = Array.from({length: 60}, (_, i) => post(i + 1, {}, um(14, 0)));
    const l = verlauf(post(100, {dringlichkeit: 2}), ...viele);
    assert.equal(l.length, 50);
    assert.equal(l[0].id, 60);
    assert.equal(l.at(-1).id, 100);
    assert.equal(verlauf(...viele.map((m, i) => ({...m, dringend: true}))).length, 50);
    assert.equal(verlauf(...viele.map((m, i) => ({...m, dringend: true})))[0].id, 60);
});

test("notifications: how long a popup stays", () => {
    assert.deepEqual([[1, -1], [0, -1], [2, -1], [1, 2000], [0, 9000], [2, 2000], [1, 0]].map(([d, w]) => L.meldungDauer(d, w)),
        [10000, 5000, 0, 2000, 9000, 0, 0]);
    assert.equal(L.meldungDauer(1, 2147483647), 86400000);
});

test("notifications: few popups, urgent ones first, the rest as a number", () => {
    const l = verlauf(post(1, {dringlichkeit: 2}), post(2), post(3), post(4), post(5), post(6, {dringlichkeit: 0}));
    const f = L.meldungsFenster(l, false, false);
    assert.deepEqual([ids(f), f.mehr], [[1, 6, 5], 3]);
    assert.deepEqual(f.zeilen.map(z => [z.dringend, z.leise]), [[true, false], [false, true], [false, false]]);
    assert.deepEqual(L.meldungsFenster([], false, false), {zeilen: [], mehr: 0});
});

test("notifications: do not disturb holds back all but urgent ones, the history has them", () => {
    const l = verlauf(post(1), post(2, {dringlichkeit: 2}), post(3, {dringlichkeit: 0}));
    assert.deepEqual(ids(L.meldungsFenster(l, true, false)), [2]);
    assert.equal(L.meldungsFenster(l, true, false).mehr, 0);
    assert.equal(offen(2, mitMeldungen(l)).zeilen.length, 5);
    assert.equal(L.meldungenNeu(l), 3);
});

test("notifications: stream mode shows no word of the sender, not even the name it gives itself", () => {
    const l = verlauf(post(1, {programm: "Geheim", titel: "Geheim", text: "Geheim", aktionen: [{id: "Geheim", wort: "Geheim"}]}), post(2, {titel: "", text: "Geheim", dringlichkeit: 2}));
    const f = L.meldungsFenster(l, false, true);
    assert.deepEqual(f.zeilen.map(z => [z.programm, z.titel, z.text, z.aktionen]), [["Meldung", "verborgen", "", []], ["Meldung", "verborgen", "", []]]);
    for (const nr of [0, 2]) {
        const b = L.bereiche(mitMeldungen(l, {verborgen: true}), nr, 0);
        assert.doesNotMatch(JSON.stringify(b), /Geheim/);
        assert.match(JSON.stringify(L.bereiche(mitMeldungen(l), 2, 0)), /Geheim/);
    }
    assert.deepEqual(offen(2, mitMeldungen(l, {verborgen: true})).zeilen.slice(1, 3).map(z => [z.text, z.zustand]), [["Meldung", "dringend, neu, 14:02"], ["Meldung", "neu, 14:01"]]);
});

test("notifications: odd input", () => {
    const leer = post(1, {programm: "", titel: "", text: " \n\t\n"});
    assert.deepEqual([leer.programm, leer.titel, leer.text], ["Programm", "", ""]);
    assert.equal(L.meldungsFenster([leer], false, false).zeilen[0].titel, "ohne Text");
    assert.equal(offen(2, mitMeldungen([leer])).zeilen[1].text, "Programm: ohne Text");
    const nurText = post(1, {titel: "", text: "eins\nzwei"});
    assert.equal(L.meldungsFenster([nurText], false, false).zeilen[0].titel, "");
    assert.equal(offen(2, mitMeldungen([nurText])).zeilen[1].text, "Mail: eins");
    const lang = post(1, {programm: "p".repeat(1e6), titel: "x".repeat(1e6), text: "y\n".repeat(1e6), aktionen: Array.from({length: 9}, (_, i) => ({id: "a" + i, wort: "w".repeat(99)}))});
    assert.ok(lang.programm.length <= 30 && lang.titel.length <= 200 && lang.text.length <= 600);
    assert.equal(lang.aktionen.length, 3);
    assert.ok(lang.aktionen.every(a => a.wort.length <= 20));
    // markup stays the text it is; nothing is interpreted, removed or loaded
    const html = '<b>fett</b> <img src="file:///etc/passwd"> <a href="https://example.com">x</a> &amp;';
    assert.equal(post(1, {text: html}).text, html);
    assert.equal(post(1, {titel: "$(id) `id` ; id"}).titel, "$(id) `id` ; id");
    assert.equal(post(1, {titel: "a\nb\u202ec\u0007"}).titel, "a b c");
    assert.equal(post(1, {text: "a\r\n\n\nb\u2028c"}).text, "a\nb c");
    assert.equal(L.fremdText("ab😀cd", 4), "ab…"); // no half emoji
    // "default" is the click on the popup itself, not a button, and takes no place from the three
    const alle = ["a", "default", "b", "c", "d"].map(id => ({id, wort: id === "b" ? "" : id}));
    assert.deepEqual(post(1, {aktionen: alle}).aktionen, [{id: "a", wort: "a"}, {id: "b", wort: "Öffnen"}, {id: "c", wort: "c"}]);
    assert.equal(post(1, {dringlichkeit: 7}).dringend, false);
});

test("notifications: the section in the menu", () => {
    const alt = {...post(9, {titel: "Alt"}, new Date(2026, 11, 23, 9, 5).getTime()), neu: false};
    const l = [post(3, {dringlichkeit: 2}), post(2), alt];
    assert.deepEqual(L.bereiche(mitMeldungen(l), 0, 0).map(b => [b.nr, b.zustand])[0], [2, "2 neu"]);
    assert.equal(L.bereiche(mitMeldungen([alt]), 0, 0)[0].zustand, "keine");
    assert.deepEqual(bild(offen(2, mitMeldungen(l))), ["b2:schalter | Nicht stören |  | an,aus", "b2:3 | Mail: Titel 3 | dringend, neu, 14:03 | ",
        "b2:2 | Mail: Titel 2 | neu, 14:02 | ", "b2:9 | Mail: Alt | 23.12. 09:05 | ", "b2:weg |  |  | Alle weg"]);
    assert.deepEqual(offen(2, mitMeldungen(l)).zeilen.map(z => z.punkt), ["", "dreieck", "punkt", "ring", ""]);
    assert.deepEqual(bild(offen(2, mitMeldungen([]))), ["b2:schalter | Nicht stören |  | an,aus"]);
    const viele = mitMeldungen(verlauf(...Array.from({length: 14}, (_, i) => post(i + 1))));
    assert.equal(offen(2, viele).zeilen.length, 12);
    assert.equal(offen(2, viele).zeilen[10].knoepfe[0].wort, "5 weitere …");
    assert.equal(offen(2, viele, 1).zeilen[1].id, "b2:5");
    assert.equal(L.bereichNummer("meldungen"), 2);
});

test("notifications: keys in the section", () => {
    const d = mitMeldungen([post(2), post(1)]);
    assert.deepEqual(drueck("2", d), {zeile: "b2", offen: 2, seite: 0, taten: []});
    assert.equal(drueck("2 enter", d).offen, 0);
    assert.deepEqual(drueck("2 runter enter", d).taten, ["ruhe true"]);
    assert.deepEqual(drueck("2 runter enter", mitMeldungen([], {meldungen: {...d.meldungen, ruhe: true}})).taten, ["ruhe false"]);
    assert.deepEqual(drueck("2 runter runter enter runter enter", d).taten, []); // a line of the history does nothing
    assert.deepEqual(drueck("2 runter runter runter runter enter", d).taten, ["meldungenWeg"]);
    assert.equal(drueck("runter runter runter enter", d).offen, 2);
    assert.equal(drueck("2 3", d).offen, 3);
    // mako shows them: no section, and its number does nothing
    assert.equal(drueck("2").offen, 0);
    assert.deepEqual(L.bereiche(funk, 0, 0).map(b => b.nr), [3, 4, 5]);
});

test("notifications: the buttons of the bar", () => {
    assert.equal(text(finde({meldungen: 3}, "meldung")), "Meldung 3");
    assert.deepEqual(finde({meldungen: 3}, "meldung").klick, ["menue", "meldungen"]);
    assert.equal(finde({meldungen: 0}, "meldung"), undefined);
    assert.equal(text(finde({ruhe: true}, "ruhe")), "Nicht stören");
    assert.deepEqual(finde({ruhe: true}, "ruhe").klick, ["befehl", "ruheAus"]);
    assert.equal(finde({ruhe: false}, "ruhe"), undefined);
});

// ── sessions ──
const jetzt = new Date(2026, 11, 24, 15, 0);
const vor = min => jetzt.getTime() / 1000 - min * 60;
const reihe = (name, zustand, min, mehr = {}) => sitzung(name, zustand, min === null ? null : vor(min), {auftrag: "", schritt: "", frage: "", ...mehr});
const sechs = [ // as arbeit sorts them: by state and name
    reihe("wiki", "fragt", 2, {frage: "Blau oder rot?", schritt: "liest"}), reihe("HEAD", "wartet", 300), reihe("garten", "wartet", 4, {schritt: "Test grün"}),
    reihe("laden/kasse", "wartet", 90, {auftrag: "Bau die Kasse"}), reihe("alt", "fertig", 60 * 50), reihe("bau", "arbeitet", 0, {schritt: "baut"}), reihe("labor", "zu", null, {wild: true, tmux: ""})];
const mitSitzungen = (sitzungen, mehr = {}) => ({...funk, sitzungen, jetzt, ...mehr});
const ziele = b => b.zeilen.map(z => z.nummer + " " + z.text);

test("sessions: HEAD on top, then asks, waits, works, idle, the longest first, each with sign, word and time", () => {
    const b = offen(1, mitSitzungen(sechs));
    assert.deepEqual([b.titel, b.zustand], ["Sitzungen", "1 fragt, 2 warten"]); // a waiting HEAD does not count
    assert.deepEqual(b.zeilen.map(z => [z.nummer, z.punkt, z.text, z.zustand, z.unten]), [
        ["0", "ring", "HEAD", "wartet seit 5 h", ""],
        ["1", "frage", "wiki", "fragt seit 2 min", "Blau oder rot?"],
        ["2", "dreieck", "laden/kasse", "wartet seit 1 h", "Bau die Kasse"],
        ["3", "dreieck", "garten", "wartet seit 4 min", "Test grün"],
        ["4", "punkt", "bau", "arbeitet gerade", "baut"],
        ["5", "ring", "alt", "fertig seit 2 T", ""],
        ["6", "ring", "labor", "zu", "ohne arbeit"]]);
    assert.equal(offen(1, mitSitzungen([reihe("HEAD", "fragt", 1)])).zeilen[0].punkt, "frage");
    // an answered question that is still in the data is not shown
    assert.equal(offen(1, mitSitzungen([reihe("a", "arbeitet", 1, {frage: "alt", schritt: "neu"})])).zeilen[1].unten, "neu");
    // when it closes by itself comes first: the end of a long line is cut off
    assert.equal(offen(1, mitSitzungen([reihe("a", "fertig", 9, {auftrag: "Bau", schliesst: "schließt in 6 min"})])).zeilen[1].unten, "schließt in 6 min · Bau");
    assert.equal(offen(1, mitSitzungen([reihe("a", "fertig", 9, {schliesst: "schließt in 6 min"})])).zeilen[1].unten, "schließt in 6 min");
    assert.equal(L.bereiche(mitSitzungen(sechs), 0, 0)[0].nr, 1);
    assert.equal(L.bereichNummer("sitzungen"), 1);
});

test("sessions: the closed line", () => {
    const wort = (...s) => L.bereiche(mitSitzungen(s), 0, 0)[0].zustand;
    assert.equal(wort(), "keine wartet");
    assert.equal(wort(reihe("HEAD", "wartet", 1), reihe("a", "arbeitet", 1), reihe("b", "fertig", 1)), "keine wartet");
    assert.equal(wort(reihe("a", "wartet", 1)), "1 wartet");
    assert.equal(wort(reihe("a", "fragt", 1), reihe("HEAD", "fragt", 1)), "2 fragen");
    assert.equal(L.bereiche(mitSitzungen(null), 0, 0)[0].zustand, "noch nicht gelesen");
});

test("sessions: without any, HEAD can still be started", () => {
    const b = offen(1, mitSitzungen([]));
    assert.deepEqual(b.zeilen.map(z => [z.nummer, z.text, z.zustand, z.unten]), [["0", "HEAD", "zu", "startet, wenn du hingehst"]]);
    const taten = s => L.menueTaste(L.menueBei(1, {...alles, bereiche: L.bereiche(mitSitzungen(s), 0, 0)}), "0", {...alles, bereiche: L.bereiche(mitSitzungen(s), 1, 0)}).tat;
    assert.deepEqual(taten([]), ["befehl", "head"]);
    assert.deepEqual(taten([reihe("HEAD", "zu", 5)]), ["befehl", "head"]); // Claude was closed: hin would show an empty shell
    assert.deepEqual(taten([reihe("HEAD", "arbeitet", 5)]), ["befehl", "head"]); // it can end between the last reading and the key
    assert.deepEqual(taten(null), ["befehl", "head"]); // never read
    assert.deepEqual(drueck("enter", mitSitzungen(null), L.menueBei(1, {...alles, bereiche: L.bereiche(mitSitzungen(null), 0, 0)})).taten, ["befehl head"]);
    assert.deepEqual(offen(1, mitSitzungen(null)).zeilen.map(z => [z.text, z.zustand, z.unten]), [["HEAD", "", ""]]); // nothing is claimed before the answer
});

test("sessions: digits jump while the list has the focus, elsewhere they open sections", () => {
    const d = mitSitzungen(sechs);
    const auf = L.menueBei(1, {...alles, bereiche: L.bereiche(d, 0, 0)}); // Super+C
    assert.deepEqual([auf.zeile, auf.offen], ["b1:head", 1]);
    const drin = tasten => drueck(tasten, d, auf);
    assert.deepEqual(drin("0").taten, ["befehl head"]);
    assert.deepEqual(drin("enter").taten, ["befehl head"]);
    assert.deepEqual(["1", "2", "6"].map(n => drin(n).taten[0]), ["hin wiki", "hin laden/kasse", "hin s-labor"]); // one that arbeit did not start: by its sid
    assert.deepEqual(drin("7"), {zeile: "b1:head", offen: 1, seite: 0, taten: []}); // no such line: no other section opens
    assert.deepEqual(drin("runter runter enter").taten, ["hin laden/kasse"]);
    assert.deepEqual(drin("links rechts runter hoch hoch").taten, []);
    // on the section's own line and everywhere else a digit opens a section
    assert.deepEqual(drin("hoch 3"), {zeile: "b3:schalter", offen: 3, seite: 0, taten: []});
    assert.deepEqual(drueck("1", d), {zeile: "b1", offen: 1, seite: 0, taten: []});
    assert.deepEqual(drueck("1 4", d).offen, 4);
    assert.deepEqual(drueck("1 runter 4", d).taten, ["hin bau"]);
    assert.equal(drueck("1 enter", d).offen, 0);
    assert.deepEqual(drueck("0 runter 0 3 0", d), {zeile: "b3:schalter", offen: 3, seite: 0, taten: []});
    assert.match(L.menueHinweis("b1:head"), /0 HEAD · 1–9 Sitzung/);
    for (const z of ["b1", "ton", "b3:schalter", "fuss"])
        assert.match(L.menueHinweis(z), /Zahl öffnet/);
    // the other sections open as before
    assert.equal(L.menueBei(3, {...alles, bereiche: L.bereiche(d, 0, 0)}).zeile, "b3:schalter");
    assert.equal(L.menueBei(2, {...alles, bereiche: L.bereiche(d, 0, 0)}).offen, 0); // mako shows the notifications
    // a click is the same as Enter
    assert.deepEqual(L.menueKlick(auf, "b1:s:garten", 0, {...alles, bereiche: L.bereiche(d, 1, 0)}).tat, ["hin", "garten"]);
});

test("sessions: a long list has nine lines below HEAD and turns pages, HEAD and the digits stay", () => {
    const viele = n => [reihe("HEAD", "arbeitet", 1)].concat(Array.from({length: n}, (_, i) => reihe("s" + String(i).padStart(2, "0"), "wartet", 99 - i)));
    assert.deepEqual(ziele(offen(1, mitSitzungen(viele(9)))).at(-1), "9 s08");
    const b = offen(1, mitSitzungen(viele(13)));
    assert.deepEqual([b.zeilen.length, b.zeilen[8].nummer, b.zeilen[9].nummer, b.zeilen[9].knoepfe[0].wort], [10, "8", "", "5 weitere …"]);
    assert.deepEqual(ziele(offen(1, mitSitzungen(viele(13)), 1)), ["0 HEAD", "1 s08", "2 s09", "3 s10", "4 s11", "5 s12", " "]);
    assert.deepEqual(drueck("1 " + "runter ".repeat(10) + "enter 1", mitSitzungen(viele(13))), {zeile: "b1:s:s08", offen: 1, seite: 1, taten: ["hin s08"]});
    assert.deepEqual(drueck("1 runter 9", mitSitzungen(viele(13))).taten, []);
});

test("sessions: one that arbeit did not start says so, equal names get their folder", () => {
    const wild = (name, ordner, mehr) => reihe(name, "arbeitet", 1, {wild: true, tmux: "", sid: "s-" + ordner, ordner, ...mehr});
    const z = (s, mehr) => offen(1, mitSitzungen(s, mehr)).zeilen.slice(1).map(x => [x.text, x.unten]);
    assert.deepEqual(z([wild("wiki", "/home/x/src/wiki", {schritt: "liest"})]), [["wiki", "ohne arbeit · liest"]]);
    const drei = [reihe("wiki", "wartet", 1, {ordner: "", schritt: "baut"}), wild("wiki", "/home/x/src/wiki"), wild("wiki", "/tmp/a\nb/wiki", {seit: vor(0)}), wild("bau", "/bau")];
    assert.deepEqual(z(drei).sort(), [["bau", "ohne arbeit"], ["wiki (a b)", "ohne arbeit"], ["wiki (src)", "ohne arbeit"], ["wiki", "baut"]]);
    assert.deepEqual(z([wild("tmp", "/tmp"), reihe("tmp", "zu", 1)]).map(x => x[0]).sort(), ["tmp", "tmp (/)"]);
    assert.ok(z(drei, {verborgen: true}).every(x => x[0] === "Sitzung" && x[1] === ""));
    assert.deepEqual(z([wild("a", undefined), wild("a", undefined)]).map(x => x[0]), ["a", "a"]); // an older arbeit
});

test("sessions: an open list keeps its order, only words and states change", () => {
    const r = L.sitzungsReihe([], sechs);
    const b = (s, reihe = r) => offen(1, mitSitzungen(s, {reihe}));
    const kurz = z => [z.nummer, z.text, z.zustand, z.knoepfe.map(k => k.tat[1]).join()].join("|");
    const neu = (name, mehr) => sechs.map(s => s.name === name ? {...s, ...mehr} : s);
    assert.deepEqual(ziele(b(sechs)), ziele(offen(1, mitSitzungen(sechs)))); // opens as before
    // garten asks now and would be second
    const fragt = neu("garten", {zustand: "fragt", seit: vor(9), frage: "Und?"});
    assert.deepEqual(ziele(b(fragt)), ziele(b(sechs)));
    assert.deepEqual([b(fragt).zeilen[3].zustand, b(fragt).zeilen[3].unten], ["fragt seit 9 min", "Und?"]);
    assert.equal(ziele(offen(1, mitSitzungen(fragt)))[1], "1 garten"); // the next menu sorts again
    // laden/kasse ends: its digit does nothing, nobody moves up; a new one comes last, however urgent
    const ohne = sechs.filter(s => s.name !== "laden/kasse").concat(reihe("neu", "fragt", 99));
    const r2 = L.sitzungsReihe(r, ohne);
    assert.deepEqual(b(ohne).zeilen.map(kurz), b(ohne, r2).zeilen.map(kurz)); // the order needs no second step
    assert.deepEqual(b(ohne).zeilen.map(kurz).slice(1), ["1|wiki|fragt seit 2 min|wiki", "2|beendet||", "3|garten|wartet seit 4 min|garten", "4|bau|arbeitet gerade|bau",
        "5|alt|fertig seit 2 T|alt", "6|labor|zu|s-labor", "7|neu|fragt seit 1 h|neu"]);
    assert.equal(b(ohne).zustand, "2 fragen, 1 wartet");
    const drin = (tasten, s, reihe) => drueck(tasten, mitSitzungen(s, {reihe}), L.menueBei(1, {...alles, bereiche: L.bereiche(mitSitzungen(s, {reihe}), 0, 0)}));
    assert.deepEqual(["2", "3", "7", "runter runter enter"].map(t => drin(t, ohne, r).taten), [[], ["hin garten"], ["hin neu"], []]);
    // the place stays empty while others come, and is taken again only by the same session
    const r3 = L.sitzungsReihe(r2, ohne.concat(reihe("neu2", "fragt", 99)));
    assert.deepEqual(ziele(b(ohne, r3)).slice(-2), ["7 neu", "8 beendet"]);
    assert.deepEqual(ziele(b(sechs, r3))[2], "2 laden/kasse");
    assert.equal(L.sitzungsReihe(r, sechs.slice().reverse()).map(e => e.id).join(), r.map(e => e.id).join());
});

test("sessions: a session keeps its place with a new name or a new conversation", () => {
    const [a, c] = [reihe("a", "wartet", 9), reihe("c", "wartet", 5)];
    const nach = (reihe0, ...s) => offen(1, mitSitzungen(s, {reihe: L.sitzungsReihe(reihe0, s)}));
    const r = L.sitzungsReihe([], [a, c]);
    const umbenannt = {...a, name: "a/thema"};
    assert.deepEqual(ziele(nach(r, c, umbenannt)), ["0 HEAD", "1 a/thema", "2 c"]);
    assert.deepEqual(ziele(nach(r, c, {...a, sid: "s-neu"})), ["0 HEAD", "1 a", "2 c"]); // /clear
    assert.deepEqual(ziele(nach(L.sitzungsReihe([], [{...a, sid: ""}, c]), a, c)), ["0 HEAD", "1 a", "2 c"]); // its first prompt
    // the old name goes to another session: a line of its own, with an id of its own
    const b = nach(L.sitzungsReihe(r, [umbenannt, c]), {...a, sid: "s-zweite"}, umbenannt, c);
    assert.deepEqual(ziele(b), ["0 HEAD", "1 a/thema", "2 c", "3 a"]);
    assert.equal(new Set(b.zeilen.map(z => z.id)).size, 4);
    assert.deepEqual(L.sitzungsReihe([], null), []);
    // stream mode: nothing about the one that is gone
    assert.deepEqual(offen(1, mitSitzungen([c], {reihe: r, verborgen: true})).zeilen.map(z => z.text), ["Sitzung", "beendet", "Sitzung"]);
});

test("sessions: odd names and texts stay one short line of text and reach arbeit as they are", () => {
    for (const name of ['we"ird \'x\'', "$(id) `id`; rm -rf ~", "--ja", "<b>fett</b>", "a b"]) {
        const b = offen(1, mitSitzungen([reihe(name, "fragt", 1, {frage: name})]));
        assert.deepEqual([b.zeilen[1].text, b.zeilen[1].unten, b.zeilen[1].knoepfe[0].tat], [name, name, ["hin", name]]);
    }
    const z = offen(1, mitSitzungen([reihe("a\nb\u202ec" + "x".repeat(1e5), "fragt", 1, {frage: "eins\nzwei\u0007" + "y".repeat(1e6)})])).zeilen[1];
    assert.match(z.text, /^a b cx+…$/);
    assert.match(z.unten, /^eins zwei y+…$/);
    assert.ok(z.text.length <= 80 && z.unten.length <= 200);
    // names like the menu's own lines, and one name twice
    const gleich = offen(1, mitSitzungen([reihe("head", "wartet", 3), reihe("weitere", "wartet", 2), reihe("x", "zu", null, {wild: true, tmux: "", sid: "head"}), reihe("HEAD", "zu", 1)]));
    assert.equal(new Set(gleich.zeilen.map(x => x.id)).size, 4);
    assert.equal(offen(1, mitSitzungen([reihe("", "zu", 1)])).zeilen[1].text, "ohne Namen");
});

test("sessions: stream mode shows no name, no step and no question, but still jumps", () => {
    const d = mitSitzungen(sechs.map(s => ({...s, schritt: "Geheim", auftrag: "Geheim", frage: "Geheim"})), {verborgen: true});
    const b = offen(1, d);
    assert.equal(b.zustand, "1 fragt, 2 warten");
    assert.ok(b.zeilen.every(z => z.text === "Sitzung" && z.unten === ""));
    assert.deepEqual(b.zeilen.slice(0, 2).map(z => z.zustand), ["wartet seit 5 h", "fragt seit 2 min"]);
    assert.doesNotMatch(JSON.stringify(b.zeilen.map(({id, knoepfe, zu, ...sichtbar}) => ({...sichtbar, frage: zu && zu.frage}))), /Geheim|HEAD|wiki|garten|laden|labor/);
    assert.deepEqual(drueck("1 runter 1", d).taten, ["hin wiki"]);
    assert.equal(offen(1, mitSitzungen([], {verborgen: true})).zeilen[0].unten, "");
});

test("sessions: Delete asks in the row, only a yes closes, and only what arbeit can close", () => {
    const d = mitSitzungen(sechs);
    const da = {...alles, bereiche: L.bereiche(d, 1, 0)};
    const auf = L.menueBei(1, {...alles, bereiche: L.bereiche(d, 0, 0)});
    const drin = tasten => drueck(tasten, d, auf).taten;
    const frage = (id, z = auf) => L.menueTaste(L.menueGehe(z, id, 0), "entf", da);
    assert.deepEqual(drin("runter entf rechts enter"), ["zu wiki"]);
    assert.deepEqual(drin("entf rechts enter"), ["zu HEAD"]);
    assert.deepEqual(drin("runter entf"), []);
    assert.deepEqual(drin("runter entf enter"), []); // "Nein" has the focus
    assert.deepEqual(drin("runter entf entf enter"), []);
    assert.deepEqual(drin("runter entf enter enter"), ["hin wiki"]); // the question is gone
    assert.deepEqual(drin("runter entf rechts runter enter"), ["hin laden/kasse"]); // another row takes it back
    assert.deepEqual(drin("runter entf rechts 2"), ["hin laden/kasse"]);
    // the words of the row
    const k = (id, b = da.bereiche) => L.menueKnoepfe(id, "zu", 1, b).map(x => x.wort);
    assert.deepEqual(k("b1:s:wiki"), ["Nein", "Ja"]);
    const worte = da.bereiche[0].zeilen.find(z => z.id === "b1:s:bau").zu;
    assert.deepEqual(worte, {name: "bau", frage: "Arbeitet gerade. Trotzdem schließen?"});
    assert.equal(da.bereiche[0].zeilen.find(z => z.id === "b1:s:wiki").zu.frage, "Sitzung schließen?");
    // not from arbeit, no HEAD there, already ended, the row that turns the page, other sections
    assert.equal(frage("b1:w:s-labor").z.frage, "");
    for (const s of [[], null])
        assert.deepEqual(drueck("entf rechts enter", mitSitzungen(s), auf).taten, ["befehl head"]); // no question: Enter as always
    const r = L.sitzungsReihe([], sechs), ohne = sechs.filter(s => s.name !== "wiki");
    const weg = {...alles, bereiche: L.bereiche(mitSitzungen(ohne, {reihe: r}), 1, 0)};
    const gefragt = frage("b1:s:wiki").z;
    assert.equal(gefragt.frage, "zu");
    assert.equal(L.menueTaste({...gefragt, spalte: 1}, "enter", weg).tat, null); // it ended under the question
    for (const zeile of ["ton", "hell", "b1", "b3", "fuss"])
        assert.deepEqual(L.menueTaste(L.menueGehe(auf, zeile, 0), "entf", da).z.frage, "");
    // clicks: "Ja" and "Nein", not in the first moment; the second half of a double click neither jumps nor closes
    assert.deepEqual(L.menueKlick(gefragt, "b1:s:wiki", 1, da).tat, ["zu", "wiki"]);
    assert.deepEqual(L.menueKlick(gefragt, "b1:s:wiki", 0, da), {z: L.menueGehe(gefragt, "b1:s:wiki", 0), tat: null});
    const frueh = {...da, bedenkzeit: true};
    assert.equal(L.menueKlick(gefragt, "b1:s:wiki", 1, frueh).tat, null);
    assert.equal(L.menueKlick(L.menueKlick(gefragt, "b1:s:wiki", 1, da).z, "b1:s:wiki", 0, frueh).tat, null);
    // the name goes to arbeit as it is; stream mode asks without it
    const s = mitSitzungen([reihe("--ja", "arbeitet", 1)], {verborgen: true});
    const z = offen(1, s).zeilen[1];
    assert.equal(z.zu.name, "--ja");
    assert.doesNotMatch(z.zu.frage + z.text + z.unten, /--ja/);
    assert.match(L.menueHinweis("b1:head"), /Entf schließt/);
});

test("sessions: Super+N goes to the one that asks or waits longest, then to the next", () => {
    const n = (titel, s = sechs) => (r => r && L.sitzungsZiel(r))(L.naechsteSitzung(s, titel));
    assert.equal(n(""), "wiki"); // a question goes first, as in the list and on the bar
    assert.equal(n("HEAD"), "wiki");
    assert.equal(n("wiki"), "laden/kasse");
    assert.equal(n("laden/kasse"), "garten");
    assert.equal(n("garten"), "wiki");
    assert.equal(n("wiki", [sechs[0]]), "wiki");
    assert.equal(n("", [reihe("HEAD", "wartet", 1), reihe("a", "arbeitet", 1)]), null); // HEAD waits all day
    assert.equal(n("", [reihe("HEAD", "fragt", 1)]), "HEAD");
    assert.equal(n("", [reihe("x", "fragt", null, {wild: true, tmux: ""})]), "s-x");
    // on another tmux server: its window has no name here, so Super+N would never get past it
    assert.equal(n("", [reihe("dort", "fragt", 9, {tmux: ""}), reihe("hier", "wartet", 1)]), "hier");
    assert.equal(n("", []), null);
});

test("notifications: a transient one is no news and leaves no trace once its popup was there", () => {
    const l = L.meldungenGezeigt(verlauf(post(1), post(2, {fluechtig: true})), [1, 2]);
    assert.equal(L.meldungenNeu(l), 1);
    assert.deepEqual(ids(L.meldungsFenster(l, false, false)), [2, 1]);
    assert.deepEqual(L.meldungZu(l, 2, false).map(m => m.id), [1]);
    assert.deepEqual(L.meldungZu(l, 1, false).map(m => m.id), [2, 1]);
    assert.equal(L.meldungenGezeigt(l, [1, 2]), l); // nothing new to note: the same list
});

test("notifications: a transient one that nobody could see stays in the history, as news", () => {
    const l = verlauf(post(1, {fluechtig: true}));
    const zu = L.meldungZu(l, 1, false); // do not disturb, or more than three popups
    assert.deepEqual([zu.length, zu[0].neu, zu[0].offen, L.meldungenNeu(zu)], [1, true, false, 1]);
    assert.equal(L.meldungenNeu(L.meldungZu(l, 1, true)), 0); // closed by the owner
    assert.equal(L.meldungZu(L.meldungenGezeigt(l, [7]), 1, false).length, 1);
    // replaced after it was shown: the new text counts by itself
    const ersetzt = L.meldungRein(L.meldungenGezeigt(l, [1]), post(1, {fluechtig: true, titel: "neu"}));
    assert.equal(L.meldungZu(ersetzt, 1, false).length, 1);
});

// ── the menu of the ports ──
const port = (nr, mehr = {}) => {
    const p = {proto: "tcp", port: nr, gruppe: "hand", name: "n" + nr, programm: "node", comm: "node", pid: nr, pidArt: "socket", benutzer: "ich", einheit: "", ebene: "user", ordner: "~/src/laden",
        befehl: "node dev", privat: false, seit: 1000, reichweite: "laptop", kopie: "127.0.0.1:" + nr, rein: 0, raus: 0, summeRein: 0, summeRaus: 0, verbindungen: 0, mit: [], mitMehr: 0, ...mehr};
    const udp = p.proto === "udp" ? {rein: null, raus: null, summeRein: null, summeRaus: null, verbindungen: null} : {};
    return {id: p.proto + ":" + nr + ":p" + p.pid, nummern: [nr], adressen: [{adresse: "127.0.0.1", geraet: "lo", reichweite: p.reichweite}], ...p, ...udp};
};
const stand = (...ports) => ({um: 1000 + 7200, start: new Date(2026, 11, 30, 14, 32).getTime() / 1000, fehler: "", ohneEreignisse: false, ports});
const auf = {...L.portsStart(), zu: {}};
const spalte = (l, titel) => l.zellen[L.PORT_SPALTEN.findIndex(s => s.titel === titel)];
const kurzform = l => l.map(z => z.art === "gruppe" ? z.titel + (z.offen ? "" : " zu") : z.art === "mehr" ? z.titel : spalte(z, "Port").text);

test("ports: groups in a fixed order, the widest reach first, never by traffic", () => {
    const d = stand(port(22, {gruppe: "system"}), port(3000, {rein: 9e6}), port(8000, {reichweite: "alle"}), port(5353, {proto: "udp", reichweite: "alle"}), port(9, {gruppe: "sitzung"}), port(80, {reichweite: "tailscale"}), port(1000));
    assert.deepEqual(kurzform(L.portsZeilen(d, L.portsStart())), ["Von Hand gestartet", "8000", "5353", "80", "1000", "3000", "Claude-Sitzungen zu", "System zu"]);
    assert.deepEqual(L.portsZeilen(d, L.portsStart()).filter(l => l.art === "gruppe").map(l => [l.nr, l.zustand, l.achtung]), [[1, "5 Ports · 3 für andere", true], [3, "1 Port · alle nur Laptop", false], [4, "1 Port · alle nur Laptop", false]]);
    assert.deepEqual(L.portsZeilen(stand(), auf), []);
    for (const l of L.portsZeilen(d, auf).filter(l => l.art === "port"))
        assert.equal(l.zellen.length, L.PORT_SPALTEN.length);
});

test("ports: more than three UDP ports of one program are one line", () => {
    const u = n => Array.from({length: n}, (_, i) => port(40000 + i, {proto: "udp", pid: 7, name: "kdeconnect"}));
    assert.equal(L.portsZeilen(stand(...u(3)), auf).length, 4);
    const [, l] = L.portsZeilen(stand(...u(4), port(40009, {pid: 7, name: "kdeconnect"})), auf).filter(l => l.art === "port");
    assert.equal(spalte(l, "Port").text, "×4");
    assert.ok(L.portsDetail(l, stand()).some(z => z.wort === "Ports" && z.text === "40000 40001 40002 40003"));
});

test("ports: numbers in words, and none where nothing is measured", () => {
    assert.deepEqual([0, 812, 12000, 5000001, 1.2e9].map(L.mengeText), ["0 B", "812 B", "12 kB", "5,0 MB", "1,2 GB"]);
    assert.deepEqual([null, 0, 0.4, 812, 12000, 1.2e6].map(L.portsTempo), ["misst …", "0", "0", "812 B/s", "12 kB/s", "1,2 MB/s"]);
    const zellen = p => ["↓ rein", "↑ raus", "Summe", "Verb"].map(t => spalte(L.portsZeilen(stand(p), auf)[1], t).text);
    assert.deepEqual(zellen(port(1, {rein: null, raus: null, summeRein: 5e6, verbindungen: 2})), ["misst …", "misst …", "5,0 MB", "2"]);
    assert.deepEqual(zellen(port(1, {proto: "udp"})), ["–", "–", "–", "–"]);
    assert.match(L.portsKopf(stand(port(1, {rein: 1e6, raus: 0}), port(2, {rein: 2e5, reichweite: "lan"}), port(3, {proto: "udp"}))), /^3 Ports · 1 für andere · jetzt ↓ 1,2 MB\/s {2}↑ 0 \(nur TCP\)$/);
    assert.match(L.portsKopf(stand(port(1, {rein: null}))), /misst …/);
    assert.equal(L.portsKopf(stand()), ""); // also when ss fails: nothing is known then
    for (const [p, zeichen] of [[port(1), "ring"], [port(1, {verbindungen: 1}), "punkt"], [port(1, {proto: "udp"}), ""]])
        assert.equal(L.portsZeilen(stand(p), auf)[1].zeichen, zeichen);
});

test("ports: the focus stays on its line, and on its place when the line is gone", () => {
    const l = (...n) => L.portsZeilen(stand(...n.map(x => port(x))), auf);
    const z = L.portsKlick(auf, "tcp:2:p2", l(1, 2, 3), 20).z;
    assert.equal(L.portsFokus(z, l(1, 2, 3)), 2);
    assert.equal(L.portsFokus(z, l(0, 1, 2, 3)), 3);
    assert.equal(L.portsFokus(z, l(1, 3)), 2);
    assert.equal(L.portsFokus(z, l(1)), 1);
});

test("ports: the view follows the focus and says how many lines are beyond it", () => {
    const l = L.portsZeilen(stand(...Array.from({length: 11}, (_, i) => port(i + 1))), auf); // 12 lines
    const nach = (...t) => t.reduce((z, x) => L.portsTaste(z, x, l, 6).z, auf);
    const sicht = z => kurzform(L.portsSicht(z, l, 6));
    assert.deepEqual(sicht(auf), ["Von Hand gestartet", "1", "2", "3", "4", "▼ 7 weitere"]);
    assert.deepEqual(sicht(nach("ende")), ["▲ 7 weitere", "7", "8", "9", "10", "11"]);
    assert.deepEqual(sicht(nach("ende", "pos1")), sicht(auf));
    assert.deepEqual(sicht(nach("ende", "hoch")), sicht(nach("ende"))); // no movement without need
    for (let z = nach("ende"), i = 11; i >= 0; i--, z = L.portsTaste(z, "hoch", l, 6).z) {
        assert.equal(L.portsFokus(z, l), i);
        assert.ok(L.portsSicht(z, l, 6).some(x => x.id === l[i].id), "line " + i);
    }
    assert.deepEqual(sicht(L.portsKlick(auf, "unten", l, 6).z), ["Von Hand gestartet", "1", "2", "3", "4", "▼ 7 weitere"]);
    assert.equal(kurzform(L.portsSicht(auf, l, 12)).length, 12);
});

test("ports: keys and clicks", () => {
    const d = stand(port(1), port(2, {proto: "udp"}), port(443, {kopie: "192.0.2.1:443"}), port(9, {gruppe: "system"}));
    const l = L.portsZeilen(d, L.portsStart());
    const nach = (...t) => t.reduce((r, x) => L.portsTaste(r.z, x, L.portsZeilen(d, r.z), 20), {z: L.portsStart(), tat: null});
    assert.deepEqual(nach("runter", "enter").tat, ["kopieren", "127.0.0.1:1"]);
    assert.deepEqual(nach("runter", "rechts", "enter").tat, ["browser", "http://127.0.0.1:1"]);
    assert.deepEqual(nach("runter", "runter", "rechts", "enter").tat, ["browser", "https://192.0.2.1:443"]);
    assert.deepEqual(nach("runter", "rechts", "rechts", "rechts", "enter").tat, ["roh"]);
    assert.deepEqual(L.portsKnoepfe(l[3]).map(k => k.wort), ["Adresse kopieren", "Rohe Liste"]); // UDP
    assert.deepEqual([nach("4").z.zu.system, nach("4").z.zeile, nach("4", "4").z.zu.system], [false, "g:system", true]);
    assert.deepEqual(nach("2").z, L.portsStart()); // no such group now
    assert.deepEqual([nach("enter").z.zu.hand, nach("enter").tat], [true, null]);
    assert.equal(L.portsKlick(L.portsStart(), "g:system", l, 20).z.zu.system, false);
    assert.equal(L.portsKlick(L.portsStart(), "tcp:1:p1", l, 20).tat, null);
    assert.deepEqual(L.portsTaste(L.portsStart(), "enter", [], 20).tat, ["roh"]);
});

test("ports: the details", () => {
    const detail = p => L.portsDetail(L.portsZeilen(stand(p), auf)[1], stand(p));
    const wert = (p, wort) => detail(p).find(z => z.wort === wort)?.text;
    const m = (n, mehr) => ({wer: "labor", adresse: "192.0.2." + n, art: "tailscale", n: 1, summeRein: 12000, summeRaus: 0, ...mehr});
    const p = port(3000, {einheit: "web.service", mit: [m(1), m(2, {wer: "curl", art: "laptop", n: 0}), m(3, {wer: "", art: "fern"})]});
    assert.equal(detail(p)[0].wort, ":3000 tcp");
    assert.equal(wert(p, "Was"), "node (PID 3000) · Dienst web.service · Benutzer ich · läuft seit 2 h");
    assert.equal(wert(p, "Traffic"), "jetzt ↓ 0  ↑ 0 · Summe ↓ 0 B  ↑ 0 B (Verbindungen, die seit 14:32 offen waren)");
    assert.deepEqual(detail(p).slice(-3).map(z => z.text), ["labor 192.0.2.1 (Tailscale) · 1 offen · ↓ 12 kB  ↑ 0 B", "curl (dieser Laptop) · eben beendet · ↓ 12 kB  ↑ 0 B", "192.0.2.3 (Internet) · 1 offen · ↓ 12 kB  ↑ 0 B"]);
    const viele = port(3000, {mit: [1, 2, 3, 4, 5].map(n => m(n)), mitMehr: 2});
    assert.equal(detail(viele).length, L.PORT_DETAIL);
    assert.equal(detail(viele).at(-1).text, "+ 5 weitere");
    assert.equal(wert(port(1), "Mit wem"), "gerade niemand");
    assert.match(wert(port(1, {proto: "udp"}), "Traffic"), /keine Zahl/);
    assert.deepEqual(["alle", "laptop"].map(r => /Firewall nicht geprüft/.test(wert(port(1, {reichweite: r}), "Offen für"))), [true, false]);
    assert.match(wert(port(1, {comm: "2.1.358", programm: "claude"}), "Was"), /^claude \(Prozessname 2\.1\.358, PID 1\)/);
    assert.match(wert(port(1, {pidArt: "dienst", ebene: "system", einheit: "sshd.service"}), "Was"), /Haupt-PID des Dienstes 1\) · Systemdienst sshd\.service/);
    assert.match(wert(port(1, {pid: null, pidArt: null, programm: "", comm: "", seit: null}), "Was"), /^Programm nicht lesbar · Benutzer ich$/);
    const einsatz = detail(port(1, {privat: true, name: "Einsatz", ordner: "", befehl: ""}));
    assert.deepEqual(einsatz.filter(z => /nicht/.test(z.text)).map(z => z.text), ["Ordner und Befehl nicht gelesen (Einsatz)", "nicht gezeigt (Einsatz)"]);
    assert.equal(L.portsDetail(L.portsZeilen(stand(port(1)), auf)[0], stand()).length, 3);
    assert.deepEqual(L.portsDetail(undefined, stand()), []);
});

test("ports: the button in the bar opens the menu, also without a port", () => {
    assert.deepEqual([finde({}, "ports").klick, finde({}, "ports").mitte, finde({}, "ports").weg], [["ports"], ["befehl", "portsZeigen"], 32]);
    assert.equal(finde({ports: [{port: 1, offen: false}]}, "ports").weg, 21);
    assert.equal(finde({verborgen: true}, "ports"), undefined);
});
