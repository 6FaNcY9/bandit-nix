"""bt-menu UI flows with Textual's pilot and a fake BlueZ (no D-Bus)."""

import asyncio
import os
import shutil
import unittest

from dbus_fast import DBusError
from textual.widgets import DataTable, RichLog

from sysmenu.bluez import ADAPTER, BATTERY, DEVICE, BlueZ
from sysmenu.bt import BtMenu


def dev(name, mac, icon, **kw):
    return {"Alias": name, "Address": mac, "Icon": icon, "AddressType": "public", "UUIDs": [], **kw}


class FakeBlueZ(BlueZ):
    """The owner's five paired devices plus one stranger nearby; connect to the K6 times out."""

    def __init__(self):
        super().__init__()
        self.bus = object()  # marks it as started
        self.calls = []
        h = "/org/bluez/hci0"
        self.objects = {
            h: {ADAPTER: {"Powered": True, "Pairable": True, "Discovering": False, "Modalias": "usb:v0E8Dp0717d0100"}},
            h + "/dev_1": {
                DEVICE: dev(
                    "Buds3 Pro", "AA:00:00:00:00:01", "audio-headphones", Paired=True, Trusted=True, Connected=True
                ),
                BATTERY: {"Percentage": 80},
            },
            h + "/dev_2": {
                DEVICE: dev("Keychron K6", "DC:2C:26:EA:35:8F", "input-keyboard", Paired=True, Trusted=True)
            },
            h + "/dev_3": {
                DEVICE: dev("G309", "AA:00:00:00:00:03", "input-mouse", Paired=True, Trusted=True),
                BATTERY: {"Percentage": 15},
            },
            h + "/dev_4": {DEVICE: dev("Corsair Virtuoso XT", "AA:00:00:00:00:04", "audio-headset", Paired=True)},
            h + "/dev_5": {DEVICE: dev("Fresh 'n Rebel", "AA:00:00:00:00:05", "audio-headphones", Paired=True)},
            h + "/dev_6": {DEVICE: dev("AA-00-00-00-00-06", "AA:00:00:00:00:06", None, RSSI=-71)},
        }
        self.gate = asyncio.Event()

    async def connect(self, path):
        self.calls.append(("connect", path))
        await self.gate.wait()
        if path.endswith("dev_2"):
            raise DBusError("org.bluez.Error.Failed", "br-connection-page-timeout")
        self.objects[path][DEVICE]["Connected"] = True

    async def remove(self, path):
        self.calls.append(("remove", path))
        del self.objects[path]


def text(log: RichLog) -> str:
    return "\n".join(line.text for line in log.lines)


class UITest(unittest.IsolatedAsyncioTestCase):
    async def test_all_six_rows_visible_and_ordered(self):
        app = BtMenu(FakeBlueZ())
        async with app.run_test(size=(120, 32)) as pilot:
            await pilot.pause()
            t = app.query_one("#devs", DataTable)
            self.assertEqual(t.row_count, 6)
            # The table is as tall as its rows: header + 6, nothing hidden behind a scrollbar.
            self.assertEqual(t.size.height, 7)
            self.assertEqual(t.max_scroll_y, 0)
            names = [str(t.get_row_at(i)[1]) for i in range(6)]
            self.assertEqual(names[0], "Buds3 Pro")  # connected first
            self.assertEqual(names[-1], "(ohne Namen)")  # only seen nearby last
            if out := os.environ.get("BT_MENU_SCREENSHOT"):
                app.action_details()
                await pilot.pause()
                app.save_screenshot(out)

    async def test_connect_error_double_enter_and_remove_confirm(self):
        bz = FakeBlueZ()
        app = BtMenu(bz)
        async with app.run_test(size=(120, 32)) as pilot:
            t = app.query_one("#devs", DataTable)
            t.move_cursor(row=t.get_row_index("/org/bluez/hci0/dev_2"))
            await pilot.press("enter")
            await pilot.pause()
            self.assertIn("verbinde…", str(t.get_row("/org/bluez/hci0/dev_2")[3]))
            await pilot.press("enter")  # ignored while it runs
            await pilot.pause()
            self.assertEqual(len(bz.calls), 1)
            bz.gate.set()
            await pilot.pause(0.1)
            log = text(app.query_one("#events", RichLog))
            self.assertIn("Keychron K6      ✗ antwortet nicht (Page Timeout)", log)
            self.assertIn("aus, zu weit weg", log)
            self.assertIn("✗ antwortet nicht", str(t.get_row("/org/bluez/hci0/dev_2")[3]))
            # x asks first; n keeps the device, x then y removes it.
            await pilot.press("x", "n")
            await pilot.pause()
            self.assertEqual(t.row_count, 6)
            await pilot.press("x")
            await pilot.pause()
            self.assertIn("entfernen", str(app.query_one("#prompt").render()))
            await pilot.press("y")
            await pilot.pause(0.1)
            self.assertEqual(bz.calls[-1], ("remove", "/org/bluez/hci0/dev_2"))
            self.assertEqual(t.row_count, 5)

    async def test_raw_toggle(self):
        app = BtMenu(FakeBlueZ())
        async with app.run_test(size=(120, 32)) as pilot:
            await pilot.press("r")
            self.assertEqual(app.query_one("#logs").current, "raw")
            await pilot.press("r")
            self.assertEqual(app.query_one("#logs").current, "events")

    async def test_no_adapter_scan_keeps_window(self):
        bz = FakeBlueZ()
        del bz.objects["/org/bluez/hci0"]
        app = BtMenu(bz)
        async with app.run_test(size=(120, 32)) as pilot:
            await pilot.press("s")
            await pilot.pause(0.1)
            self.assertTrue(app.is_running)
            self.assertIn("✗ Suche: Bluetooth aus oder gesperrt", text(app.query_one("#events", RichLog)))

    async def test_hidden_question_cannot_be_answered(self):
        bz = FakeBlueZ()
        app = BtMenu(bz)
        async with app.run_test(size=(120, 32)) as pilot:
            await pilot.press("x")
            app.hide()  # e.g. a pairing ended and cleared the prompt line
            await pilot.press("y")
            await pilot.pause(0.1)
            self.assertEqual(bz.calls, [])
            # One agent question at a time: a second one is rejected, the first still waits.
            first = asyncio.ensure_future(app.ask("eins?"))
            await pilot.pause()
            self.assertFalse(await app.ask("zwei?"))
            await pilot.press("y")
            self.assertTrue(await first)

    async def test_log_errors_are_shown(self):
        app = BtMenu(FakeBlueZ(), log_cmd="/nonexistent/bt-log")
        async with app.run_test(size=(120, 32)) as pilot:
            await pilot.pause(0.2)
            self.assertIn("bt-log startet nicht", text(app.query_one("#events", RichLog)))
        app = BtMenu(FakeBlueZ(), log_cmd=shutil.which("true"))
        async with app.run_test(size=(120, 32)) as pilot:
            await pilot.pause(0.3)
            self.assertIn("bt-log beendet", text(app.query_one("#events", RichLog)))
