"""Event translation from bt-log lines (fixtures from a real btmon/journal run, addresses replaced)."""

import unittest

from sysmenu.events import Translator, audio_from_pactl, explain, rssi_bar, uuid_name

K6 = "DC:2C:26:EA:35:8F"


def feed(lines):
    t = Translator()
    return [e for line in lines for e in t.feed(line)]


class TranslatorTest(unittest.TestCase):
    def test_page_timeout_names_device_and_hint(self):
        ev = feed(
            [
                "19:04:20 HCI   SEND HCI Command: Create Connection (0x01|0x0005) plen 13",
                f"19:04:20 HCI     Address: {K6} (OUI DC-2C-26)",
                "19:04:25 HCI   RECV HCI Event: Connect Complete (0x03) plen 11",
                "19:04:25 HCI     \x1b[31m  Status: Page Timeout (0x04)\x1b[0m",
                f"19:04:25 HCI     Address: {K6} (OUI DC-2C-26)",
            ]
        )
        self.assertEqual(len(ev), 1)
        self.assertEqual((ev[0].addr, ev[0].text, ev[0].level), (K6, "✗ antwortet nicht (Page Timeout)", "err"))
        self.assertIn("aus", ev[0].hint)

    def test_le_failure_without_address_flushes_at_next_header(self):
        ev = feed(
            [
                "19:04:25 HCI   RECV LE Connection Complete (0x01)",
                "19:04:25 HCI     Status: Connection Failed to be Established (0x3e)",
                "19:04:26 HCI   SEND HCI Command: LE Set Scan Enable (0x08|0x000c) plen 2",
            ]
        )
        self.assertEqual([(e.addr, e.level) for e in ev], [(None, "err")])

    def test_success_and_command_acks_are_silent(self):
        self.assertEqual(
            feed(
                [
                    "19:04:30 HCI   MGMT Command: Add Device (0x0033) plen 8",
                    f"19:04:30 HCI     LE Address: {K6} (OUI DC-2C-26)",
                    "19:04:30 HCI   MGMT Event: Command Complete (0x0001) plen 10",
                    "19:04:31 HCI   RECV HCI Event: Connect Complete (0x03) plen 11",
                    f"19:04:31 HCI     Address: {K6} (OUI DC-2C-26)",
                    "19:04:31 BLUEZ Endpoint registered: sender=:1.57 path=/MediaEndpoint/A2DPSource/aac",
                    "19:04:31 KERN  Bluetooth: hci0: MediaTek firmware loaded",
                ]
            ),
            [],
        )

    def test_journal_host_is_down(self):
        (ev,) = feed(
            [f"19:05:00 BLUEZ profiles/input/device.c:control_connect_cb() connect to {K6}: Host is down (112)"]
        )
        self.assertEqual((ev.addr, ev.text, ev.level), (K6, "✗ Host is down", "err"))
        self.assertIn("Kanal", ev.hint)

    def test_journal_without_address_and_rfkill(self):
        (a,) = feed(["19:05:00 BLUEZ Pair device failed: Timeout (0x08)"])
        self.assertEqual((a.addr, a.text), (None, "✗ Kopplung abgelehnt"))
        (b,) = feed(["19:05:00 BLUEZ Failed to set mode: Blocked through rfkill (0x12)"])
        self.assertEqual(b.text, "✗ Bluetooth aus oder gesperrt")

    def test_disconnect_reason(self):
        lines = [
            "19:06:00 HCI   MGMT Event: Device Disconnected (0x000c) plen 8",
            f"19:06:00 HCI     BR/EDR Address: {K6} (OUI DC-2C-26)",
        ]
        self.assertEqual(feed(lines + ["19:06:00 HCI     Reason: Connection terminated by remote host (0x03)"]), [])
        (ev,) = feed(lines + ["19:06:00 HCI     Reason: Connection timeout (0x01)"])
        self.assertEqual((ev.addr, ev.text, ev.level), (K6, "⚠ Signal weg", "warn"))

    def test_garbage_is_ignored(self):
        self.assertEqual(feed(["", "Bluetooth monitor ver 5.87", "19:00:00 HCI   Bluetooth monitor ver 5.87"]), [])


class HelpersTest(unittest.TestCase):
    def test_explain(self):
        self.assertEqual(
            explain("org.bluez.Error.Failed br-connection-page-timeout")[0], "antwortet nicht (Page Timeout)"
        )
        self.assertEqual(explain("org.bluez.Error.InProgress In Progress"), ("läuft schon", "bitte warten"))
        self.assertEqual(explain("org.bluez.Error.Failed le-connection-abort-by-local")[0], "sendet nicht")
        self.assertEqual(explain("something new"), ("something new", ""))

    def test_formatters(self):
        self.assertEqual(rssi_bar(None), "—")
        self.assertEqual(rssi_bar(-50), "▂▄▆█ -50")
        self.assertEqual(rssi_bar(-90), "▂    -90")
        self.assertEqual(uuid_name("0000110b-0000-1000-8000-00805f9b34fb"), "A2DP (Musik)")
        self.assertEqual(uuid_name("0000fe2c-0000-1000-8000-00805f9b34fb"), "0xfe2c")

    def test_audio_from_pactl(self):
        sinks = (
            '[{"name":"x","properties":{"api.bluez5.address":"aa:bb:cc:dd:ee:ff",'
            '"api.bluez5.profile":"a2dp-sink","api.bluez5.codec":"aac"}},{"properties":{}}]'
        )
        self.assertEqual(audio_from_pactl(sinks, "AA:BB:CC:DD:EE:FF"), "a2dp-sink · aac")
        self.assertIsNone(audio_from_pactl(sinks, "11:22:33:44:55:66"))
        self.assertIsNone(audio_from_pactl("", "11:22:33:44:55:66"))
