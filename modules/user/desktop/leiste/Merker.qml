// A flag file: exists or not. Until the answer is there, `weg` is false: the bar then hides the IPs.
import QtQuick
import Quickshell.Io

FileView {
    property bool da: false
    property bool weg: false

    watchChanges: true
    printErrors: false
    onFileChanged: {
        weg = false;
        reload();
    }
    onLoaded: {
        da = true;
        weg = false;
    }
    onLoadFailed: fehler => {
        da = false;
        weg = fehler === FileViewError.FileNotFound;
    }
}
