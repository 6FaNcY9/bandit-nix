"""Mocked BlueZ, NetworkManager and power profiles on the cage's system bus with invented devices and networks (tools/desktop-probe).

Every call to them lands in /probe/bluez.log and /probe/nm.log. The speaker always refuses to connect."""
import os
import subprocess
import sys

import dbus
import dbusmock

NM = "org.freedesktop.NetworkManager"
bus = dbus.bus.BusConnection(os.environ["DBUS_SYSTEM_BUS_ADDRESS"])


def starte(vorlage, name, log):
    mock = subprocess.Popen([sys.executable, "-m", "dbusmock", "--system", "--template", vorlage, "--logfile", log])
    for _ in range(100):
        if bus.name_has_owner(name):
            return mock
        mock.poll() is None or sys.exit("dbusmock ended")
        subprocess.run(["sleep", "0.05"], check=False)
    sys.exit(f"{name} did not come")


bluez = starte("bluez5", "org.bluez", "/probe/bluez.log")
blau = dbus.Interface(bus.get_object("org.bluez", "/org/bluez"), "org.bluez.Mock")
adapter = blau.AddAdapter("hci0", "laptop")
mock = dbus.Interface(bus.get_object("org.bluez", adapter), dbusmock.MOCK_IFACE)
mock.AddProperties("org.bluez.Adapter1", {"PowerState": "on", "DiscoveryFilter": ""})  # the template needs the second to search
for nr, (name, gekoppelt) in enumerate([("Kopfhörer", True), ("Maus", True), ("Lautsprecher Küche", True), ("Fernseher", False)], 1):
    adresse = f"00:00:5E:00:53:{nr:02X}"  # documentation range (RFC 7042)
    pfad = blau.AddDevice("hci0", adresse, name)
    if gekoppelt:
        blau.PairDevice("hci0", adresse)
    geraet = bus.get_object("org.bluez", pfad)
    if name == "Maus":
        dbus.Interface(geraet, dbusmock.MOCK_IFACE).AddProperties("org.bluez.Battery1", {"Percentage": dbus.Byte(80)})
        dbus.Interface(geraet, "org.bluez.Device1").Connect()
        blau.ConnectDevice("hci0", adresse)  # the first one does not set the property
    if name == "Lautsprecher Küche":
        dbus.Interface(geraet, dbusmock.MOCK_IFACE).AddMethod(
            "org.bluez.Device1", "Connect", "", "",
            'raise dbus.exceptions.DBusException("no answer", name="org.bluez.Error.Failed")')

starte("networkmanager", NM, "/probe/nm.log")
nm = dbus.Interface(bus.get_object(NM, "/org/freedesktop/NetworkManager"), dbusmock.MOCK_IFACE)
nm.AddMethod(NM, "GetAllDevices", "", "ao", "ret = self.GetDevices()")
nm.AddProperties(NM, {"ConnectivityCheckAvailable": False, "ConnectivityCheckEnabled": False})
wlan = nm.AddWiFiDevice("wlan0", "wlan0", 30)
dbus.Interface(bus.get_object(NM, wlan), dbusmock.MOCK_IFACE).AddMethod(
    NM + ".Device", "Disconnect", "", "", f'self.SetDeviceDisconnected("{wlan}")')
OFFEN, PSK = 0, 0x100
netze = [("Heimnetz", 82, PSK), ("Werkstatt", 48, PSK), ("Bahnhof", 77, OFFEN), ("Gartenhaus", 71, PSK), ("Nachbar links", 52, PSK),
         ("Nachbar rechts", 44, PSK), ("Bäckerei", 41, OFFEN), ("Drucker im zweiten Stock hinten", 30, PSK), ("Lager", 25, PSK),
         ("Kiosk", 21, PSK), ("Turm", 18, PSK), ("Ufer", 12, PSK)]
punkte = {}
for nr, (name, staerke, schutz) in enumerate(netze, 1):
    punkte[name] = nm.AddAccessPoint(wlan, f"ap{nr}", name, f"00:00:5E:00:53:{nr + 16:02X}", 2, 2437, 54000, staerke, schutz)
heim = nm.AddWiFiConnection(wlan, "heim", "Heimnetz", "wpa-psk")
nm.AddWiFiConnection(wlan, "werkstatt", "Werkstatt", "wpa-psk")
nm.AddActiveConnection([wlan], heim, punkte["Heimnetz"], "heim", 2)
starte("upower_power_profiles_daemon", "org.freedesktop.UPower.PowerProfiles", "/probe/strom.log")
print("bereit", flush=True)
bluez.wait()
