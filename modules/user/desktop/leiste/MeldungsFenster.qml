// The popups, top right under the bar: at most three, then one line with the number of the others. They never take the keyboard.
// With the menu open they stand beside it, so they cover none of its buttons.
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland

// Quickshell creates the real window for the platform
PanelWindow { // qmllint disable uncreatable-type
    id: fenster

    readonly property var daten: Meldungen.fenster
    readonly property string ids: daten.zeilen.map(m => m.id).join(" ")
    onIdsChanged: ruhig.restart()
    onClosed: Meldungen.umziehen()

    screen: Meldungen.schirm
    WlrLayershell.namespace: "leiste-meldungen"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusiveZone: 0
    anchors {
        top: true
        right: true
    }
    // qmllint disable missing-property
    margins {
        top: 8
        right: 8 + (Daten.menueOffen && Daten.menueSchirm === screen ? 760 : 0)
    }
    // qmllint enable missing-property
    implicitWidth: 520
    implicitHeight: Math.max(1, spalte.height)
    color: "transparent"

    Component.onCompleted: Daten.meldungsFenster = fenster
    Component.onDestruction: Daten.meldungsFenster = null

    Timer { // the popups have just moved: a click meant for another one does nothing
        id: ruhig
        interval: 300
        running: true
    }

    component Schrift: Text {
        color: Konfig.text
        font.family: Konfig.schrift
        font.pointSize: Konfig.schriftPt
        textFormat: Text.PlainText
        elide: Text.ElideRight
    }

    Column {
        id: spalte
        width: parent.width
        spacing: 8

        Repeater {
            model: ScriptModel { // compares the ids: a new one does not rebuild the others
                values: fenster.daten.zeilen.map(m => m.id)
            }
            Rectangle {
                id: meldung
                required property int modelData
                // gone from the list, but not yet from the model
                readonly property var daten: fenster.daten.zeilen.find(m => m.id === modelData) ?? ({dringend: false, leise: false, programm: "", titel: "", text: "", aktionen: []})

                width: spalte.width
                height: inhalt.height + 24
                radius: Konfig.rund
                color: Konfig.grund
                border.width: 2
                border.color: daten.dringend ? Konfig.achtung : daten.leise ? Konfig.leise : Konfig.akzent
                clip: true

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    // As with mako: left runs the default action (without one it only closes), right closes. In stream mode both
                    // only close: what the action opens would be on the shared screen.
                    onClicked: mouse => {
                        if (ruhig.running)
                            return;
                        if (mouse.button === Qt.RightButton || Daten.verborgen)
                            Meldungen.zu(meldung.modelData);
                        else
                            Meldungen.ausloesen(meldung.modelData, "default");
                    }
                }
                Column {
                    id: inhalt
                    x: 16
                    y: 12
                    width: parent.width - 32
                    spacing: 6

                    Row {
                        spacing: 10
                        Zeichen {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: meldung.daten.dringend
                            art: "dreieck"
                            farbe: Konfig.achtung
                        }
                        Schrift {
                            visible: meldung.daten.dringend
                            text: "Dringend"
                            font.bold: true
                        }
                        Schrift {
                            text: meldung.daten.programm
                            color: Konfig.leise
                        }
                    }
                    Schrift {
                        width: parent.width
                        visible: text !== ""
                        text: meldung.daten.titel
                        font.bold: true
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                    }
                    Schrift {
                        width: parent.width
                        visible: text !== ""
                        text: meldung.daten.text
                        color: meldung.daten.leise ? Konfig.leise : Konfig.text
                        wrapMode: Text.Wrap
                        maximumLineCount: 4
                    }
                    Flow {
                        width: parent.width
                        spacing: 12
                        visible: meldung.daten.aktionen.length > 0
                        Repeater {
                            model: ScriptModel {
                                values: meldung.daten.aktionen
                            }
                            MenueKnopf {
                                required property var modelData
                                wort: modelData.wort
                                onGeklickt: if (!ruhig.running) Meldungen.ausloesen(meldung.modelData, modelData.id)
                            }
                        }
                    }
                }
            }
        }
        Rectangle {
            visible: fenster.daten.mehr > 0
            width: spalte.width
            height: 40
            radius: Konfig.rund
            color: Konfig.grund
            border.width: 2
            border.color: Konfig.leise
            Schrift {
                x: 16
                anchors.verticalCenter: parent.verticalCenter
                text: fenster.daten.mehr + " weitere …"
            }
            MouseArea {
                anchors.fill: parent
                onClicked: if (!Daten.menueOffen) Daten.menue("meldungen")
            }
        }
    }
}
