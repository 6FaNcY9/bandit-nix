// A data command: los() runs it (once more when it is still running) and hands over its output. One that hangs is killed after
// 15 seconds and the old data stays; without that no change would ever be read again.
import QtQuick
import Quickshell.Io

Process {
    id: abfrage

    property bool nochmal: false
    signal antwort(text: string)
    readonly property Timer frist: Timer {
        interval: 15000
        running: abfrage.running
        onTriggered: abfrage.signal(9)
    }

    function los(): void {
        if (running)
            nochmal = true;
        else
            running = true;
    }

    stdout: StdioCollector {
        onStreamFinished: abfrage.antwort(text)
    }
    onExited: {
        if (nochmal) {
            nochmal = false;
            Qt.callLater(los);
        }
    }
}
