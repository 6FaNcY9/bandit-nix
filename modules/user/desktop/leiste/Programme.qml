// The programs in the background (the tray): registers as the StatusNotifier host from the start, so their icons have a place to
// go. The menu shows them as lines, and the menu of one below its line. How it looks is decided in logik.js (programme).
pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import "logik.js" as Logik

Singleton {
    id: programme

    property string offen: "" // the program whose menu is shown
    property var tiefe: [] // an opener for each submenu the owner went into, the last one is shown

    readonly property list<SystemTrayItem> alle: SystemTray.items.values // qmllint disable missing-property
    readonly property var schluessel: Logik.programmSchluessel(alle.map(p => p.id))
    readonly property SystemTrayItem offenes: finde(offen)

    readonly property var daten: ({
        liste: alle.map((p, i) => ({
            id: schluessel[i],
            name: p.title || p.tooltipTitle || p.id,
            bild: programme.bild(p.icon),
            nurMenue: p.onlyMenu && p.hasMenu,
            hatMenue: p.hasMenu,
            ruft: p.status === Status.NeedsAttention
        })),
        offen: offen,
        tiefe: tiefe.length,
        // qmllint disable missing-property
        eintraege: eintraege.map((e, nr) => ({
            nr: nr,
            text: e.text,
            aktiv: e.enabled,
            an: e.buttonType === QsMenuButtonType.None ? null : e.checkState === Qt.Checked,
            mehr: e.hasChildren,
            strich: e.isSeparator
        })).filter(e => !e.strich)
        // qmllint enable missing-property
    })
    readonly property var eintraege: (tiefe[tiefe.length - 1] ?? wurzel).children?.values ?? [] // qmllint disable missing-property

    onOffenesChanged: if (offenes === null) nachOben(0)

    // Entries live only while the menu they are in is open, so every level keeps its opener.
    QsMenuOpener {
        id: wurzel
        menu: programme.offenes?.menu ?? null
    }
    Component {
        id: ebene
        QsMenuOpener {}
    }

    function nachOben(bis: int): void {
        const weg = tiefe.slice(bis);
        tiefe = tiefe.slice(0, bis);
        weg.reverse().forEach(o => o.destroy());
    }

    // An icon that only has a name may be missing in the theme; Quickshell would paint a loud placeholder.
    function bild(quelle: string): string {
        const name = /^image:\/\/icon\/([^?]*)$/.exec(quelle);
        return name && !Quickshell.hasThemeIcon(name[1]) ? "" : quelle;
    }

    function finde(id: string): SystemTrayItem {
        return alle[schluessel.indexOf(id)] ?? null;
    }

    function tun(was: string, wert: var): void {
        switch (was) {
        case "programm":
            Daten.menueOffen = false; // first: its window must not open under the menu
            finde(wert)?.activate();
            break;
        case "programmMenue":
            nachOben(0);
            offen = offen === wert ? "" : wert;
            break;
        case "programmZurueck":
            nachOben(Math.max(0, tiefe.length - 1));
            break;
        case "programmEintrag":
            const e = eintraege[wert.nr];
            if (e?.text !== wert.text) // the program has changed its menu meanwhile
                break;
            if (e.hasChildren) {
                tiefe = tiefe.concat([ebene.createObject(programme, {menu: e})]);
            } else {
                Daten.menueOffen = false;
                e.triggered();
            }
            break;
        }
    }

    Connections {
        target: Daten
        function onMenueOffenChanged(): void {
            if (Daten.menueOffen)
                return;
            programme.nachOben(0);
            programme.offen = "";
        }
    }
}
