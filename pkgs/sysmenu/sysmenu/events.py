"""Pure helpers for bt-menu: error table, bt-log line translator, small formatters."""

import json
import re
from dataclasses import dataclass

MAC = r"(?:[0-9A-F]{2}:){5}[0-9A-F]{2}"
ANSI = re.compile(r"\x1b\[[0-9;]*m")

# (pattern on the raw error, short text, hint what to do); first match wins.
ERRORS = [
    (
        r"page-timeout|Page Timeout",
        "antwortet nicht (Page Timeout)",
        "aus, zu weit weg oder mit anderem Gerät verbunden",
    ),
    (r"Host is down", "Host is down", "Gerät aus oder auf anderem Kanal"),
    (r"abort-by-local", "sendet nicht", "schläft oder nicht im Kopplungsmodus"),
    (r"InProgress", "läuft schon", "bitte warten"),
    (
        r"Authentication(Failed|Rejected|Canceled|Timeout)|Pair device failed|Error\.Rejected|Error\.Canceled",
        "Kopplung abgelehnt",
        "am Gerät Kopplungsmodus starten, hier x und neu p",
    ),
    (r"profile-unavailable|Protocol not available", "kein Profil", "Ton-Dienst prüfen (WirePlumber)"),
    (r"rfkill|NotReady|Not Powered", "Bluetooth aus oder gesperrt", "Flugmodus aus?"),
    (r"AlreadyExists", "schon gekoppelt", ""),
    (r"AlreadyConnected", "schon verbunden", ""),
    (r"NotConnected", "nicht verbunden", ""),
    (r"DoesNotExist|UnknownObject", "Gerät nicht mehr da", "neu suchen (s)"),
    (r"NoReply|Timeout was reached|timed out", "keine Antwort", "nochmal versuchen"),
    (r"Connection timeout|Connection Timeout", "Signal weg", "außer Reichweite?"),
]


def explain(raw: str) -> tuple[str, str]:
    """Raw BlueZ/HCI error text -> (short, hint). Unknown errors keep their raw text."""
    for pat, short, hint in ERRORS:
        if re.search(pat, raw):
            return short, hint
    return raw.strip()[:60], ""


@dataclass
class Event:
    addr: str | None  # device MAC, None for adapter-wide events
    text: str
    level: str  # ok | work | warn | err | info
    hint: str = ""


class Translator:
    """Turns compact bt-log lines ("HH:MM:SS TAG  text") into human events.

    Only what a person needs: failed connects, daemon errors, abnormal disconnects.
    Successful states come from D-Bus, not from here.
    """

    def __init__(self):
        self.header = ""  # last HCI/MGMT header line
        self.status = ""  # failed Status seen under a connect header
        self.addr = None

    def feed(self, line: str) -> list[Event]:
        line = ANSI.sub("", line).rstrip()
        m = re.match(r"\d\d:\d\d:\d\d (.{5}) (.*)$", line)  # bt-log pads the tag to 5
        if not m:
            return []
        tag, text = m.group(1).strip(), m.group(2)
        if tag == "HCI":
            return self._hci(text)
        if tag in ("BLUEZ", "KERN") and re.search(
            r"fail|error|timeout|abort|blocked|refused|host is down", text, re.IGNORECASE
        ):
            addr = re.search(MAC, text)
            msg = re.sub(r"^\S+\.c:\S+\(\) ", "", text)  # drop "src/profile.c:ext_connect() "
            short, hint = explain(msg)
            # Kernel noise is a warning; the daemon's errors are real errors.
            return [Event(addr and addr.group(0), "✗ " + short, "err" if tag == "BLUEZ" else "warn", hint)]
        return []

    def _flush(self) -> list[Event]:
        out = []
        if self.status:
            short, hint = explain(self.status)
            out.append(Event(self.addr, "✗ " + short, "err", hint))
        self.status, self.addr = "", None
        return out

    def _hci(self, text: str) -> list[Event]:
        if not text.startswith(" "):  # a header: SEND/RECV/MGMT ...
            out = self._flush()
            self.header = text
            return out
        text = text.strip()
        connect = re.search(r"Connect(ion)? Complete|Connect Failed", self.header)
        if text.startswith("Status:") and connect:
            self.status = text.removeprefix("Status: ")
            return self._flush() if self.addr else []
        addr = re.search(MAC, text)
        if addr and re.match(r"((LE |BR/EDR )?Address|Peer address):", text):
            self.addr = addr.group(0)
            if "Device Disconnected" in self.header:
                return []
            return self._flush() if self.status else []
        # Normal ends (user, other side) need no line: D-Bus already says "getrennt".
        if text.startswith("Reason:") and "Device Disconnected" in self.header and "timeout" in text.lower():
            short, hint = explain(text)
            return [Event(self.addr, "⚠ " + short, "warn", hint)]
        return []


# Bluetooth SIG 16-bit UUIDs -> short German names (only the ones seen on real devices).
UUIDS = {
    "1108": "Headset",
    "110a": "A2DP-Quelle",
    "110b": "A2DP (Musik)",
    "110c": "AVRCP-Ziel",
    "110e": "AVRCP (Tasten)",
    "1112": "Headset-AG",
    "111e": "HFP (Telefon)",
    "111f": "HFP-AG",
    "1124": "HID (Eingabe)",
    "1200": "PnP-Info",
    "1800": "GAP",
    "1801": "GATT",
    "180a": "Geräte-Info",
    "180f": "Akku",
    "1812": "HID über LE",
    "184e": "LE Audio (ASCS)",
    "184f": "LE Audio (BASS)",
    "1850": "LE Audio (PACS)",
}


def uuid_name(uuid: str) -> str:
    m = re.match(r"0000([0-9a-f]{4})-0000-1000-8000-00805f9b34fb$", uuid.lower())
    if not m:
        return uuid[:8]
    return UUIDS.get(m.group(1), "0x" + m.group(1))


# BlueZ Icon -> (nerd font glyph, short German type)
ICONS = {
    "input-mouse": ("󰍽", "Maus"),
    "input-keyboard": ("󰌌", "Tastatur"),
    "input-gaming": ("󰊴", "Gamepad"),
    "input-tablet": ("󰓶", "Tablet"),
    "audio-headset": ("󰋎", "Headset"),
    "audio-headphones": ("󰋋", "Kopfhörer"),
    "audio-card": ("󰓃", "Lautspr."),
    "phone": ("󰏲", "Handy"),
    "computer": ("󰟀", "PC"),
    "video-display": ("󰔂", "TV"),
}


def kind(icon: str | None) -> tuple[str, str]:
    return ICONS.get(icon or "", ("󰂯", "?"))


def rssi_bar(rssi: int | None) -> str:
    if rssi is None:
        return "—"
    level = 4 if rssi >= -55 else 3 if rssi >= -67 else 2 if rssi >= -80 else 1
    return "▂▄▆█"[:level].ljust(4, " ") + f" {rssi}"


def ago(seconds: float | None) -> str:
    if seconds is None:
        return "—"
    if seconds < 5:
        return "jetzt"
    if seconds < 90:
        return f"{int(seconds)}s"
    if seconds < 5400:
        return f"{int(seconds // 60)}m"
    return f"{int(seconds // 3600)}h"


# USB vendor ids of Bluetooth chips (Adapter1.Modalias "usb:v0E8Dp..."); 1d6b is BlueZ's own default: no chip info.
VENDORS = {
    "1d6b": "",
    "0e8d": "MediaTek",
    "8087": "Intel",
    "0bda": "Realtek",
    "0a12": "CSR",
    "0489": "Foxconn",
    "13d3": "IMC",
}


def chip(modalias: str | None) -> str:
    m = re.match(r"usb:v([0-9A-Fa-f]{4})", modalias or "")
    return VENDORS.get(m.group(1).lower(), "usb " + m.group(1)) if m else ""


def audio_from_pactl(sinks_json: str, addr: str) -> str | None:
    """`pactl -f json list sinks` -> "a2dp-sink · aac" for the device, None when it has no sink."""
    for sink in json.loads(sinks_json or "[]"):
        props = sink.get("properties", {})
        if props.get("api.bluez5.address", "").upper() == addr.upper():
            parts = [props.get("api.bluez5.profile"), props.get("api.bluez5.codec")]
            return " · ".join(p for p in parts if p) or None
    return None
