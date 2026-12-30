// The menu of the ports, under the bar: a table of what listens on this laptop, and the details of the line with the focus. Its
// data come from tools/leiste-ports.py every two seconds; lines, words and keys are decided in logik.js (portsZeilen, portsTaste).
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "logik.js" as Logik

// Quickshell creates the real window for the platform
PanelWindow { // qmllint disable uncreatable-type
    id: menue

    property var zustand: Logik.portsStart()
    readonly property var daten: Daten.ports
    readonly property var zeilen: daten ? Logik.portsZeilen(daten, zustand) : []
    readonly property var vorn: zeilen[Logik.portsFokus(zustand, zeilen)]
    readonly property var sicht: Logik.portsSicht(zustand, zeilen, platz)
    readonly property int platz: Math.max(3, Math.floor(liste.height / zeilenHoehe))
    readonly property int zeilenHoehe: 34
    readonly property int rand: 22
    readonly property real ch: mass.advanceWidth
    readonly property int zeichen: Logik.PORT_SPALTEN.reduce((s, k) => s + k.n, 0)

    function taste(name: string): void {
        folge(Logik.portsTaste(zustand, name, zeilen, platz));
    }
    function folge(r: var): void {
        zustand = r.z;
        if (r.tat)
            Daten.portsTun(r.tat);
    }
    function farbe(rolle: string): color {
        return ({text: Konfig.text, leise: Konfig.leise, achtung: Konfig.achtung})[rolle] ?? Konfig.bedeutung[rolle];
    }

    screen: Daten.portsSchirm
    WlrLayershell.namespace: "leiste-menue-ports" // hypr-screenshot waits for every leiste-menue
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusiveZone: 0
    anchors {
        top: true
        right: true
        bottom: true
    }
    implicitWidth: Math.min(Math.ceil(zeichen * ch) + 2 * rand, screen.width) // qmllint disable missing-property
    color: "transparent"

    TextMetrics { // the font is monospaced
        id: mass
        text: "0"
        font.family: Konfig.schrift
        font.pointSize: Konfig.schriftPt
    }

    component Schrift: Text {
        color: Konfig.text
        font.family: Konfig.schrift
        font.pointSize: Konfig.schriftPt
        textFormat: Text.PlainText
        elide: Text.ElideRight
    }
    component Strich: Rectangle {
        x: menue.rand
        width: parent.width - 2 * menue.rand
        height: 2
        color: Konfig.flaeche
    }
    // the cells of one line, or the heads of the columns
    component Zellen: Row {
        id: zellen
        required property var werte // [{text, farbe, fett}]
        x: menue.rand
        height: parent.height
        Repeater {
            model: Logik.PORT_SPALTEN
            Schrift {
                required property var modelData
                required property int index
                readonly property var zelle: zellen.werte[index] ?? ({text: "", farbe: "leise"})
                width: modelData.n * menue.ch
                height: zellen.height
                rightPadding: modelData.zahl ? 0 : menue.ch
                leftPadding: index > 0 && Logik.PORT_SPALTEN[index - 1].zahl && !modelData.zahl ? menue.ch : 0
                horizontalAlignment: modelData.zahl ? Text.AlignRight : Text.AlignLeft
                verticalAlignment: Text.AlignVCenter
                text: zelle.text
                color: menue.farbe(zelle.farbe)
                font.bold: zelle.fett ?? false
            }
        }
    }
    component Zeile: Rectangle {
        id: zeile
        required property var modelData
        readonly property bool fokus: menue.vorn?.id === modelData.id
        readonly property bool gruppe: modelData.art === "gruppe"
        readonly property color nummernFarbe: gruppe ? Konfig.flaechenFarbe(modelData.nr) : Konfig.leise
        x: 8
        width: parent?.width - 16
        height: menue.zeilenHoehe
        radius: Konfig.rund
        color: fokus ? Konfig.flaeche : "transparent"
        border.width: fokus ? 2 : 0
        border.color: Konfig.akzent

        Zeichen {
            x: menue.rand - zeile.x
            anchors.verticalCenter: parent.verticalCenter
            visible: art !== ""
            art: zeile.modelData.zeichen ?? ""
            farbe: art === "punkt" ? Konfig.bedeutung.gut : Konfig.leise
        }
        Zellen {
            x: menue.rand - zeile.x
            visible: zeile.modelData.art === "port"
            werte: zeile.modelData.zellen ?? []
        }
        Rectangle {
            x: menue.rand - zeile.x
            anchors.verticalCenter: parent.verticalCenter
            visible: zeile.gruppe
            width: 26
            height: 26
            radius: Konfig.rund
            color: zeile.modelData.offen ? zeile.nummernFarbe : "transparent"
            border.width: 2
            border.color: zeile.nummernFarbe
            Schrift {
                anchors.centerIn: parent
                text: zeile.modelData.nr ?? ""
                color: zeile.modelData.offen ? Konfig.grund : zeile.nummernFarbe
                font.bold: true
            }
        }
        Schrift {
            id: titel
            x: menue.rand - zeile.x + 3 * menue.ch
            anchors.verticalCenter: parent.verticalCenter
            text: zeile.modelData.titel ?? ""
            color: zeile.gruppe ? Konfig.text : Konfig.leise
            font.bold: zeile.gruppe
        }
        Schrift {
            anchors.left: titel.right
            anchors.leftMargin: 2 * menue.ch
            anchors.verticalCenter: parent.verticalCenter
            visible: zeile.gruppe
            text: zeile.modelData.zustand ?? ""
            color: zeile.modelData.achtung ? Konfig.achtung : Konfig.leise
        }
        Schrift {
            anchors.right: parent.right
            anchors.rightMargin: menue.rand - zeile.x
            anchors.verticalCenter: parent.verticalCenter
            visible: zeile.gruppe
            text: zeile.modelData.offen ? "zu" : "auf"
            color: Konfig.leise
        }
        MouseArea {
            anchors.fill: parent
            onClicked: menue.folge(Logik.portsKlick(menue.zustand, zeile.modelData.id, menue.zeilen, menue.platz))
        }
    }

    HyprlandFocusGrab { // a click beside the menu closes it; the bars still get their clicks
        active: true
        windows: [menue].concat(Daten.leisten, Daten.meldungsFenster ?? [])
        onCleared: Daten.portsOffen = false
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
                [Qt.Key_PageUp]: "seitehoch",
                [Qt.Key_PageDown]: "seiterunter",
                [Qt.Key_Home]: "pos1",
                [Qt.Key_End]: "ende",
                [Qt.Key_Return]: "enter",
                [Qt.Key_Enter]: "enter"
            })[ereignis.key] ?? (/^[1-4]$/.test(ereignis.text) ? ereignis.text : "");
            ereignis.accepted = true;
            if (ereignis.key === Qt.Key_Escape)
                Daten.portsOffen = false;
            else if (name && !(ereignis.isAutoRepeat && name === "enter"))
                menue.taste(name);
        }

        Schrift {
            id: titel
            x: menue.rand
            y: 14
            text: "Ports"
            font.bold: true
        }
        Schrift {
            anchors.left: titel.right
            anchors.leftMargin: 2 * menue.ch
            anchors.right: seitWann.left
            y: titel.y
            text: menue.daten ? Logik.portsKopf(menue.daten) : ""
        }
        Schrift {
            id: seitWann
            anchors.right: parent.right
            anchors.rightMargin: menue.rand
            y: titel.y
            text: !menue.daten || menue.daten.fehler ? "" : menue.daten.ohneEreignisse ? "kurze Verbindungen fehlen" : "gezählt seit " + Logik.portsAb(menue.daten)
            color: menue.daten?.ohneEreignisse ? Konfig.achtung : Konfig.leise
        }
        Strich {
            id: strichOben
            y: titel.y + titel.height + 12
        }
        Item {
            id: kopf
            y: strichOben.y + 4
            width: parent.width
            height: menue.zeilenHoehe
            Zellen {
                werte: Logik.PORT_SPALTEN.map(s => ({text: s.titel, farbe: "leise"}))
            }
        }
        Item {
            id: liste
            anchors.top: kopf.bottom
            anchors.bottom: strichMitte.top
            anchors.bottomMargin: 6
            width: parent.width
            clip: true

            Column {
                width: parent.width
                Repeater {
                    model: menue.sicht
                    Zeile {}
                }
            }
            Schrift {
                x: menue.rand + 3 * menue.ch
                y: 8
                visible: menue.zeilen.length === 0
                text: Daten.portsFehler ? "Die Messung läuft nicht. Neuer Versuch in 3 s." : !menue.daten ? "liest …" : menue.daten.fehler ? "ss antwortet nicht. Neuer Versuch läuft." : "Kein Programm wartet auf Verbindungen."
                color: Daten.portsFehler || menue.daten?.fehler ? Konfig.fehler : Konfig.leise
            }
            WheelHandler {
                property real rest: 0 // a touchpad sends many small steps
                onWheel: rad => {
                    rest += rad.angleDelta.y;
                    if (Math.abs(rest) >= 120) {
                        menue.taste(rest > 0 ? "radhoch" : "radrunter");
                        rest = 0;
                    }
                }
            }
        }
        Strich {
            id: strichMitte
            anchors.bottom: detail.top
            anchors.bottomMargin: 10
        }
        Column {
            id: detail
            x: menue.rand
            width: parent.width - 2 * menue.rand
            height: Logik.PORT_DETAIL * 29
            anchors.bottom: strichUnten.top
            anchors.bottomMargin: 8
            Repeater {
                model: Logik.portsDetail(menue.vorn, menue.daten)
                Row {
                    id: absatz
                    required property var modelData
                    required property int index
                    height: 29
                    Schrift {
                        id: wort
                        width: absatz.index === 0 ? implicitWidth + 2 * menue.ch : 11 * menue.ch
                        text: absatz.modelData.wort
                        color: absatz.index === 0 ? Konfig.akzent : Konfig.leise
                        font.bold: absatz.index === 0
                    }
                    Schrift {
                        width: detail.width - wort.width
                        text: absatz.modelData.text
                        color: menue.farbe(absatz.modelData.farbe)
                        font.bold: absatz.index === 0
                    }
                }
            }
        }
        Strich {
            id: strichUnten
            anchors.bottom: knoepfe.top
            anchors.bottomMargin: 12
        }
        Schrift {
            anchors.left: parent.left
            anchors.leftMargin: menue.rand
            anchors.right: knoepfe.left
            anchors.verticalCenter: knoepfe.verticalCenter
            text: "↑ ↓ wählen · ← → Knopf · Enter löst aus · 1–4 Gruppe · Esc zu"
            color: Konfig.leise
            font.pointSize: Konfig.schriftPt * 0.8
        }
        Row {
            id: knoepfe
            anchors.right: parent.right
            anchors.rightMargin: menue.rand
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 14
            spacing: 12
            Repeater {
                model: Logik.portsKnoepfe(menue.vorn)
                MenueKnopf {
                    required property var modelData
                    required property int index
                    wort: modelData.wort
                    fokus: index === menue.zustand.spalte
                    onGeklickt: menue.folge(Logik.portsDruck(menue.zustand, modelData.tat))
                }
            }
        }
    }
}
