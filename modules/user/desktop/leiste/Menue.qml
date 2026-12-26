// The one menu on the right, under the bar and above the windows: sound and brightness on top, the session's end at the
// bottom, the sections between them, of which at most one is open. Keys and lines are decided in logik.js (menueTaste, bereiche).
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets
import "logik.js" as Logik

// Quickshell creates the real window for the platform
PanelWindow { // qmllint disable uncreatable-type
    id: menue

    property var zustand: Logik.menueStart()
    readonly property var sitzungen: Daten.sitzungenDa ? Daten.sitzungen : null
    property var reihe: null // the places in the list of sessions, from its first opening until the menu closes
    readonly property var bereiche: Logik.bereiche(Object.assign({sitzungen: sitzungen, reihe: reihe, jetzt: Daten.jetzt}, Funk.daten), zustand.offen, zustand.seite, zustand.tag)
    readonly property var da: ({ausgaben: Daten.ausgaben.length, licht: Daten.licht !== null, bereiche: bereiche, bedenkzeit: bedenkzeit.running})
    readonly property string nummern: bereiche.map(b => b.nr).join(" ") // as text: only another number rebuilds the sections
    readonly property string frage: zustand.frage
    readonly property string fokus: Logik.menueFokus(zustand, da)
    readonly property int rand: 24
    readonly property int wortBreite: 82
    readonly property int reglerBreite: 440

    function taste(name: string): void {
        folge(Logik.menueTaste(zustand, name, da));
    }
    function klick(zeile: string, i: int): void {
        folge(Logik.menueKlick(zustand, zeile, i, da));
    }
    function folge(r: var): void {
        zustand = r.z;
        if (r.tat)
            Daten.menueTun(r.tat);
    }

    onFrageChanged: bedenkzeit.restart()
    onZustandChanged: {
        Funk.bereich = zustand.offen;
        if (zustand.offen === 1 && !reihe)
            reihe = Logik.sitzungsReihe([], sitzungen);
    }
    onSitzungenChanged: if (reihe) reihe = Logik.sitzungsReihe(reihe, sitzungen)
    Component.onCompleted: if (Daten.menueStartBereich) zustand = Logik.menueBei(Daten.menueStartBereich, da)

    screen: Daten.menueSchirm
    WlrLayershell.namespace: "leiste-menue"
    WlrLayershell.layer: WlrLayer.Overlay // also above a fullscreen window
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusiveZone: 0
    anchors {
        top: true
        right: true
        bottom: true
    }
    implicitWidth: 760
    color: "transparent"

    Timer {
        id: bedenkzeit
        interval: 500
    }

    TextMetrics {
        id: stummBreite
        text: "Ton an"
        font.family: Konfig.schrift
        font.pointSize: Konfig.schriftPt
    }

    component Schrift: Text {
        color: Konfig.text
        font.family: Konfig.schrift
        font.pointSize: Konfig.schriftPt
        textFormat: Text.PlainText
    }
    component Strich: Rectangle {
        x: menue.rand
        width: parent.width - 2 * menue.rand
        height: 2
        color: Konfig.flaeche
    }
    // A line of the menu. With the focus it has a frame and a brighter ground.
    component Zeile: Rectangle {
        id: zeile
        required property string name
        property bool rahmen: true
        readonly property bool fokus: menue.fokus === name
        x: menue.rand - 14
        width: parent.width - 2 * x
        height: 48
        radius: Konfig.rund
        color: fokus && rahmen ? Konfig.flaeche : "transparent"
        border.width: fokus && rahmen ? 2 : 0
        border.color: Konfig.akzent
    }
    component Knoepfe: Row {
        id: knoepfe
        required property string zeile
        readonly property string frage: zeile === "fuss" || zeile === menue.fokus ? menue.zustand.frage : ""
        spacing: 12
        Repeater {
            model: Logik.menueKnoepfe(knoepfe.zeile, knoepfe.frage, Daten.ausgaben.length, menue.bereiche).map(k => k.wort)
            MenueKnopf {
                required property string modelData
                required property int index
                wort: modelData
                fokus: menue.fokus === knoepfe.zeile && menue.zustand.spalte === index
                onGeklickt: menue.klick(knoepfe.zeile, index)
            }
        }
    }

    // One line of an open section: sign, name, state in words, and its buttons or its switch on the right. A session has a
    // second line of text instead, and its digit in front while the digits mean sessions.
    component BereichsZeile: Zeile {
        id: punkt
        required property color farbe
        // gone from the list, but not yet from the model
        readonly property var daten: menue.bereiche.reduce((s, b) => s ?? b.zeilen.find(z => z.id === name), undefined) ?? ({punkt: "", text: "", zustand: "", fehler: false, schalter: null, unten: null, ganz: false, unter: false, bild: "", nummer: "", zu: null, knoepfe: []})
        readonly property bool doppelt: daten.unten !== null
        readonly property bool gefragt: fokus && menue.zustand.frage === "zu" && daten.zu !== null
        readonly property int links: daten.unter ? 90 : 64
        readonly property int mitte: daten.unten || gefragt ? 20 : height / 2 // of the first line of text
        height: doppelt ? 62 : 46

        MouseArea {
            anchors.fill: parent
            enabled: punkt.daten.ganz || (punkt.doppelt && !punkt.gefragt)
            acceptedButtons: punkt.daten.ganz ? Qt.LeftButton | Qt.RightButton : Qt.LeftButton
            onClicked: maus => menue.klick(punkt.name, maus.button === Qt.RightButton ? punkt.daten.knoepfe.length - 1 : 0)
        }
        Schrift {
            x: 26
            y: punkt.mitte - height / 2
            visible: Logik.inSitzungen(menue.fokus)
            text: punkt.daten.nummer
            font.bold: true
        }
        Zeichen {
            id: zeichen
            x: punkt.links
            y: punkt.mitte - height / 2
            visible: art !== ""
            art: punkt.daten.punkt
            farbe: punkt.daten.fehler ? Konfig.fehler : art === "punkt" ? (punkt.doppelt ? Konfig.flaechen[1] : punkt.farbe) : // a session that works is green, the accent is for the focus
                art === "dreieck" || art === "frage" ? Konfig.achtung : Konfig.leise
        }
        IconImage { // of a program in the background
            id: bild
            x: punkt.links
            y: punkt.mitte - height / 2
            implicitSize: 24
            visible: status === Image.Ready
            source: punkt.daten.bild
        }
        Schrift {
            id: bezeichnung
            x: punkt.links + (bild.visible ? 34 : zeichen.visible ? 25 : 0)
            width: Math.min(implicitWidth, rechts.x - 14 - x - (wort.text === "" ? 0 : wort.implicitWidth + 20))
            y: punkt.mitte - height / 2
            text: punkt.daten.text
            elide: Text.ElideRight
        }
        Schrift {
            id: wort
            anchors.left: bezeichnung.right
            anchors.leftMargin: 20
            y: punkt.mitte - height / 2
            text: punkt.daten.zustand
            color: punkt.daten.fehler ? Konfig.fehler : Konfig.leise
        }
        Schrift {
            x: bezeichnung.x
            y: 45 - height / 2
            width: rechts.x - 14 - x
            visible: punkt.doppelt
            text: punkt.gefragt ? punkt.daten.zu.frage : punkt.daten.unten ?? ""
            color: punkt.gefragt ? Konfig.text : Konfig.leise
            font.bold: punkt.gefragt
            font.pointSize: Konfig.schriftPt * 0.8
            elide: Text.ElideRight
        }
        Item {
            id: rechts
            anchors.right: parent.right
            anchors.rightMargin: 14
            width: punkt.gefragt ? knoepfe.width : punkt.doppelt ? 0 : punkt.daten.schalter === null ? knoepfe.width : schalter.width
            height: parent.height
            Knoepfe {
                id: knoepfe
                zeile: punkt.name
                visible: punkt.gefragt || (punkt.daten.schalter === null && !punkt.doppelt)
                anchors.verticalCenter: parent.verticalCenter
            }
            MenueSchalter {
                id: schalter
                visible: punkt.daten.schalter !== null
                anchors.verticalCenter: parent.verticalCenter
                an: punkt.daten.schalter ?? false
                farbe: punkt.farbe
                fokus: punkt.fokus
                onGeklickt: an => {
                    menue.zustand = Logik.menueGehe(menue.zustand, punkt.name, 0);
                    menue.taste(an ? "an" : "aus");
                }
            }
        }
    }
    // A section: its head with number, name and state, below it the lines while it is open.
    component Bereich: Rectangle {
        id: bereich
        required property int nr
        readonly property var daten: menue.bereiche.find(b => b.nr === nr) ?? ({titel: "", zustand: "", zeilen: []})
        readonly property bool offen: menue.zustand.offen === nr
        readonly property color farbe: Konfig.flaechenFarbe(nr)
        x: 2
        width: parent.width - 4
        height: inhalt.height + (offen ? 8 : 0)
        color: offen ? Konfig.flaeche : "transparent"

        Column {
            id: inhalt
            x: -bereich.x
            width: bereich.parent.width

            Zeile {
                id: kopf
                name: "b" + bereich.nr
                height: 52
                MouseArea {
                    anchors.fill: parent
                    onClicked: menue.klick(kopf.name, 0)
                }
                Rectangle {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: 34
                    height: 34
                    radius: Konfig.rund
                    color: bereich.offen ? bereich.farbe : "transparent"
                    border.width: 2
                    border.color: bereich.farbe
                    Schrift {
                        anchors.centerIn: parent
                        text: bereich.nr
                        color: bereich.offen ? Konfig.grund : bereich.farbe
                        font.bold: true
                    }
                }
                Schrift {
                    x: 64
                    anchors.verticalCenter: parent.verticalCenter
                    text: bereich.daten.titel
                    font.bold: true
                }
                Schrift {
                    x: 264
                    width: aufZu.x - 14 - x
                    anchors.verticalCenter: parent.verticalCenter
                    text: bereich.daten.zustand
                    color: Konfig.leise
                    elide: Text.ElideRight
                }
                Schrift {
                    id: aufZu
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: bereich.offen ? "zu" : "auf"
                    color: Konfig.leise
                }
            }
            Repeater {
                model: ScriptModel { // compares the ids: a changed list does not rebuild the lines that stay
                    values: bereich.daten.zeilen.map(z => z.id)
                }
                BereichsZeile {
                    required property string modelData
                    name: modelData
                    farbe: bereich.farbe
                }
            }
            Column { // the month
                x: 64
                Repeater {
                    model: bereich.daten.wochen ? [Logik.WOCHENTAGE.map(t => ({tag: t, heute: false, wahl: false, kopf: true}))].concat(bereich.daten.wochen) : []
                    Row {
                        id: woche
                        required property var modelData
                        Repeater {
                            model: woche.modelData
                            Rectangle {
                                id: tag
                                required property var modelData
                                width: 64
                                height: 38
                                radius: Konfig.rund
                                color: modelData.wahl ? bereich.farbe : flaeche.containsMouse ? Konfig.grund : "transparent"
                                border.width: modelData.heute ? 2 : 0
                                border.color: Konfig.akzent
                                Schrift {
                                    anchors.centerIn: parent
                                    text: tag.modelData.tag
                                    color: tag.modelData.kopf ? Konfig.leise : tag.modelData.wahl ? Konfig.grund : Konfig.text
                                    font.bold: tag.modelData.heute || tag.modelData.wahl
                                }
                                MouseArea {
                                    id: flaeche
                                    anchors.fill: parent
                                    enabled: !tag.modelData.kopf && tag.modelData.tag !== ""
                                    hoverEnabled: enabled
                                    onClicked: menue.zustand = Logik.kalenderTag(menue.zustand, menue.zustand.seite, Number(tag.modelData.tag))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    HyprlandFocusGrab { // a click beside the menu closes it; the bars still get their clicks
        active: true
        windows: [menue].concat(Daten.leisten, Daten.meldungsFenster ?? [])
        onCleared: Daten.menueOffen = false
    }

    Rectangle {
        anchors.fill: parent
        focus: true
        color: Konfig.grund
        radius: Konfig.rund
        border.width: 2
        border.color: Konfig.akzent

        Keys.onPressed: ereignis => {
            const name = ({
                [Qt.Key_Left]: "links",
                [Qt.Key_Right]: "rechts",
                [Qt.Key_Up]: "hoch",
                [Qt.Key_Down]: "runter",
                [Qt.Key_Home]: "pos1",
                [Qt.Key_Delete]: "entf",
                [Qt.Key_Return]: "enter",
                [Qt.Key_Enter]: "enter",
                [Qt.Key_M]: "stumm"
            })[ereignis.key] ?? (/^[0-9]$/.test(ereignis.text) ? ereignis.text : "");
            ereignis.accepted = true;
            if (ereignis.key === Qt.Key_Escape)
                Daten.menueOffen = false;
            else if (name && !(ereignis.isAutoRepeat && (name === "enter" || name === "stumm"))) // a held Enter must not answer the question
                menue.taste(name);
        }

        Column {
            id: oben
            y: 14
            width: parent.width

            Zeile {
                name: "ton"
                Schrift {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Ton"
                    font.bold: true
                }
                Regler {
                    x: 14 + menue.wortBreite
                    width: menue.reglerBreite
                    anchors.verticalCenter: parent.verticalCenter
                    wert: Daten.tonProzent
                    farbe: Daten.tonStumm ? Konfig.leise : Konfig.flaechen[3]
                    onBewegt: prozent => {
                        menue.zustand = Logik.menueGehe(menue.zustand, "ton", 0);
                        Daten.tonSetzen(prozent);
                    }
                }
                Schrift {
                    anchors.right: stumm.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: !Daten.tonDa ? "–" : Daten.tonStumm ? "stumm" : Daten.tonProzent + "%"
                }
                MenueKnopf {
                    id: stumm
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: stummBreite.advanceWidth + 24 // the same for both words, so nothing moves
                    wort: Daten.tonStumm ? "Ton an" : "Stumm"
                    onGeklickt: menue.klick("ton", 0)
                }
            }
            Zeile {
                name: "ausgabe"
                MouseArea { // the whole line switches, not only its button
                    anchors.fill: parent
                    enabled: Daten.ausgaben.length > 1
                    onClicked: menue.klick("ausgabe", 0)
                }
                Schrift {
                    x: 14 + menue.wortBreite
                    width: ausgabe.x - x - 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Ausgabe: " + Daten.ausgabe
                    color: Konfig.leise
                    elide: Text.ElideRight
                }
                Knoepfe {
                    id: ausgabe
                    zeile: "ausgabe"
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
            Zeile {
                name: "hell"
                visible: Daten.licht !== null
                Schrift {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Hell"
                    font.bold: true
                }
                Regler {
                    x: 14 + menue.wortBreite
                    width: menue.reglerBreite
                    anchors.verticalCenter: parent.verticalCenter
                    wert: Daten.licht ?? 0
                    farbe: Konfig.flaechen[1]
                    onBewegt: prozent => {
                        menue.zustand = Logik.menueGehe(menue.zustand, "hell", 0);
                        Daten.lichtSetzen(Math.max(5, prozent));
                    }
                }
                Schrift {
                    x: parent.width - 14 - stumm.width - 12 - width
                    anchors.verticalCenter: parent.verticalCenter
                    text: Daten.licht + "%"
                }
            }
        }
        Strich {
            id: strichOben
            y: oben.y + oben.height + 12
        }
        Column {
            y: strichOben.y + 2
            width: parent.width
            Repeater {
                model: menue.nummern.split(" ").map(Number)
                Column {
                    id: platz
                    required property int modelData
                    width: parent.width
                    Bereich {
                        nr: platz.modelData
                    }
                    Strich {}
                }
            }
        }

        Schrift {
            x: menue.rand
            anchors.bottom: strich.top
            anchors.bottomMargin: 12
            text: Logik.menueHinweis(menue.fokus)
            color: Konfig.leise
            font.pointSize: Konfig.schriftPt * 0.8
        }
        Strich {
            id: strich
            anchors.bottom: fuss.top
            anchors.bottomMargin: 8
        }
        Zeile {
            id: fuss
            name: "fuss"
            rahmen: false // here the button itself shows the focus
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 10

            Zeichen {
                id: fragezeichen
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                visible: Logik.menueFrage(menue.zustand.frage) !== ""
                art: "frage"
                farbe: Konfig.text
            }
            Schrift {
                anchors.left: fragezeichen.right
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: Logik.menueFrage(menue.zustand.frage)
                font.bold: true
            }
            Knoepfe {
                zeile: "fuss"
                anchors.right: parent.right
                anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
}
