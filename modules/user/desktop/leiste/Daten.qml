// Everything the bar shows, once for all screens. Decisions live in logik.js; this file only listens, reads and runs commands.
pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Wayland
import "logik.js" as Logik

// GlobalShortcut: Quickshell does not list its base type; qmllint says so at a line of its own type file (35), so only a
// comment for the whole file reaches it.
// qmllint disable import

Singleton {
    id: daten

    property var sitzungen: []
    property bool sitzungenDa: false // read at least once
    property var netz: ({vpn: "", ziel: "", netz: true, lan: "", tailscale: ""})
    property var arbeit: ({git: null, ports: [], bau: null})
    property var kacheln: ({standard: "", flaechen: {}})
    property var eigene: ({}) // the owner's settings
    readonly property string anordnung: eigene["leiste.anordnung"] === false ? "" : Logik.anordnung(kacheln, Hyprland.focusedWorkspace?.id ?? 0)
    property var warnungen: ({fehler: 0, platte: 0, dns: ""})
    property var schritt: ({text: ""}) // the newest step of a Claude session
    property bool kamera: false
    property var ki: ({})
    property var cpuZuletzt: null
    property var cpu: null
    property var ram: null
    property var hitze: null
    property string kopiert: ""

    readonly property bool verborgen: !(streamAuto.weg && streamManuell.weg)

    // As text: the bars rebuild only what really changed (a new array is always "changed" for QML).
    readonly property string fenster: JSON.stringify(Logik.fensterListe(Hyprland.toplevels.values.filter(t => t.workspace).map(t => ({
        adr: t.address,
        appId: t.wayland?.appId ?? "",
        title: t.title,
        alter: parseInt(t.lastIpcObject.stableId ?? "ffffffff", 16),
        flaeche: t.workspace.id,
        flaecheName: t.workspace.name,
        // Hyprland's own answer; it has none before the first focus event
        aktiv: Hyprland.activeToplevel ? t === Hyprland.activeToplevel : t.wayland !== null && t.wayland === ToplevelManager.activeToplevel
    })), sitzungen, verborgen))

    readonly property string rechts: JSON.stringify(Logik.rechteZeile({
        sitzungen: sitzungen,
        stream: streamAuto.da || streamManuell.da,
        streamManuell: streamManuell.da,
        verborgen: verborgen,
        schritt: schritt,
        ziel: netz.ziel,
        vpn: netz.vpn,
        netz: netz.netz,
        lan: netz.lan ?? "",
        git: arbeit.git,
        ports: arbeit.ports,
        bau: arbeit.bau,
        eigene: eigene,
        kopiert: kopiert,
        // a recording from an output (level meters) is no microphone; virtual sources have no type of their own
        // qmllint disable missing-property
        mikro: Pipewire.linkGroups.values.some(l => l.target?.type === PwNodeType.AudioInStream && l.source && !l.source.isSink && !l.source.isStream),
        kamera: kamera,
        bild: Pipewire.nodes.values.some(n => n.type === PwNodeType.VideoSource && /xdph|xdg-desktop-portal/.test(n.name)),
        // qmllint enable missing-property
        stumm: ton.audio?.muted ?? false,
        ton: ton.audio ? ton.prozent : null,
        tonZeigen: tonAnzeige.running,
        bt: Funk.btKurz,
        tempo: tempo,
        dns: warnungen.dns,
        platte: warnungen.platte,
        fehler: warnungen.fehler,
        hitze: hitze,
        meldungen: Konfig.meldungen ? Meldungen.neu : 0,
        ruhe: Konfig.meldungen && Meldungen.ruhe,
        ki: Logik.kiAnteil(ki),
        cpu: cpu,
        ram: ram,
        akku: akku.ready && akku.isPresent ? Math.round(akku.percentage * 100) : null,
        laedt: akku.state === UPowerDeviceState.Charging,
        jetzt: uhr.date
    }))
    readonly property UPowerDevice akku: UPower.displayDevice

    // the section "System": container and protokoll are only read while it is open
    readonly property bool systemOffen: Funk.bereich === Logik.bereichNummer("system")
    property var netzwerkZuletzt: null
    property var tempo: null
    property var container: null
    property var protokoll: null
    readonly property var profile: ({sparen: PowerProfile.PowerSaver, normal: PowerProfile.Balanced, leistung: PowerProfile.Performance})
    readonly property var system: ({
        cpu: cpu,
        ram: ram,
        hitze: hitze,
        platte: warnungen.platte,
        dns: warnungen.dns,
        fehler: warnungen.fehler,
        tempo: tempo,
        container: container,
        protokoll: protokoll,
        akku: !akku.ready || !akku.isPresent ? null : {
            prozent: Math.round(akku.percentage * 100),
            laedt: akku.state === UPowerDeviceState.Charging,
            rest: Math.round(akku.state === UPowerDeviceState.Charging ? akku.timeToFull : akku.timeToEmpty),
            watt: Math.abs(akku.changeRate)
        },
        profil: Object.keys(profile).find(p => profile[p] === PowerProfiles.profile),
        profile: Object.keys(profile).filter(p => p !== "leistung" || PowerProfiles.hasPerformanceProfile)
    })

    // ── the menu (Menue.qml) ──
    property bool menueOffen: false
    // "schließt in 6 min" counts down without a change of any file
    onMenueOffenChanged: if (menueOffen) sitzungenBald.start()
    onJetztChanged: if (menueOffen) sitzungenBald.start()
    property ShellScreen menueSchirm: null
    property var leisten: [] // the bar windows, they enter themselves
    property var meldungsFenster: null // the window of the popups, enters itself
    readonly property date jetzt: uhr.date
    // qmllint disable missing-property
    readonly property var ausgaben: Pipewire.nodes.values.filter(n => n.isSink && !n.isStream && n.audio)
    // qmllint enable missing-property
    readonly property string ausgabe: Pipewire.defaultAudioSink ? Logik.ausgabeName(Pipewire.defaultAudioSink.name, Pipewire.defaultAudioSink.description, verborgen) : "keine"
    readonly property int tonProzent: ton.prozent
    readonly property bool tonDa: ton.audio !== null
    readonly property bool tonStumm: ton.audio?.muted ?? false
    // in %, null = no display to dim; the wanted value while a command is still on its way
    readonly property var licht: lichtZiel ?? lichtGelesen
    property var lichtGelesen: null
    property var lichtZiel: null

    property int menueStartBereich: 0 // the section it opens with, 0 = everything closed

    // bereich: the section to open, "" for none. Those that do not exist yet do nothing (they come in the next steps of the plan).
    function menue(bereich: string): void {
        const nr = Logik.bereichNummer(bereich);
        if (bereich !== "" && !nr)
            return;
        if (!menueOffen) {
            streamPruefen();
            menueStartBereich = nr;
            menueSchirm = schirmJetzt();
            portsOffen = false;
        }
        menueOffen = !menueOffen;
    }

    // ── the menu of the ports (PortsMenue.qml), never together with the other one ──
    property bool portsOffen: false
    property ShellScreen portsSchirm: null
    property var ports: null // the newest line of tools/leiste-ports.py, which runs only while the menu is open
    property bool portsFehler: false
    onVerborgenChanged: if (verborgen) portsOffen = false
    onPortsOffenChanged: {
        ports = null;
        portsFehler = false;
        portsLeser.running = portsOffen;
    }
    function portsMenue(): void {
        if (!portsOffen) {
            streamPruefen();
            if (verborgen) {
                sagen("Im Stream-Modus gibt es kein Ports-Menü.");
                return;
            }
            menueOffen = false;
            portsSchirm = schirmJetzt();
        }
        portsOffen = !portsOffen;
    }
    function portsTun(tat: var): void {
        const [was, wert] = tat;
        if (was === "kopieren") {
            Quickshell.execDetached(Konfig.befehle.portKopieren.concat(wert));
            sagen("Adresse kopiert.");
            return;
        }
        if (!portsOffen) // a double click runs it once
            return;
        portsOffen = false; // first: the new window must not start under the menu
        Quickshell.execDetached(was === "browser" ? Konfig.befehle.portOeffnen.concat(wert) : Konfig.befehle.portsZeigen);
    }
    Process {
        id: portsLeser
        command: Konfig.befehle.ports
        stdout: SplitParser {
            onRead: zeile => {
                if (!daten.portsOffen) // the last line of one that is ending
                    return;
                daten.ports = Logik.jsonOder(zeile, daten.ports);
                daten.portsFehler = false;
            }
        }
        onRunningChanged: {
            if (running || !daten.portsOffen)
                return;
            daten.ports = null; // old numbers would look like new ones
            daten.portsFehler = true;
            portsNeu.start();
        }
    }
    Timer {
        id: portsNeu
        interval: 3000
        onTriggered: portsLeser.running = daten.portsOffen
    }

    // the screen the owner works on
    function schirmJetzt(): ShellScreen {
        const name = Hyprland.focusedMonitor?.name;
        return Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
    }

    // Super+N: to the next session that asks or waits. arbeit finds or opens the window.
    function naechste(): void {
        menueOffen = false;
        portsOffen = false;
        const fenster = ToplevelManager.activeToplevel;
        const s = Logik.naechsteSitzung(sitzungen, Logik.istTerminal(fenster?.appId ?? "") ? fenster.title : "");
        if (s)
            springen(Konfig.befehle.hin.concat(Logik.sitzungsZiel(s)));
        else
            sagen(sitzungenDa ? "Keine Sitzung wartet." : "Die Sitzungen sind noch nicht gelesen.");
    }

    // The bar's own short answer to a key or a click (Hinweis.qml), for three seconds. Not a notification: it shows under "Nicht
    // stören" too, and no other program can send one. Only fixed words without a name, so stream mode has nothing to hide.
    property string hinweis: ""
    property ShellScreen hinweisSchirm: null
    function sagen(text: string): void {
        hinweisSchirm = schirmJetzt();
        hinweis = text;
        hinweisEnde.restart();
    }
    Timer {
        id: hinweisEnde
        interval: 3000
        onTriggered: daten.hinweis = ""
    }

    // a jump to a session; one that fails says so
    function springen(befehl: var): void {
        sprung.createObject(daten, {command: befehl}).running = true; // qmllint disable missing-property
    }
    Component {
        id: sprung
        Process {
            id: einer
            property int ergebnis: -1 // stays when it could not even start
            function ende(): void {
                if (ergebnis !== 0)
                    daten.sagen("Sprung ging nicht.");
                destroy();
            }
            onExited: code => ergebnis = code
            onRunningChanged: if (!running) Qt.callLater(ende)
        }
    }

    // Reads the flags of stream mode now: a notification or a session must not show its text because the watcher is late.
    function streamPruefen(): void {
        streamAuto.pruefen();
        streamManuell.pruefen();
    }

    function menueTun(tat: var): void {
        const [was, wert] = tat;
        switch (was) {
        case "ton":
            tonSetzen(Logik.schritt(tonProzent, wert, 0, 100));
            break;
        case "stumm":
            if (tonDa)
                ton.audio.muted = !ton.audio.muted;
            break;
        case "ausgabe":
            const name = Logik.naechsteAusgabe(ausgaben.map(n => n.name), Pipewire.defaultAudioSink?.name ?? "");
            Pipewire.preferredDefaultAudioSink = ausgaben.find(n => n.name === name) ?? null;
            break;
        case "hell":
            lichtSetzen(Logik.schritt(licht, wert, 5, 100));
            break;
        case "befehl":
        case "hin":
            if (!menueOffen) // a held key or a double click runs it once
                break;
            menueOffen = false; // first: a lock screen or a new window must not start under the menu
            if (was === "hin")
                springen(Konfig.befehle.hin.concat(wert));
            else if (wert === "head")
                springen(Konfig.befehle.head);
            else
                Quickshell.execDetached(Konfig.befehle[wert]);
            break;
        case "zu":
            Quickshell.execDetached(Konfig.befehle.zu.concat(wert));
            break;
        case "ruhe":
            Quickshell.execDetached(Konfig.befehle[wert ? "ruheAn" : "ruheAus"]);
            break;
        case "profil":
            PowerProfiles.profile = profile[wert];
            break;
        case "programm":
        case "programmMenue":
        case "programmZurueck":
        case "programmEintrag":
            Programme.tun(was, wert);
            break;
        case "meldungenWeg":
            Meldungen.alleWeg();
            break;
        case "kopieren":
            kopieren(wert);
            break;
        default:
            Funk.tun(was, wert);
        }
    }

    function kopieren(was: string): void {
        Quickshell.execDetached(Konfig.befehle[was + "Kopieren"]);
        kopiert = was;
        kopiertEnde.restart();
    }

    function tonSetzen(prozent: int): void {
        if (!tonDa)
            return;
        if (prozent > tonProzent) // who turns it up wants to hear something
            ton.audio.muted = false;
        ton.audio.volume = prozent / 100;
    }

    // one command at a time, however fast the slider moves; the last value wins
    function lichtSetzen(prozent: int): void {
        lichtZiel = prozent;
        if (!lichtBefehl.running)
            lichtBefehl.los();
    }

    // Hyprland calls these: hl.dsp.global("quickshell:menue")
    // qmllint disable unresolved-type
    GlobalShortcut { // Super+I (hyprland/bindings.nix)
        name: "menue"
        description: "Menü auf und zu"
        onPressed: daten.menue("")
    }
    GlobalShortcut { // Super+C (tools/arbeit _taste)
        name: "sitzungen"
        description: "Menü bei Sitzungen auf und zu"
        onPressed: daten.menue("sitzungen")
    }
    GlobalShortcut { // Super+N
        name: "naechste"
        description: "Zur nächsten Sitzung, die fragt oder wartet"
        onPressed: daten.naechste()
    }
    GlobalShortcut { // no key yet; the button in the bar and tools/desktop-probe open it
        name: "ports"
        description: "Ports-Menü auf und zu"
        onPressed: daten.portsMenue()
    }
    GlobalShortcut { // hypr-screenshot (hyprland/scripts.nix)
        name: "menue-zu"
        description: "Menü zu"
        onPressed: {
            daten.menueOffen = false;
            daten.portsOffen = false;
        }
    }
    // qmllint enable unresolved-type

    Process {
        id: lichtBefehl
        property int wert: 0
        function los(): void {
            wert = daten.lichtZiel;
            command = Konfig.befehle.lichtSetzen.concat(wert + "%");
            running = true;
        }
        onExited: {
            if (wert !== daten.lichtZiel) {
                Qt.callLater(los);
            } else {
                daten.lichtZiel = null;
                lichtDatei.reload();
            }
        }
    }
    FileView {
        id: lichtMax
        path: Konfig.pfad("licht") + "/max_brightness"
        blockLoading: true
        printErrors: false
    }
    FileView {
        id: lichtDatei
        path: Konfig.pfad("licht") + "/brightness"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: daten.lichtGelesen = Logik.lichtAnteil(text(), lichtMax.text(), daten.lichtGelesen)
    }

    function tun(klick: var): void {
        const [was, a, b] = klick ?? [];
        if (was !== "menue")
            menueOffen = false;
        if (was !== "ports")
            portsOffen = false;
        const fenster = adr => Hyprland.toplevels.values.find(t => t.address === adr)?.wayland;
        switch (was) {
        case "fenster":
            fenster(a)?.activate();
            break;
        case "zu":
            fenster(a)?.close();
            break;
        case "flaeche":
            if (a < 0)
                Hyprland.dispatch(`hl.dsp.workspace.toggle_special(${JSON.stringify(b.replace("special:", ""))})`);
            else
                Hyprland.workspaces.values.find(w => w.id === a)?.activate();
            break;
        case "befehl":
            if (a === "hin")
                springen(Konfig.befehle.hin.concat(b));
            else
                Quickshell.execDetached(Konfig.befehle[a].concat(b ?? []));
            break;
        case "kopieren":
            kopieren(a);
            break;
        case "tonAn":
            ton.audio.muted = false;
            break;
        case "menue":
            menue(a);
            break;
        case "ports":
            portsMenue();
            break;
        }
    }

    Timer {
        id: kopiertEnde
        interval: 1000
        onTriggered: daten.kopiert = ""
    }

    SystemClock {
        id: uhr
        precision: SystemClock.Minutes
    }

    // ── sessions ──
    Abfrage {
        id: sitzungenHolen
        command: Konfig.befehle.sitzungen
        onAntwort: text => {
            const neu = Logik.jsonOder(text, daten.sitzungen);
            if (neu === daten.sitzungen)
                return;
            daten.streamPruefen();
            daten.sitzungen = neu;
            daten.sitzungenDa = true;
        }
    }
    Timer { // not restarted by further changes: a busy folder must not starve it
        id: sitzungenBald
        interval: 500
        running: true
        onTriggered: sitzungenHolen.los()
    }
    // The folder reports new, replaced and deleted files, the files report a rewrite in place.
    component Ordner: Instantiator {
        id: ordner
        required property string pfad
        model: FolderListModel {
            folder: "file://" + ordner.pfad
            nameFilters: ["*.json"]
            showDirs: false
            onStatusChanged: sitzungenBald.start()
            onDataChanged: sitzungenBald.start()
            onCountChanged: sitzungenBald.start()
        }
        FileView {
            required property string filePath
            path: filePath
            watchChanges: true
            printErrors: false
            onFileChanged: sitzungenBald.start()
        }
    }
    Ordner {
        pfad: Konfig.pfad("sitzungen")
    }
    Ordner {
        pfad: Konfig.pfad("claude")
    }

    // ── network, target, stream mode ──
    Abfrage {
        id: netzHolen
        command: Konfig.befehle.netz
        onAntwort: text => daten.netz = Logik.jsonOder(text, daten.netz)
    }
    Timer {
        id: netzBald
        interval: 1000
        running: true
        onTriggered: netzHolen.los()
    }
    Process {
        id: netzWaechter
        running: true
        command: Konfig.befehle.netzWaechter
        stdout: SplitParser {
            onRead: netzBald.start()
        }
        onRunningChanged: if (!running) netzNeu.start()
    }
    Timer { // the watcher died: what happened meanwhile is unknown, so ask too
        id: netzNeu
        interval: 10000
        onTriggered: {
            netzWaechter.running = true;
            netzHolen.los();
        }
    }
    FileView {
        path: Konfig.pfad("ziel")
        watchChanges: true
        printErrors: false
        onFileChanged: {
            reload();
            netzHolen.los();
        }
    }
    Merker {
        id: streamAuto
        path: Konfig.pfad("streamAuto")
    }
    Merker {
        id: streamManuell
        path: Konfig.pfad("streamManuell")
    }

    // waybar-privacy switches stream mode on while the screen is shared, and off again
    Process {
        id: freigabeWaechter
        running: true
        command: Konfig.befehle.freigabeWaechter
        onRunningChanged: if (!running) freigabeNeu.start()
    }
    Timer {
        id: freigabeNeu
        interval: 3000
        onTriggered: freigabeWaechter.running = true
    }

    // ── the step of a session, the camera ──
    Abfrage {
        id: schrittHolen
        command: Konfig.befehle.schritt
        onAntwort: text => daten.schritt = Logik.jsonOder(text, daten.schritt)
    }
    Timer {
        interval: 5000
        running: !daten.verborgen
        repeat: true
        triggeredOnStart: true
        onTriggered: schrittHolen.los()
    }
    FileView { // the USB port of the camera sleeps while no program films, whichever way the program opened it
        id: kameraDatei
        path: Konfig.pfad("kamera")
        printErrors: false
        onLoaded: daten.kamera = text().trim() === "active"
        onLoadFailed: daten.kamera = false
    }
    Timer {
        interval: 3000
        running: true
        repeat: true
        onTriggered: kameraDatei.reload()
    }

    // ── git, ports, builds, arrangement, the owner's settings ──
    Abfrage {
        id: arbeitHolen
        command: Konfig.befehle.arbeit
        onAntwort: text => daten.arbeit = Logik.jsonOder(text, daten.arbeit)
    }
    Timer {
        interval: 15000
        running: true
        repeat: true
        onTriggered: arbeitHolen.los()
    }
    Timer { // the window in front changed
        id: arbeitBald
        interval: 300
        running: true
        onTriggered: arbeitHolen.los()
    }
    Connections {
        target: Hyprland
        function onActiveToplevelChanged(): void {
            arbeitBald.restart();
        }
    }
    FileView {
        path: Konfig.pfad("kacheln")
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: daten.kacheln = Logik.jsonOder(text(), daten.kacheln)
    }
    FileView {
        path: Konfig.pfad("eigene")
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: daten.eigene = Logik.jsonOder(text(), daten.eigene)
        onLoadFailed: daten.eigene = {}
    }

    // ── warnings, AI limit ──
    Abfrage {
        id: warnungenHolen
        command: Konfig.befehle.warnungen
        onAntwort: text => daten.warnungen = Logik.jsonOder(text, daten.warnungen)
    }
    Timer {
        interval: 120000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: warnungenHolen.los()
    }
    FileView {
        path: Konfig.pfad("ki")
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: daten.ki = Logik.jsonOder(text(), daten.ki)
    }

    // ── CPU, RAM, heat ──
    Timer {
        interval: daten.cpu === null ? 1000 : 10000 // the first value needs two readings
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            stat.reload();
            speicher.reload();
            temperatur.reload();
        }
    }
    FileView {
        id: stat
        path: Konfig.pfad("stat")
        onLoaded: {
            const neu = Logik.cpuLesen(text());
            daten.cpu = Logik.cpuAnteil(daten.cpuZuletzt, neu) ?? daten.cpu;
            daten.cpuZuletzt = neu;
        }
    }
    FileView {
        id: speicher
        path: Konfig.pfad("speicher")
        onLoaded: daten.ram = Logik.ramAnteil(text())
    }
    FileView {
        id: temperatur
        path: Konfig.pfad("temperatur")
        printErrors: false
        onLoaded: daten.hitze = Logik.grad(text())
    }

    // ── net speed, quicker while the section "System" shows it ──
    Timer {
        interval: daten.tempo === null || daten.systemOffen ? 2000 : 5000 // the first value needs two readings
        running: daten.systemOffen || daten.eigene["leiste.geraete"] !== false
        repeat: true
        triggeredOnStart: true
        onTriggered: netzwerk.reload()
    }
    FileView {
        id: netzwerk
        path: Konfig.pfad("netzwerk")
        onLoaded: {
            const neu = Object.assign({um: Date.now()}, Logik.netzwerkLesen(text()));
            daten.tempo = Logik.tempo(daten.netzwerkZuletzt, neu);
            daten.netzwerkZuletzt = neu;
        }
    }

    // ── the section "System" while it is open ──
    Abfrage {
        id: containerHolen
        command: Konfig.befehle.container
        onAntwort: text => daten.container = Logik.containerNamen(Logik.jsonOder(text, {}))
    }
    Abfrage {
        id: protokollHolen
        command: Konfig.befehle.protokoll
        onAntwort: text => daten.protokoll = Logik.protokollFehler(Logik.jsonOder(text, {}))
    }
    Timer {
        interval: 30000
        running: daten.systemOffen
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            containerHolen.los();
            protokollHolen.los();
        }
    }

    // ── sound ──
    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink]
    }
    QtObject {
        id: ton
        readonly property PwNodeAudio audio: Pipewire.defaultAudioSink?.audio ?? null
        readonly property int prozent: Math.round((audio?.volume ?? 0) * 100)
        onAudioChanged: tonRuhe.restart()
        onProzentChanged: {
            // while a new output connects, its volume jumps: that is not the owner turning the knob
            if (tonRuhe.running)
                tonRuhe.restart();
            else
                tonAnzeige.restart();
        }
    }
    Timer {
        id: tonRuhe
        interval: 1000
        running: true
    }
    Timer {
        id: tonAnzeige
        interval: 2000
    }
}
