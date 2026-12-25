// The notification service (org.freedesktop.Notifications) and its history. Only made when the bar is to show them
// (Konfig.meldungen). The history lives in this object alone and never reaches the disk or a log: notifications are private.
// What a sender writes is cut and cleaned in logik.js; its pictures and icons are not used at all.
pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Notifications
import "logik.js" as Logik

// GlobalShortcut: see Daten.qml
// qmllint disable import

Singleton {
    id: meldungen

    property var liste: []
    readonly property bool ruhe: ruheDatei.da
    readonly property int neu: Logik.meldungenNeu(liste)
    readonly property var fenster: Logik.meldungsFenster(liste, ruhe, Daten.verborgen)
    readonly property bool offen: Funk.bereich === Logik.bereichNummer("meldungen")
    onOffenChanged: if (!offen) liste = Logik.meldungenGelesen(liste) // read when the section closes: until then "neu" stays visible

    function finde(id: int): Notification {
        return dienst.trackedNotifications.values.find(n => n.id === id) ?? null; // qmllint disable missing-property
    }
    function zu(id: int): void {
        finde(id)?.dismiss();
    }
    function ausloesen(id: int, aktion: string): void {
        finde(id)?.actions.find(a => a.identifier === aktion)?.invoke(); // qmllint disable missing-property
        zu(id); // a "resident" one would stay
    }
    function alleZu(): void {
        for (const n of Array.from(dienst.trackedNotifications.values)) // qmllint disable missing-property
            n.dismiss();
    }
    function alleWeg(): void {
        alleZu();
        liste = [];
    }

    Merker {
        id: ruheDatei
        path: Konfig.pfad("ruhe")
    }

    NotificationServer {
        id: dienst
        keepOnReload: false
        actionsSupported: true
        onNotification: n => n.tracked = true
    }

    Instantiator {
        model: dienst.trackedNotifications
        QtObject {
            id: eine
            required property Notification modelData
            readonly property int nummer: modelData.id

            function lesen(): void {
                const n = modelData;
                if (!n)
                    return;
                Daten.streamPruefen(); // before every new text, also that of a replaced one
                meldungen.liste = Logik.meldungRein(meldungen.liste, Logik.meldung({
                    id: nummer,
                    programm: n.appName,
                    titel: n.summary,
                    text: n.body,
                    dringlichkeit: n.urgency,
                    fluechtig: n.transient,
                    aktionen: n.actions.map(a => ({id: a.identifier, wort: a.text})) // qmllint disable missing-property
                }, Date.now()));
                const dauer = Logik.meldungDauer(n.urgency, n.expireTimeout);
                frist.stop();
                if (dauer > 0) {
                    frist.interval = dauer;
                    frist.start();
                }
                // what fell out of the history must not stay open without anybody knowing
                for (const alt of Array.from(dienst.trackedNotifications.values)) // qmllint disable missing-property
                    if (!meldungen.liste.some(m => m.id === alt.id))
                        alt.expire();
            }
            Component.onCompleted: lesen()

            readonly property Timer frist: Timer {
                onTriggered: eine.modelData?.expire()
            }
            // A replaced one changes several properties at once. Sent again without any change, it reports nothing and keeps its time.
            readonly property Timer neuLesen: Timer {
                interval: 0
                onTriggered: eine.lesen()
            }
            readonly property Connections horcher: Connections {
                target: eine.modelData
                function onAppNameChanged(): void {
                    eine.neuLesen.start();
                }
                function onSummaryChanged(): void {
                    eine.neuLesen.start();
                }
                function onBodyChanged(): void {
                    eine.neuLesen.start();
                }
                function onUrgencyChanged(): void {
                    eine.neuLesen.start();
                }
                function onExpireTimeoutChanged(): void {
                    eine.neuLesen.start();
                }
                function onActionsChanged(): void {
                    eine.neuLesen.start();
                }
                function onClosed(grund: int): void {
                    eine.neuLesen.stop();
                    meldungen.liste = Logik.meldungZu(meldungen.liste, eine.nummer, grund === NotificationCloseReason.Dismissed);
                }
            }
        }
    }

    // The screen the owner looks at when the first popup comes; it stays there until all are gone.
    property ShellScreen schirm: null
    readonly property bool sichtbar: fenster.zeilen.length > 0
    onFensterChanged: Qt.callLater(gezeigt)
    onZeigenChanged: Qt.callLater(gezeigt)
    function gezeigt(): void {
        const neu = zeigen && !Daten.verborgen ? Logik.meldungenGezeigt(liste, fenster.zeilen.map(m => m.id)) : liste;
        if (neu !== liste)
            liste = neu;
    }
    onSichtbarChanged: if (sichtbar) schirm = Daten.schirmJetzt() ?? null
    readonly property bool zeigen: sichtbar && bereit && schirm !== null
    property bool bereit: true
    // Quickshell never shows a window again that lost its screen, so a new one is made, on a screen that is there.
    function umziehen(): void {
        umzug.start();
    }
    Timer { // not within the signal of the window that goes
        id: umzug
        interval: 200
        onTriggered: {
            meldungen.bereit = false;
            meldungen.schirm = Daten.schirmJetzt() ?? null;
            meldungen.bereit = true;
        }
    }
    Connections {
        target: Quickshell
        function onScreensChanged(): void {
            if (meldungen.sichtbar && !Quickshell.screens.includes(meldungen.schirm))
                meldungen.umziehen();
        }
    }

    // qmllint disable unresolved-type
    GlobalShortcut { // Super+^ (hyprland/bindings.nix)
        name: "meldungen"
        description: "Menü bei Meldungen auf und zu"
        onPressed: Daten.menue("meldungen")
    }
    GlobalShortcut { // Super+Shift+. : the popups go, the history stays
        name: "meldungen-zu"
        description: "Alle Meldungen schließen"
        onPressed: meldungen.alleZu()
    }
    // qmllint enable unresolved-type
}
