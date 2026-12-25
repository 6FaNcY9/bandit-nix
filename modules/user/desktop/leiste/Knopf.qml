// One button of the bar, as wide as logik.js says; the click area is as high as the bar and includes the gap on the right.
pragma ComponentBehavior: Bound

import QtQuick
import "logik.js" as Logik

Item {
    id: knopf

    required property var knopfDaten
    required property real zeichenBreite
    readonly property string art: knopfDaten.art
    readonly property color flaechenFarbe: Konfig.flaechenFarbe(knopfDaten.flaeche ?? 0)
    readonly property color farbe: art === "ruf" ? Konfig.grund : art === "flaeche" ? flaechenFarbe : art === "leise" ? Konfig.leise : Konfig.text

    readonly property color bedeutung: Konfig.bedeutung[knopfDaten.farbe] ?? Konfig.leise
    readonly property bool tut: (knopfDaten.klick ?? []).length > 0

    width: Logik.breite(knopfDaten, zeichenBreite)

    component Wort: Text {
        anchors.verticalCenter: parent.verticalCenter
        color: knopf.farbe
        font.family: Konfig.schrift
        font.pointSize: Konfig.schriftPt
        font.bold: knopf.art === "ruf" || knopf.art === "flaeche" || knopf.art === "aktiv"
        textFormat: Text.PlainText
    }

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: knopf.width - knopf.knopfDaten.nach
        height: 32
        radius: Konfig.rund
        visible: knopf.art !== "flaeche" && knopf.tut && !knopf.knopfDaten.schlicht // without a click it is plain text
        color: knopf.art === "ruf" ? Konfig.achtung : Konfig.flaeche
        border.width: 2
        border.color: ({aktiv: knopf.knopfDaten.flaeche ? knopf.flaechenFarbe : Konfig.text, achtung: Konfig.achtung, fehler: Konfig.fehler})[knopf.art] ?? color
    }

    Row {
        x: knopf.knopfDaten.links
        height: parent.height

        Zeichen {
            anchors.verticalCenter: parent.verticalCenter
            visible: art !== ""
            art: knopf.knopfDaten.zeichen
            farbe: ({achtung: Konfig.achtung, fehler: Konfig.fehler})[knopf.art] ?? (knopf.knopfDaten.farbe ? knopf.bedeutung : knopf.farbe)
        }
        Item {
            width: Logik.ZEICHEN_ABSTAND
            height: 1
            visible: knopf.knopfDaten.zeichen !== ""
        }
        Wort {
            visible: text !== ""
            text: knopf.knopfDaten.wort
            color: knopf.bedeutung
            rightPadding: Logik.WORT_ABSTAND
        }
        Wort {
            text: knopf.knopfDaten.wert
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onClicked: maus => Daten.tun(maus.button === Qt.MiddleButton ? knopf.knopfDaten.mitte : knopf.knopfDaten.klick)
    }
}
