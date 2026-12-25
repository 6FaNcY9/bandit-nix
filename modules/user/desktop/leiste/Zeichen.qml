// The signs of the bar as drawn shapes (16 x 16 units, from the mockup): dreieck = waits, warns or failed, frage = asks,
// punkt = works or connected, ring = rests or not connected.
import QtQuick
import QtQuick.Shapes

Shape {
    id: zeichen

    property string art
    property color farbe
    readonly property bool linie: art === "ring" || art === "frage"

    width: 15
    height: 15
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
        scale: Qt.size(15 / 16, 15 / 16)
        fillColor: zeichen.linie ? "transparent" : zeichen.farbe
        strokeColor: zeichen.farbe
        strokeWidth: zeichen.linie ? 2.4 : 1
        PathSvg {
            path: ({
                dreieck: "M8 1 15.5 15H.5z",
                punkt: "M2 8a6 6 0 1 0 12 0a6 6 0 1 0 -12 0z",
                ring: "M3 8a5 5 0 1 0 10 0a5 5 0 1 0 -10 0z",
                frage: "M4.5 5.5a3.5 3.5 0 1 1 5.2 3C8.6 9.2 8 9.8 8 11"
            })[zeichen.art] ?? ""
        }
    }
    ShapePath {
        scale: Qt.size(15 / 16, 15 / 16)
        fillColor: zeichen.farbe
        strokeColor: zeichen.farbe
        strokeWidth: 1
        PathSvg {
            path: zeichen.art === "frage" ? "M6.7 14.2a1.3 1.3 0 1 0 2.6 0a1.3 1.3 0 1 0 -2.6 0z" : ""
        }
    }
}
