// A slider from 0 to 100 for the mouse; the keys go through Menue.qml. It only shows `wert` and reports where it is dragged.
import QtQuick

Item {
    id: regler

    required property int wert
    required property color farbe
    signal bewegt(prozent: int)

    readonly property int griff: 14
    readonly property real weg: (width - griff) * Math.min(100, wert) / 100

    height: 36

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: 18
        radius: Konfig.rund
        color: Konfig.grund
        border.width: 2
        border.color: Konfig.leise
    }
    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: regler.weg + regler.griff / 2
        height: 18
        radius: Konfig.rund
        color: regler.farbe
    }
    Rectangle {
        x: regler.weg
        width: regler.griff
        height: parent.height
        radius: Konfig.rund
        color: Konfig.text
    }
    MouseArea {
        anchors.fill: parent
        function melde(x: real): void {
            regler.bewegt(Math.round(100 * Math.max(0, Math.min(1, (x - regler.griff / 2) / (width - regler.griff)))));
        }
        onPressed: maus => melde(maus.x)
        onPositionChanged: maus => melde(maus.x)
    }
}
