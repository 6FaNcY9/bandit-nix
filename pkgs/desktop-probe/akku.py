"""A mocked UPower on the cage's system bus: one laptop battery at 78 %, discharging (tools/desktop-probe)."""
import os
import subprocess
import sys

import dbus
import dbusmock

bus = dbus.bus.BusConnection(os.environ["DBUS_SYSTEM_BUS_ADDRESS"])
mock = subprocess.Popen([sys.executable, "-m", "dbusmock", "--system", "--template", "upower",
                         "--parameters", '{"DaemonVersion": "1.0", "OnBattery": true}'])
for _ in range(100):
    if bus.name_has_owner("org.freedesktop.UPower"):
        break
    mock.poll() is None or sys.exit("dbusmock ended")
    subprocess.run(["sleep", "0.05"], check=False)
upower = dbus.Interface(bus.get_object("org.freedesktop.UPower", "/org/freedesktop/UPower"), dbusmock.MOCK_IFACE)
upower.AddDischargingBattery("BAT1", "Akku", 78.0, 9000)
# type 2 = battery, state 2 = discharging
upower.SetupDisplayDevice(2, 2, 78.0, 40.0, 60.0, 8.0, 9000, 0, True, "battery-good-symbolic", 1)
print("bereit", flush=True)
mock.wait()
