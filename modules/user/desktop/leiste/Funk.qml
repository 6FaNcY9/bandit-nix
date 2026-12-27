// Bluetooth, WLAN and VPN for the menu: listens to BlueZ and NetworkManager and does what the owner clicked or typed, never
// anything on its own. How it looks is decided in logik.js (bereiche). Passwords: NetworkManager and its agent handle them.
pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Networking
import "logik.js" as Logik

Singleton {
    id: funk

    property int bereich: 0 // the open section (Menue.qml); 0 also while the menu is closed
    property var fehler: ({}) // id -> true: the last attempt failed; forgotten when the menu closes

    readonly property var daten: ({
        verborgen: Daten.verborgen,
        meldungen: Konfig.meldungen ? {liste: Meldungen.liste, ruhe: Meldungen.ruhe, jetzt: Daten.jetzt} : null,
        kopiert: Daten.kopiert,
        programme: Programme.daten,
        system: Daten.system,
        lan: Daten.netz.lan ?? "",
        tailscale: Daten.netz.tailscale ?? "",
        bluetooth: adapter === null ? null : {
            an: adapter.enabled,
            gesperrt: adapter.state === BluetoothAdapterState.Blocked,
            sucht: btSuche,
            // qmllint disable missing-property
            geraete: adapter.devices.values.map(g => ({
                id: g.dbusPath,
                name: g.deviceName === "" && !g.paired ? "" : g.name, // BlueZ puts the address where a name is missing
                verbunden: g.connected,
                gekoppelt: g.paired,
                lauf: g.pairing || g.state === BluetoothDeviceState.Connecting ? "verbindet" : g.state === BluetoothDeviceState.Disconnecting ? "trennt" : "",
                akku: g.batteryAvailable ? Math.round(g.battery * 100) : null,
                fehler: fehler[g.dbusPath] ?? false
            }))
            // qmllint enable missing-property
        },
        wlan: wlan === null ? null : {
            an: Networking.wifiEnabled,
            gesperrt: !Networking.wifiHardwareEnabled,
            // qmllint disable missing-property
            netze: wlan.networks.values.map(n => ({
                name: n.name,
                staerke: n.signalStrength,
                verbunden: n.connected,
                bekannt: n.known,
                offen: n.security === WifiSecurityType.Open || n.security === WifiSecurityType.Owe,
                lauf: n.state === ConnectionState.Connecting || (n.name === wlanZiel && !n.connected) ? "verbindet" : n.state === ConnectionState.Disconnecting ? "trennt" : "",
                fehler: fehler[n.name] ?? false
            }))
            // qmllint enable missing-property
        },
        vpn: vpnListe.map(v => {
            const wunsch = vpnWunsch[v.id] ?? v.zustand; // nmcli needs a moment
            return {
                id: v.id,
                name: v.name,
                verbunden: v.zustand === "an",
                lauf: wunsch === v.zustand ? (/^(an|aus)$/.test(wunsch) ? "" : wunsch) : wunsch === "an" ? "verbindet" : "trennt",
                fehler: fehler[v.id] ?? false
            };
        })
    })

    function tun(was: string, wert: var): void {
        // qmllint disable missing-property
        const geraet = adapter?.devices.values.find(g => g.dbusPath === wert);
        const netz = wlan?.networks.values.find(n => n.name === wert);
        // qmllint enable missing-property
        switch (was) {
        case "btSchalter":
            btSuche = false;
            adapter.enabled = wert;
            break;
        case "btSuche":
            btSuche = wert;
            break;
        case "btAn":
            melde(wert, false);
            btZiel = wert;
            if (geraet?.paired)
                geraet.connect();
            else
                geraet?.pair(); // the rest follows in `geraete`
            break;
        case "btAus":
            btZiel = "";
            geraet?.disconnect();
            break;
        case "wlanSchalter":
            wlanZiel = "";
            Networking.wifiEnabled = wert;
            break;
        case "wlanAn":
            melde(wert, false);
            wlanZiel = wert;
            wlanFrist.restart();
            netz?.connect();
            break;
        case "wlanAus":
            wlanZiel = "";
            netz?.disconnect();
            break;
        case "vpnAn":
        case "vpnAus":
            melde(wert, false);
            wuensche(wert, was === "vpnAn" ? "an" : "aus");
            vpnBefehl.createObject(funk, {
                uuid: wert,
                wunsch: vpnWunsch[wert],
                command: Konfig.befehle[was].concat(wert)
            });
            break;
        }
    }

    function melde(id: string, kaputt: bool): void {
        fehler = Object.assign({}, fehler, {[id]: kaputt});
    }

    Connections {
        target: Daten
        function onMenueOffenChanged(): void {
            if (Daten.menueOffen)
                return;
            funk.bereich = 0;
            funk.fehler = {};
        }
    }

    // ── Bluetooth ──
    readonly property BluetoothAdapter adapter: Bluetooth.defaultAdapter
    // for the bar: no name in it, so it is the same in stream mode
    readonly property var btKurz: {
        if (adapter === null)
            return null;
        // qmllint disable missing-property
        const da = adapter.devices.values.filter(g => g.connected);
        const mitAkku = da.find(g => g.batteryAvailable);
        return {an: adapter.enabled, verbunden: da.length, akku: mitAkku ? Math.round(mitAkku.battery * 100) : null};
        // qmllint enable missing-property
    }
    property string btZiel: "" // the device the owner wants connected, until it is or failed
    property bool btSuche: false
    property bool btGestartet: false // the running search is ours; another program's search is left alone

    onBereichChanged: if (bereich !== 3) btSuche = false
    onBtSucheChanged: {
        if (!btSuche) {
            sucheEnden();
        } else if (adapter && !adapter.discovering) {
            btGestartet = true;
            adapter.discovering = true;
        }
    }
    function sucheEnden(): void {
        if (btGestartet && adapter?.discovering) {
            btGestartet = false;
            adapter.discovering = false;
        }
    }
    Connections {
        target: funk.adapter
        function onDiscoveringChanged(): void { // the answer to the start can come after the menu was closed
            if (!funk.btSuche)
                funk.sucheEnden();
        }
    }
    Instantiator {
        model: funk.adapter?.devices ?? null
        QtObject {
            id: geraet
            required property BluetoothDevice modelData
            readonly property string pfad: modelData.dbusPath
            readonly property int zustand: modelData.state
            readonly property bool gekoppelt: modelData.paired
            readonly property bool koppelt: modelData.pairing
            property int vorher: BluetoothDeviceState.Disconnected
            onZustandChanged: {
                if (pfad === funk.btZiel) {
                    if (zustand === BluetoothDeviceState.Connected)
                        funk.btZiel = "";
                    else if (zustand === BluetoothDeviceState.Disconnected && vorher === BluetoothDeviceState.Connecting)
                        kaputt();
                }
                vorher = zustand;
            }
            // a new device: "Verbinden" means pair, trust (so that it comes back by itself) and connect
            onGekoppeltChanged: {
                if (!gekoppelt || pfad !== funk.btZiel)
                    return;
                modelData.trusted = true;
                if (zustand === BluetoothDeviceState.Disconnected)
                    modelData.connect();
            }
            onKoppeltChanged: if (!koppelt) frist.restart()
            readonly property Timer frist: Timer { // "paired" may arrive after the answer
                interval: 1000
                onTriggered: if (!geraet.gekoppelt && geraet.pfad === funk.btZiel) geraet.kaputt()
            }
            function kaputt(): void {
                funk.btZiel = "";
                funk.melde(pfad, true);
            }
        }
    }

    // ── WLAN ──
    readonly property WifiDevice wlan: {
        const alle = Networking.devices.values.filter(d => d.type === DeviceType.Wifi); // qmllint disable missing-property
        return alle.find(d => d.connected) ?? alle.find(d => d.nmManaged) ?? alle[0] ?? null;
    }
    property string wlanZiel: "" // the network the owner wants, until NetworkManager says connected or failed

    Binding { // scan only while the section is open
        target: funk.wlan
        property: "scannerEnabled"
        value: funk.bereich === 4
        when: funk.wlan !== null
    }
    Timer { // NetworkManager refused: then no signal comes
        id: wlanFrist
        interval: 10000
        onTriggered: {
            if (funk.wlanZiel !== "")
                funk.melde(funk.wlanZiel, true);
            funk.wlanZiel = "";
        }
    }
    Instantiator {
        model: funk.wlan?.networks ?? null
        QtObject {
            id: netz
            required property WifiNetwork modelData
            readonly property int zustand: modelData.state
            property int vorher: ConnectionState.Disconnected
            onZustandChanged: {
                if (modelData.name === funk.wlanZiel) {
                    wlanFrist.stop(); // it has begun; from here on the state tells
                    if (zustand === ConnectionState.Connected)
                        funk.wlanZiel = "";
                    else if (zustand === ConnectionState.Disconnected && vorher === ConnectionState.Connecting)
                        kaputt();
                }
                vorher = zustand;
            }
            function kaputt(): void {
                funk.wlanZiel = "";
                funk.melde(modelData.name, true);
            }
            readonly property Connections meldung: Connections {
                target: netz.modelData
                function onConnectionFailed(): void {
                    if (netz.modelData.name === funk.wlanZiel)
                        netz.kaputt();
                }
            }
        }
    }

    // ── VPN: Quickshell knows no VPN, so nmcli lists and switches; the watcher only says that something changed ──
    property var vpnListe: []
    property var vpnWunsch: ({}) // uuid -> "an" | "aus" while a command runs

    function wuensche(uuid: string, wunsch: string): void {
        vpnWunsch = Object.assign({}, vpnWunsch, {[uuid]: wunsch || undefined});
    }

    Component {
        id: vpnBefehl
        Process {
            required property string uuid
            required property string wunsch
            running: true
            onExited: code => { // qmllint disable signal-handler-parameters
                if (funk.vpnWunsch[uuid] === wunsch) { // else the owner has changed his mind meanwhile
                    funk.wuensche(uuid, "");
                    funk.melde(uuid, code !== 0);
                }
                vpnHolen.los();
                destroy();
            }
        }
    }
    Abfrage {
        id: vpnHolen
        command: Konfig.befehle.vpnListe
        onAntwort: text => funk.vpnListe = Logik.vpnLesen(text)
    }
    Timer { // not restarted by further changes
        id: vpnBald
        interval: 200
        running: true
        onTriggered: vpnHolen.los()
    }
    Process {
        id: vpnWaechter
        running: true
        command: Konfig.befehle.vpnWaechter
        stdout: SplitParser {
            onRead: vpnBald.start()
        }
        onRunningChanged: if (!running) vpnNeu.start()
    }
    Timer { // the watcher died: what happened meanwhile is unknown, so ask too
        id: vpnNeu
        interval: 10000
        onTriggered: {
            vpnWaechter.running = true;
            vpnHolen.los();
        }
    }
}
