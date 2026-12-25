// A switch of the menu: both words side by side, the true one filled and bold. With the focus it has a second frame.
pragma ComponentBehavior: Bound

import QtQuick

Rectangle {
    id: schalter

    required property bool an
    required property color farbe
    property bool fokus: false
    signal geklickt(an: bool)

    width: haelften.width + 4
    height: 36
    radius: Konfig.rund
    color: Konfig.flaeche
    border.width: 2
    border.color: fokus ? Konfig.akzent : Konfig.leise

    Row {
        id: haelften
        x: 2
        y: 2
        Repeater {
            model: ["an", "aus"]
            Rectangle {
                id: haelfte
                required property string modelData
                required property int index
                readonly property bool gilt: schalter.an === (index === 0)
                width: wort.implicitWidth + 20
                height: schalter.height - 4
                radius: Math.max(0, Konfig.rund - 2)
                color: !gilt ? "transparent" : index === 0 ? schalter.farbe : Konfig.leise

                Text {
                    id: wort
                    anchors.centerIn: parent
                    text: haelfte.modelData
                    color: haelfte.gilt ? Konfig.grund : Konfig.leise
                    font.family: Konfig.schrift
                    font.pointSize: Konfig.schriftPt
                    font.bold: haelfte.gilt
                    textFormat: Text.PlainText
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: schalter.geklickt(haelfte.index === 0)
                }
            }
        }
    }
}
