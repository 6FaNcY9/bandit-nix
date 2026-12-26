"""Two invented programs in the background for the cage (tools/desktop-probe): each a tray icon (StatusNotifierItem) on the session
bus. "Dateiversand" has a click and a menu (dbusmenu) with a switch, a submenu and a line that is off; "Wolke" is like every program with libappindicator (rquickshare): only a menu, no click, and it does not say so.

"Dateiversand" brings its icon as a file in a folder of its own, as rquickshare does; "Wolke" names one no theme has.
What the shell calls lands in /probe/programm.log. They register again whenever a new host comes, as real programs do."""
import os
import struct
import zlib

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

SNI, MENUE, WAECHTER = "org.kde.StatusNotifierItem", "com.canonical.dbusmenu", "org.kde.StatusNotifierWatcher"
DBusGMainLoop(set_as_default=True)


def melde(text):
    with open("/probe/programm.log", "a", encoding="utf-8") as f:
        f.write(text + "\n")


def symbol(ordner, name):
    """a green square as a PNG"""
    def stueck(art, inhalt):
        return struct.pack(">I", len(inhalt)) + art + inhalt + struct.pack(">I", zlib.crc32(art + inhalt))
    os.makedirs(ordner, exist_ok=True)
    with open(f"{ordner}/{name}.png", "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + stueck(b"IHDR", struct.pack(">IIBBBBB", 32, 32, 8, 2, 0, 0, 0))
                + stueck(b"IDAT", zlib.compress((b"\0" + bytes((40, 200, 90)) * 32) * 32)) + stueck(b"IEND", b""))


class Menue(dbus.service.Object):
    def __init__(self, bus, name, zeilen):
        super().__init__(bus, "/Menue")
        self.name = name
        self.zeilen = zeilen  # id -> (properties, ids below it)

    def knoten(self, nr, tiefe):
        eigen, unten = self.zeilen[nr]
        kinder = [dbus.Struct(self.knoten(k, tiefe - 1), signature="ia{sv}av", variant_level=1) for k in unten] if tiefe else []
        return dbus.Int32(nr), dbus.Dictionary(eigen, signature="sv"), dbus.Array(kinder, signature="v")

    @dbus.service.method(MENUE, "iias", "u(ia{sv}av)")
    def GetLayout(self, nr, tiefe, _):
        return dbus.UInt32(1), dbus.Struct(self.knoten(int(nr), int(tiefe)), signature="ia{sv}av")

    @dbus.service.method(MENUE, "aias", "a(ia{sv})")
    def GetGroupProperties(self, ids, _):
        return [(i, dbus.Dictionary(self.zeilen[int(i)][0], signature="sv")) for i in ids]

    @dbus.service.method(MENUE, "i", "b")
    def AboutToShow(self, _):
        return False

    @dbus.service.method(MENUE, "isvu", "")
    def Event(self, nr, was, _daten, _zeit):
        if was == "clicked":
            melde(f"{self.name}: {self.zeilen[int(nr)][0]['label']}")

    @dbus.service.method(dbus.PROPERTIES_IFACE, "s", "a{sv}")
    def GetAll(self, _):
        return dbus.Dictionary({"Version": dbus.UInt32(3), "Status": "normal", "TextDirection": "ltr"}, signature="sv")

    @dbus.service.method(dbus.PROPERTIES_IFACE, "ss", "v")
    def Get(self, _, name):
        return self.GetAll("")[name]


class Programm(dbus.service.Object):
    def __init__(self, name, klick, zeilen, symbole=""):
        self.bus = dbus.bus.BusConnection(dbus.bus.BusConnection.TYPE_SESSION)
        super().__init__(self.bus, "/StatusNotifierItem")
        self.name, self.klick, self.symbole = name, klick, symbole
        self.menue = Menue(self.bus, name, zeilen)
        self.bus.watch_name_owner(WAECHTER, lambda wer: wer and self.anmelden())

    def anmelden(self):
        self.bus.call_async(WAECHTER, "/StatusNotifierWatcher", WAECHTER, "RegisterStatusNotifierItem", "s", (self.bus.get_unique_name(),),
                            None, lambda fehler: melde(f"{self.name}: {fehler}"))

    @dbus.service.method(SNI, "ii", "")
    def Activate(self, _x, _y):
        if not self.klick:
            raise dbus.DBusException("no such method", name="org.freedesktop.DBus.Error.UnknownMethod")
        melde(f"{self.name}: Klick")

    @dbus.service.method(dbus.PROPERTIES_IFACE, "s", "a{sv}")
    def GetAll(self, _):
        return dbus.Dictionary({
            "Id": self.name.lower(), "Title": self.name, "Status": "Active", "Category": "ApplicationStatus", "IconName": self.name.lower(), "IconThemePath": self.symbole,
            **({"ItemIsMenu": False} if self.klick else {}), "Menu": dbus.ObjectPath("/Menue")}, signature="sv")

    @dbus.service.method(dbus.PROPERTIES_IFACE, "ss", "v")
    def Get(self, _, name):
        return self.GetAll("")[name]


symbol("/tmp/symbole", "dateiversand")
programme = [
    Programm("Dateiversand", True, {
        0: ({"children-display": "submenu"}, [1, 2, 3, 4, 7]),
        1: ({"label": "Sichtbar für alle", "toggle-type": "checkmark", "toggle-state": dbus.Int32(1)}, []),
        2: ({"type": "separator"}, []),
        3: ({"label": "Letzter Empfang", "enabled": False}, []),
        4: ({"label": "Ordner", "children-display": "submenu"}, [5, 6]),
        5: ({"label": "Bilder"}, []),
        6: ({"label": "Downloads"}, []),
        7: ({"label": "Beenden"}, [])}, "/tmp/symbole"),
    Programm("Wolke", False, {0: ({"children-display": "submenu"}, [1]), 1: ({"label": "Jetzt abgleichen"}, [])}),
]
melde("bereit")
GLib.MainLoop().run()
