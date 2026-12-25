// A data command: los() runs it (once more when it is still running) and hands over its output.
import QtQuick
import Quickshell.Io

Process {
    id: abfrage

    property bool nochmal: false
    signal antwort(text: string)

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
