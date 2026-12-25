// A row of buttons from a JSON list. The model is the list of ids only, so a changed text does not rebuild the buttons
// (a click in progress would be lost).
pragma ComponentBehavior: Bound

import QtQuick

Row {
    id: reihe

    required property string json
    required property real zeichenBreite
    readonly property var liste: JSON.parse(json)
    readonly property string ids: liste.map(k => k.id).join(" ")

    Repeater {
        model: reihe.ids === "" ? [] : reihe.ids.split(" ")

        Knopf {
            id: knopf

            required property string modelData
            // gone from the list, but not yet from the model
            readonly property var leer: ({links: 0, rechts: 0, nach: 0, art: "", zeichen: "", wort: "", wert: ""})

            height: reihe.height
            zeichenBreite: reihe.zeichenBreite
            knopfDaten: reihe.liste.find(k => k.id === knopf.modelData) ?? knopf.leer
        }
    }
}
