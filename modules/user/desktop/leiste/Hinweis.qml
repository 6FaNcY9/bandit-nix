// The bar's own short answer (Daten.sagen), at the top in the middle: beside the popups of the notifications and the menu, and
// without anything to click. It never takes the keyboard.
import QtQuick
import Quickshell
import Quickshell.Wayland

// Quickshell creates the real window for the platform
PanelWindow { // qmllint disable uncreatable-type
    screen: Daten.hinweisSchirm
    WlrLayershell.namespace: "leiste-hinweis"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusiveZone: 0
    anchors.top: true // qmllint disable missing-property unresolved-type
    margins.top: 8 // qmllint disable missing-property unresolved-type
    implicitWidth: wort.implicitWidth + 48
    implicitHeight: wort.implicitHeight + 24
    color: "transparent"
    mask: Region {} // clicks go to the window below

    Rectangle {
        anchors.fill: parent
        radius: Konfig.rund
        color: Konfig.grund
        border.width: 2
        border.color: Konfig.akzent
        Text {
            id: wort
            anchors.centerIn: parent
            text: Daten.hinweis
            textFormat: Text.PlainText
            color: Konfig.text
            font.family: Konfig.schrift
            font.pointSize: Konfig.schriftPt
        }
    }
}
