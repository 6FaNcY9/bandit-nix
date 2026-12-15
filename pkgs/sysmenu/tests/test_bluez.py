"""BlueZ client against python-dbusmock's bluez5 template on a private system bus."""

import asyncio
import subprocess

import dbusmock
from dbus_fast import BusType, DBusError, Message, MessageType
from dbus_fast.aio import MessageBus

from sysmenu.bluez import AGENT_PATH, DEVICE, Agent, BlueZ

MAC = "11:22:33:44:55:66"
PATH = "/org/bluez/hci0/dev_" + MAC.replace(":", "_")


class FakeUI:
    def __init__(self, answer):
        self.answer, self.asked, self.shown, self.text = answer, [], [], "123456"

    async def ask(self, text):
        self.asked.append(text)
        return self.answer

    async def ask_text(self, text):
        self.asked.append(text)
        return self.text if self.answer else None

    def show(self, text):
        self.shown.append(text)

    def cancel(self):
        pass


class BlueZMockTest(dbusmock.DBusTestCase):
    @classmethod
    def setUpClass(cls):
        cls.start_system_bus()

    def setUp(self):
        self.p_mock, self.obj = self.spawn_server_template("bluez5", {}, stdout=subprocess.DEVNULL)
        self.obj.AddAdapter("hci0", "bandit", dbus_interface="org.bluez.Mock")
        self.obj.AddDevice("hci0", MAC, "G309", dbus_interface="org.bluez.Mock")

    def tearDown(self):
        self.p_mock.terminate()
        self.p_mock.wait()

    def test_model_signals_and_actions(self):
        async def run():
            changes = []
            bz = BlueZ(lambda *a: changes.append(a))
            await bz.start()
            self.assertEqual(bz.adapter[0], "/org/bluez/hci0")
            self.assertEqual(bz.devices()[PATH]["Alias"], "G309")
            await bz.connect(PATH)
            for _ in range(50):
                if bz.devices()[PATH].get("Connected"):
                    break
                await asyncio.sleep(0.02)
            self.assertTrue(bz.devices()[PATH]["Connected"])
            self.assertIn((PATH, DEVICE, {"Connected": True}, False), changes)
            with self.assertRaises(DBusError) as err:
                await bz.connect(PATH)  # the mock refuses a second connect
            self.assertEqual(err.exception.type, "org.bluez.Error.AlreadyConnected")
            await bz.disconnect(PATH)
            await bz.remove(PATH)
            for _ in range(50):
                if PATH not in bz.devices():
                    break
                await asyncio.sleep(0.02)
            self.assertNotIn(PATH, bz.devices())
            bz.bus.disconnect()

        asyncio.run(run())

    def test_pair_registers_agent_per_call(self):
        """Agent registered for one Pair() and gone after it: a second pair must not hit AlreadyExists."""

        async def run():
            bz = BlueZ()
            await bz.start()
            await bz.pair(PATH, FakeUI(True))
            with self.assertRaises(DBusError) as err:
                await bz.pair(PATH, FakeUI(True))
            self.assertEqual(err.exception.text, "Device already paired")  # from Pair, not RegisterAgent
            bz.bus.export(AGENT_PATH, Agent(FakeUI(True), bz))  # path is free again
            bz.bus.disconnect()

        asyncio.run(run())

    def test_scan_without_adapter_is_a_dbus_error(self):
        async def run():
            bz = BlueZ()
            await bz.start()
            self.obj.RemoveAdapterWithDevices("hci0", dbus_interface="org.bluez.Mock")
            for _ in range(50):
                if not bz.adapter[0]:
                    break
                await asyncio.sleep(0.02)
            with self.assertRaises(DBusError) as err:
                await bz.scan(True)
            self.assertEqual(err.exception.type, "org.bluez.Error.NotReady")
            bz.bus.disconnect()

        asyncio.run(run())

    def test_agent_answers_over_dbus(self):
        """BlueZ calls the agent; a yes passes, a no is org.bluez.Error.Rejected."""

        async def run():
            for answer in (True, False):
                server = await MessageBus(bus_type=BusType.SYSTEM).connect()
                bz = BlueZ()
                bz.objects = {PATH: {DEVICE: {"Alias": "K6"}}}
                ui = FakeUI(answer)
                server.export(AGENT_PATH, Agent(ui, bz))
                client = await MessageBus(bus_type=BusType.SYSTEM).connect()
                reply = await client.call(
                    Message(
                        destination=server.unique_name,
                        path=AGENT_PATH,
                        interface="org.bluez.Agent1",
                        member="RequestConfirmation",
                        signature="ou",
                        body=[PATH, 42],
                    )
                )
                self.assertIn("K6 den Code 000042", ui.asked[0])
                if answer:
                    self.assertEqual(reply.message_type, MessageType.METHOD_RETURN)
                else:
                    self.assertEqual(reply.error_name, "org.bluez.Error.Rejected")
                reply = await client.call(
                    Message(
                        destination=server.unique_name,
                        path=AGENT_PATH,
                        interface="org.bluez.Agent1",
                        member="RequestPasskey",
                        signature="o",
                        body=[PATH],
                    )
                )
                if answer:
                    self.assertEqual(reply.body, [123456])
                else:
                    self.assertEqual(reply.error_name, "org.bluez.Error.Rejected")
                await client.call(
                    Message(
                        destination=server.unique_name,
                        path=AGENT_PATH,
                        interface="org.bluez.Agent1",
                        member="DisplayPasskey",
                        signature="ouq",
                        body=[PATH, 1234, 2],
                    )
                )
                self.assertEqual(ui.shown, ["Tippe 001234 + Enter auf K6  (2 getippt)"])
                reply = await client.call(
                    Message(
                        destination=server.unique_name,
                        path=AGENT_PATH,
                        interface="org.bluez.Agent1",
                        member="AuthorizeService",
                        signature="os",
                        body=[PATH, "0000110b-0000-1000-8000-00805f9b34fb"],
                    )
                )
                self.assertEqual(reply.error_name, "org.bluez.Error.Rejected")  # incoming: not ours
                ui.text, ui.answer = "1234567", True  # more than 6 digits is no passkey
                reply = await client.call(
                    Message(
                        destination=server.unique_name,
                        path=AGENT_PATH,
                        interface="org.bluez.Agent1",
                        member="RequestPasskey",
                        signature="o",
                        body=[PATH],
                    )
                )
                self.assertEqual(reply.error_name, "org.bluez.Error.Rejected")
                server.disconnect()
                client.disconnect()

        asyncio.run(run())
