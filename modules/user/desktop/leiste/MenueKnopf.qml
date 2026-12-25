// A button of the menu: a word in a frame. With the focus it is filled and bold.
import QtQuick

Rectangle {
    id: knopf

    required property string wort
    property bool fokus: false
    signal geklickt

    width: wortText.implicitWidth + 24
    height: 36
    radius: Konfig.rund
    color: fokus ? Konfig.akzent : Konfig.flaeche
    border.width: 2
    border.color: fokus ? Konfig.akzent : Konfig.leise

    Text {
        id: wortText
        anchors.centerIn: parent
        text: knopf.wort
        color: knopf.fokus ? Konfig.grund : Konfig.text
        font.family: Konfig.schrift
        font.pointSize: Konfig.schriftPt
        font.bold: knopf.fokus
        textFormat: Text.PlainText
    }
    MouseArea {
        anchors.fill: parent
        onClicked: knopf.geklickt()
    }
}
