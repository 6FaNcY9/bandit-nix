// The bar on top of one screen: windows on the left, session, state and clock on the right.
import QtQuick
import Quickshell
import Quickshell.Wayland
import "logik.js" as Logik

// Quickshell creates the real window for the platform
PanelWindow { // qmllint disable uncreatable-type
    id: leiste

    required property ShellScreen modelData

    screen: modelData
    WlrLayershell.namespace: "leiste"
    anchors {
        top: true
        left: true
        right: true
    }
    implicitHeight: 42
    color: Konfig.grund

    Component.onCompleted: Daten.leisten = Daten.leisten.concat([leiste])
    Component.onDestruction: Daten.leisten = Daten.leisten.filter(l => l !== leiste)

    TextMetrics { // the font is monospaced
        id: mass
        text: "0"
        font.family: Konfig.schrift
        font.pointSize: Konfig.schriftPt
    }

    readonly property var zeilen: Logik.zeilen(JSON.parse(Daten.fenster), JSON.parse(Daten.rechts), width, mass.advanceWidth, Daten.anordnung)

    MouseArea { // under the buttons: a click beside them closes the menu
        anchors.fill: parent
        onClicked: {
            Daten.menueOffen = false;
            Daten.portsOffen = false;
        }
    }

    Reihe {
        x: Logik.RAND
        width: rechts.x - x
        height: parent.height
        clip: true
        zeichenBreite: rechts.zeichenBreite
        json: JSON.stringify(leiste.zeilen.links)
    }
    Reihe {
        id: rechts
        anchors.right: parent.right
        height: parent.height
        zeichenBreite: mass.advanceWidth
        json: JSON.stringify(leiste.zeilen.rechts)
    }
}
