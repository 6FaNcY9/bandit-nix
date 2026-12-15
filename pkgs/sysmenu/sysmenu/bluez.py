"""BlueZ over D-Bus (dbus-fast): object model, signals, actions, and a pairing agent."""
# ruff: noqa: F821  (dbus-fast reads D-Bus signatures from string annotations such as "o")

import re

from dbus_fast import BusType, DBusError, Message, MessageType, unpack_variants
from dbus_fast.aio import MessageBus
from dbus_fast.service import ServiceInterface, method
from dbus_fast.signature import Variant

BLUEZ = "org.bluez"
ADAPTER = "org.bluez.Adapter1"
DEVICE = "org.bluez.Device1"
BATTERY = "org.bluez.Battery1"
PROPS = "org.freedesktop.DBus.Properties"
OM = "org.freedesktop.DBus.ObjectManager"
AGENT_PATH = "/org/bandit/btmenu/agent"
AGENT_MANAGER = "org.bluez.AgentManager1"
AGENT_MANAGER_PATH = "/org/bluez"


class BlueZ:
    """Mirror of BlueZ's objects: {path: {interface: {prop: value}}}.

    on_change(path, interface, changed: dict, removed: bool) is called for every signal.
    """

    def __init__(self, on_change=None):
        self.objects: dict[str, dict[str, dict]] = {}
        self.on_change = on_change or (lambda *a: None)
        self.bus = None

    async def start(self, bus=None):
        self.bus = bus or await MessageBus(bus_type=BusType.SYSTEM).connect()
        for member in ("InterfacesAdded", "InterfacesRemoved"):
            await self._add_match(f"type='signal',sender='{BLUEZ}',interface='{OM}',member='{member}'")
        await self._add_match(f"type='signal',sender='{BLUEZ}',interface='{PROPS}',member='PropertiesChanged'")
        self.bus.add_message_handler(self._signal)
        reply = await self.call("/", OM, "GetManagedObjects")
        self.objects = unpack_variants(reply[0])

    async def _add_match(self, rule):
        await self.call(
            "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", "s", [rule], dest="org.freedesktop.DBus"
        )

    async def call(self, path, iface, member, sig="", body=(), dest=BLUEZ):
        reply = await self.bus.call(
            Message(destination=dest, path=path, interface=iface, member=member, signature=sig, body=list(body))
        )
        if reply.message_type == MessageType.ERROR:
            raise DBusError(reply.error_name, reply.body[0] if reply.body else "", reply=reply)
        return reply.body

    def _signal(self, msg):
        if msg.message_type != MessageType.SIGNAL:
            return
        if msg.member == "InterfacesAdded":
            path, ifaces = msg.body[0], unpack_variants(msg.body[1])
            self.objects.setdefault(path, {}).update(ifaces)
            for iface, props in ifaces.items():
                self.on_change(path, iface, props, False)
        elif msg.member == "InterfacesRemoved":
            path, ifaces = msg.body
            obj = self.objects.get(path, {})
            for iface in ifaces:
                obj.pop(iface, None)
                self.on_change(path, iface, {}, True)
            if not obj:
                self.objects.pop(path, None)
        elif msg.member == "PropertiesChanged" and msg.path in self.objects:
            iface, changed, invalid = msg.body
            changed = unpack_variants(changed)
            props = self.objects[msg.path].setdefault(iface, {})
            props.update(changed)
            for name in invalid:  # BlueZ drops RSSI this way when a device is no longer seen
                props.pop(name, None)
                changed[name] = None
            self.on_change(msg.path, iface, changed, False)

    # --- model ---------------------------------------------------------------

    @property
    def adapter(self) -> tuple[str | None, dict]:
        for path, ifaces in sorted(self.objects.items()):
            if ADAPTER in ifaces:
                return path, ifaces[ADAPTER]
        return None, {}

    def devices(self) -> dict[str, dict]:
        """path -> Device1 props plus "Battery" (Battery1.Percentage) when present."""
        out = {}
        for path, ifaces in self.objects.items():
            if DEVICE in ifaces:
                props = dict(ifaces[DEVICE])
                if BATTERY in ifaces:
                    props["Battery"] = ifaces[BATTERY].get("Percentage")
                out[path] = props
        return out

    # --- actions (each raises DBusError on failure) --------------------------

    async def connect(self, path):
        await self.call(path, DEVICE, "Connect")

    async def disconnect(self, path):
        await self.call(path, DEVICE, "Disconnect")

    async def pair(self, path, ui):
        # The agent lives only for this Pair(): browsing changes nothing in BlueZ, and it never
        # answers requests other devices start.
        self.bus.export(AGENT_PATH, Agent(ui, self))
        try:
            await self.call(AGENT_MANAGER_PATH, AGENT_MANAGER, "RegisterAgent", "os", [AGENT_PATH, "KeyboardDisplay"])
            try:
                await self.call(path, DEVICE, "Pair")
            finally:
                await self.call(AGENT_MANAGER_PATH, AGENT_MANAGER, "UnregisterAgent", "o", [AGENT_PATH])
        finally:
            self.bus.unexport(AGENT_PATH)

    async def set_trusted(self, path, value: bool):
        await self.call(path, PROPS, "Set", "ssv", [DEVICE, "Trusted", Variant("b", value)])

    async def remove(self, path):
        await self.call(path.rsplit("/", 1)[0], ADAPTER, "RemoveDevice", "o", [path])

    async def scan(self, on: bool):
        if not self.adapter[0]:
            raise DBusError("org.bluez.Error.NotReady", "kein Bluetooth-Adapter")
        # Discovery belongs to this D-Bus connection: BlueZ ends it when the app quits.
        await self.call(self.adapter[0], ADAPTER, "StartDiscovery" if on else "StopDiscovery")

    def name(self, path) -> str:
        dev = self.objects.get(path, {}).get(DEVICE, {})
        return dev.get("Alias") or dev.get("Address") or path.rsplit("/", 1)[-1]


class Agent(ServiceInterface):
    """org.bluez.Agent1 for this app's own Pair() calls (capability KeyboardDisplay).

    ui must provide: async ask(text) -> bool, async ask_text(text) -> str | None, show(text), cancel().
    """

    def __init__(self, ui, bz):
        super().__init__("org.bluez.Agent1")
        self.ui, self.bz = ui, bz

    def _reject(self):
        raise DBusError("org.bluez.Error.Rejected", "abgelehnt")

    @method()
    def Release(self):
        pass  # pair() unexports the agent itself

    @method()
    async def RequestPinCode(self, device: "o") -> "s":
        pin = await self.ui.ask_text(f"PIN für {self.bz.name(device)} eingeben")
        return pin if pin else self._reject()

    @method()
    def DisplayPinCode(self, device: "o", pincode: "s"):
        self.ui.show(f"PIN {pincode} auf {self.bz.name(device)} eingeben, dann Enter")

    @method()
    async def RequestPasskey(self, device: "o") -> "u":
        key = await self.ui.ask_text(f"Zahlencode für {self.bz.name(device)} eingeben")
        if not key or not re.fullmatch(r"[0-9]{1,6}", key):
            self._reject()
        return int(key)

    @method()
    def DisplayPasskey(self, device: "o", passkey: "u", entered: "q"):
        self.ui.show(f"Tippe {passkey:06d} + Enter auf {self.bz.name(device)}  ({entered} getippt)")

    @method()
    async def RequestConfirmation(self, device: "o", passkey: "u"):
        if not await self.ui.ask(f"Zeigt {self.bz.name(device)} den Code {passkey:06d}?  y = ja  n = nein"):
            self._reject()

    @method()
    async def RequestAuthorization(self, device: "o"):
        if not await self.ui.ask(f"{self.bz.name(device)} koppeln?  y = ja  n = nein"):
            self._reject()

    @method()
    def AuthorizeService(self, device: "o", uuid: "s"):
        self._reject()  # incoming service requests belong to the default agent (blueman), not to this app

    @method()
    def Cancel(self):
        self.ui.cancel()
