// Colours, font, paths and commands from the JSON file $LEISTE_KONFIG (written by konfig.nix). A replaced file
// changes the running bar; a missing or broken one keeps the last good values.
pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "logik.js" as Logik

Singleton {
    id: konfig

    property var daten: Logik.jsonOder(datei.text(), {})

    readonly property color grund: daten.farben.grund
    readonly property color flaeche: daten.farben.flaeche
    readonly property color text: daten.farben.text
    readonly property color leise: daten.farben.leise
    readonly property color akzent: daten.farben.akzent
    readonly property color achtung: daten.farben.achtung
    readonly property color fehler: daten.farben.fehler
    readonly property var flaechen: daten.farben.flaechen
    // name -> colour: netz, ziel, git, gut (it runs)
    readonly property var bedeutung: daten.farben.bedeutung
    readonly property int rund: daten.rund
    readonly property string schrift: daten.schrift
    readonly property real schriftPt: daten.schriftPt
    readonly property var befehle: daten.befehle
    readonly property bool meldungen: daten.meldungen ?? false // the shell is the notification service, else mako

    // the colour of a workspace; the scratchpad (id < 0) has none
    function flaechenFarbe(id: int): color {
        return id > 0 ? flaechen[(id - 1) % flaechen.length] : leise;
    }

    function pfad(name: string): string {
        return daten.pfade[name].replace(/^~/, "$HOME").replace(/\$(\w+)/g, (_, v) => Quickshell.env(v) ?? "");
    }

    FileView {
        id: datei
        path: Quickshell.env("LEISTE_KONFIG")
        blockLoading: true
        printErrors: false
        onLoaded: {
            const neu = Logik.jsonOder(text(), {});
            if (neu.farben)
                konfig.daten = neu;
        }
    }
    // Home Manager replaces a symlink. A watched file is the link's target in the store, which never changes, and
    // FolderListModel compares size and time, which can be equal in the store. Watching the folder itself reports every change.
    FileView {
        path: Quickshell.env("LEISTE_KONFIG").replace(/\/[^/]*$/, "")
        preload: false
        printErrors: false
        watchChanges: true
        onFileChanged: datei.reload()
    }
}
