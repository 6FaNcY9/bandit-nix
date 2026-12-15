"""bt-menu: one-screen Bluetooth TUI (device table, human event timeline, raw log, actions)."""

import asyncio
import ctypes
import json
import os
import signal
import time
from typing import ClassVar

from dbus_fast import DBusError
from rich.text import Text
from textual.app import App, ComposeResult
from textual.binding import Binding
from textual.containers import Horizontal
from textual.widgets import ContentSwitcher, DataTable, Input, RichLog, Static

from .bluez import ADAPTER, BATTERY, DEVICE, BlueZ
from .events import Translator, ago, audio_from_pactl, chip, explain, kind, rssi_bar, uuid_name

# Fallback colours; the Nix wrapper passes the repo palette in BT_MENU_COLORS ("ok=#..,warn=#..").
COLORS = {
    "bg": "#1d2021",
    "panel": "#282828",
    "border": "#504945",
    "text": "#ebdbb2",
    "dim": "#928374",
    "ok": "#b8bb26",
    "warn": "#fabd2f",
    "err": "#fb4934",
    "focus": "#8ec07c",
}
COLORS |= dict(kv.split("=", 1) for kv in os.environ.get("BT_MENU_COLORS", "").split(",") if "=" in kv)

# Changes that redraw at once; everything else waits for the 1 s timer.
LOUD = {"Connected", "Paired", "Trusted", "Alias", "Powered", "Discovering", "Percentage"}

KEYS = [
    ("s", "Suche"),
    ("⏎", "verbinden/trennen"),
    ("p", "koppeln"),
    ("t", "vertrauen"),
    ("x", "entfernen"),
    ("i", "Details"),
    ("r", "Rohdaten"),
    ("q", "Ende"),
]


class BtMenu(App):
    CSS = """
    Screen { background: $c-bg; color: $c-text; }
    #top { height: 1; background: $c-panel; padding: 0 1; }
    #devs { height: auto; max-height: 60%; background: $c-bg; }
    #devs > .datatable--header { background: $c-bg; color: $c-dim; text-style: bold; }
    #devs > .datatable--cursor { background: $c-focus; color: $c-bg; }
    #lower { height: 1fr; }
    #logs { border-top: solid $c-border; border-title-color: $c-dim; }
    RichLog, DataTable { scrollbar-size-vertical: 1; scrollbar-background: $c-bg; scrollbar-color: $c-border; }
    RichLog { background: $c-bg; }
    #detail { width: 48; display: none; border-left: solid $c-border; padding: 0 1; }
    #detail.on { display: block; }
    #prompt { height: auto; display: none; background: $c-warn; color: $c-bg; padding: 0 1; text-style: bold; }
    #prompt.on { display: block; }
    #pin { display: none; }
    #pin.on { display: block; }
    #keys { height: 1; background: $c-panel; padding: 0 1; }
    """
    BINDINGS: ClassVar = [
        Binding("s", "scan"),
        Binding("p", "pair"),
        Binding("t", "trust"),
        Binding("x", "remove"),
        Binding("r", "raw"),
        Binding("i", "details"),
        Binding("q", "quit"),
        Binding("y", "answer(True)"),
        Binding("n", "answer(False)"),
        Binding("escape", "answer(False)"),
    ]

    def __init__(self, bz=None, log_cmd=None):
        super().__init__()
        self.bz = bz or BlueZ()
        self.bz.on_change = self.changed
        self.log_cmd = log_cmd
        self.c = COLORS
        self.busy: dict[str, tuple[str, float]] = {}  # path -> (verb, start)
        self.result: dict[str, tuple[str, str]] = {}  # path -> (level, text) of the last action
        self.seen: dict[str, float] = {}  # path -> last RSSI/connect time (this session)
        self.quiet: dict[str, float] = {}  # addr -> until when log errors are covered by an action
        self.audio: dict[str, str] = {}  # addr -> "a2dp-sink · aac"
        self.names: dict[str, str] = {}  # addr and path -> name, kept after a device is removed
        self.translator = Translator()
        self.confirm = None  # path waiting for y/n remove
        self.answer = None  # future of an agent question
        self.proc = None

    def get_css_variables(self):
        return super().get_css_variables() | {f"c-{k}": v for k, v in COLORS.items()}

    def compose(self) -> ComposeResult:
        yield Static(id="top")
        yield DataTable(id="devs", cursor_type="row", zebra_stripes=False, show_cursor=True)
        with Horizontal(id="lower"):
            with ContentSwitcher(initial="events", id="logs"):
                yield RichLog(id="events", wrap=True, markup=False)
                yield RichLog(id="raw", wrap=False, markup=False, max_lines=5000)
            yield Static(id="detail")
        yield Static(id="prompt")
        yield Input(id="pin", placeholder="Code, dann Enter")
        yield Static(self.keys_line(), id="keys")

    async def on_mount(self):
        t = self.query_one("#devs", DataTable)
        for col in ("", "Name", "Typ", "Status", "Akku", "Signal", "zuletzt", "MAC"):
            t.add_column(col, key=col or "state")
        self.query_one("#logs").border_title = "Ereignisse"
        if self.bz.bus is None:
            try:
                await self.bz.start()
            except Exception as e:  # noqa: BLE001  no BlueZ: show it, keep the window
                self.event(None, f"✗ BlueZ nicht erreichbar: {e}", "err")
        now = time.monotonic()
        for path, d in self.bz.devices().items():
            if d.get("Connected") or d.get("RSSI") is not None:
                self.seen[path] = now
        self.refresh_all()
        self.set_interval(1, self.refresh_all)  # also picks up quiet changes (RSSI, new devices)
        if self.log_cmd:
            self.bg(self.read_log())

    def bg(self, coro):
        # A failing background job must never close the window.
        return self.run_worker(coro, exclusive=False, exit_on_error=False)

    # --- rendering -----------------------------------------------------------

    def keys_line(self) -> Text:
        out = Text()
        for key, label in KEYS:
            out.append(key, style=f"bold {self.c['focus']}").append(f" {label}  ", style=self.c["dim"])
        return out

    def order(self):
        devs = self.bz.devices()

        def rank(item):
            path, d = item
            return (
                0 if d.get("Connected") or path in self.busy else 1 if d.get("Paired") else 2,
                (d.get("Alias") or "").lower(),
            )

        return sorted(devs.items(), key=rank)

    def row(self, path, d):
        c, now = self.c, time.monotonic()
        glyph, typ = kind(d.get("Icon"))
        name = d.get("Alias") or ""
        nameless = name.replace("-", ":") == d.get("Address")
        if path in self.busy:
            verb, start = self.busy[path]
            state, status = Text("◐", c["warn"]), Text(f"{verb}… {int(now - start)}s", c["warn"])
        elif d.get("Connected"):
            state, status = Text("●", c["ok"]), Text("verbunden", c["ok"])
        elif d.get("Paired"):
            state, status = Text("○", c["text"]), Text("gekoppelt", c["text"])
        else:
            state = Text("·", c["dim"])
            status = Text("in der Nähe" if d.get("RSSI") is not None else "bekannt", c["dim"])
        if path not in self.busy and path in self.result and not d.get("Connected"):
            level, text = self.result[path]
            status = Text(text, c["err"] if level == "err" else c["ok"])
        if d.get("Trusted") and path not in self.busy:
            status.append(" ★", c["dim"])
        bat = d.get("Battery")
        battery = (
            Text("—", c["dim"])
            if bat is None
            else Text(f"{bat}%", c["err"] if bat < 20 else c["warn"] if bat < 40 else c["text"])
        )
        rssi = d.get("RSSI")
        last = 0 if d.get("Connected") else (now - self.seen[path]) if path in self.seen else None
        return [
            state,
            Text("(ohne Namen)", c["dim"]) if nameless else Text(name, "bold" if d.get("Paired") else ""),
            Text(f"{glyph} {typ}"),
            status,
            battery,
            Text(rssi_bar(rssi), c["dim"] if rssi is None else c["text"]),
            Text(ago(last), c["dim"]),
            Text((d.get("Address") or "")[-8:], c["dim"]),
        ]

    def refresh_all(self):
        t = self.query_one("#devs", DataTable)
        key, row, y = self.current(), t.cursor_row, t.scroll_y
        t.clear()
        for path, d in self.order():
            t.add_row(*self.row(path, d), key=path)
            self.names[path] = self.names[d.get("Address")] = self.bz.name(path)
        t.scroll_to(y=y, animate=False, immediate=True)
        if t.row_count:  # same device, else the same line (the device was removed)
            t.move_cursor(row=t.get_row_index(key) if key in t.rows else min(row, t.row_count - 1))
        self.query_one("#top", Static).update(self.top_line())
        self.update_detail()

    def top_line(self) -> Text:
        c = self.c
        path, a = self.bz.adapter
        if not path:
            return Text("󰂲 kein Bluetooth-Adapter", c["err"])
        on = a.get("Powered")
        out = Text("󰂯 ", c["focus"] if on else c["err"]).append(path.rsplit("/", 1)[-1], "bold")
        out.append(" · ", c["dim"]).append("an" if on else "aus", c["ok"] if on else c["err"])
        if a.get("Pairable"):
            out.append(" · ", c["dim"]).append("koppelbar")
        out.append(" · ", c["dim"])
        out.append(
            "Suche ● läuft" if a.get("Discovering") else "Suche ○ aus", c["warn"] if a.get("Discovering") else c["dim"]
        )
        if chip(a.get("Modalias")):
            out.append(" · ", c["dim"]).append(chip(a.get("Modalias")), c["dim"])
        devs = self.bz.devices().values()
        out.append(
            f" · {sum(bool(d.get('Connected')) for d in devs)} verbunden"
            f" · {sum(bool(d.get('Paired')) for d in devs)} gekoppelt · {len(devs)} gesamt",
            c["dim"],
        )
        return out

    def update_detail(self):
        box = self.query_one("#detail", Static)
        path = self.current()
        d = self.bz.devices().get(path)
        if not box.has_class("on") or not d:
            return
        c = self.c

        def yn(v):
            return Text("ja", c["ok"]) if v else Text("nein", c["dim"])

        glyph, typ = kind(d.get("Icon"))
        out = Text(f"{glyph} {d.get('Alias')}\n", "bold")
        rows = [
            ("MAC", Text(f"{d.get('Address')} ({d.get('AddressType', '?')})")),
            ("Typ", Text(f"{typ} ({d.get('Icon', '—')})")),
            ("verbunden", yn(d.get("Connected"))),
            ("gekoppelt", yn(d.get("Paired"))),
            ("gebunden", yn(d.get("Bonded"))),
            ("vertraut", yn(d.get("Trusted"))),
            ("gesperrt", yn(d.get("Blocked"))),
            ("weckt PC", yn(d.get("WakeAllowed"))),
            ("Akku", Text("—" if d.get("Battery") is None else f"{d['Battery']} %")),
            ("Signal", Text("— (nicht in Reichweite)" if d.get("RSSI") is None else f"{d['RSSI']} dBm")),
            ("Ton", Text(self.audio.get(d.get("Address"), "—"))),
        ]
        for label, val in rows:
            out.append(f"{label:<10}", c["dim"]).append(val).append("\n")
        out.append("Profile\n", c["dim"])
        for name in sorted({uuid_name(u) for u in d.get("UUIDs", [])}):
            out.append(f"  {name}\n")
        if path in self.result:
            level, text = self.result[path]
            out.append("letzte Aktion\n", c["dim"]).append(f"  {text}\n", c["err"] if level == "err" else c["ok"])
        box.update(out)

    def event(self, addr, text, level="info", hint=""):
        """One timeline line: time, device, text in the colour of its meaning, dim hint."""
        c = self.c
        colour = {"ok": c["ok"], "work": c["warn"], "warn": c["warn"], "err": c["err"]}.get(level, c["text"])
        name = self.names.get(addr, addr)
        line = Text(time.strftime("%H:%M:%S  "), c["dim"])
        if name:
            line.append(f"{name[:16]:<16} ", "bold")
        line.append(text, colour)
        if hint:
            line.append(f"  → {hint}", c["dim"])
        self.query_one("#events", RichLog).write(line)

    def current(self):
        t = self.query_one("#devs", DataTable)
        if not t.row_count:
            return None
        return t.coordinate_to_cell_key(t.cursor_coordinate).row_key.value

    def addr(self, path):
        return self.bz.devices().get(path, {}).get("Address")

    # --- D-Bus signals and the bt-log stream -----------------------------------

    def changed(self, path, iface, props, removed):
        now = time.monotonic()
        if iface == ADAPTER:
            if "Discovering" in props:
                self.event(None, "Suche gestartet" if props["Discovering"] else "Suche beendet", "info")
            if "Powered" in props:
                self.event(
                    None, "Bluetooth an" if props["Powered"] else "Bluetooth aus", "ok" if props["Powered"] else "warn"
                )
        elif iface == DEVICE and not removed:
            if props.get("RSSI") is not None or props.get("Connected"):
                self.seen[path] = now
            addr = self.bz.devices().get(path, {}).get("Address")
            if "Connected" in props and path not in self.busy:
                if props["Connected"]:
                    self.event(addr, "✓ verbunden", "ok")
                    self.result.pop(path, None)
                    self.bg(self.audio_note(addr, path))
                else:
                    self.event(addr, "getrennt", "info")
            if props.get("Paired") and path not in self.busy:
                self.event(addr, "✓ gekoppelt", "ok")
        elif iface == DEVICE and removed and path not in self.busy:
            self.event(None, f"{self.names.get(path, path)} entfernt", "info")
        # RSSI and new devices during a scan come dozens per second: the 1 s timer draws those.
        # A device found by the scan comes with all its props ("Address" never changes later).
        if iface in (ADAPTER, DEVICE, BATTERY) and (removed or (LOUD & props.keys() and "Address" not in props)):
            self.refresh_all()

    async def audio_note(self, addr, path):
        """After a connect: which profile/codec the sound server picked (headsets only)."""
        if not (self.bz.devices().get(path, {}).get("Icon") or "").startswith("audio"):
            return
        await asyncio.sleep(2)
        try:
            p = await asyncio.create_subprocess_exec(
                "pactl",
                "-f",
                "json",
                "list",
                "sinks",
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL,
            )
            out, _ = await p.communicate()
            info = audio_from_pactl(out.decode(), addr)
        except (OSError, json.JSONDecodeError):
            return
        if info:
            self.audio[addr] = info
            self.event(addr, f"♪ {info}", "ok")

    async def read_log(self):
        # Own session: bt-log ends its whole process group on exit, that must not include this app.
        # PDEATHSIG: if this app dies without cleanup (window closed, kill), bt-log gets SIGTERM
        # and its trap ends btmon and journalctl too.
        env = os.environ | {"BT_LOG_COLOR": "always"}
        try:
            self.proc = await asyncio.create_subprocess_exec(
                self.log_cmd,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.STDOUT,
                start_new_session=True,
                env=env,
                preexec_fn=die_with_parent,
            )
        except OSError as e:
            self.event(None, f"✗ bt-log startet nicht: {e.strerror}", "err", "Rohdaten fehlen")
            return
        raw = self.query_one("#raw", RichLog)
        while line := await self.proc.stdout.readline():
            line = line.decode(errors="replace").rstrip("\n")
            raw.write(Text.from_ansi(line))
            for ev in self.translator.feed(line):
                if ev.addr and self.quiet.get(ev.addr, 0) > time.monotonic():
                    continue  # the running action reports this itself
                self.event(ev.addr, ev.text, ev.level, ev.hint)
        self.event(None, "⚠ bt-log beendet – Rohdaten prüfen", "warn")

    def on_unmount(self):
        if self.proc and self.proc.returncode is None:
            try:
                os.killpg(self.proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass

    # --- actions ---------------------------------------------------------------

    async def act(self, path, verb, coro, ok_text):
        addr = self.addr(path)
        if path in self.busy:
            self.event(addr, "läuft schon, bitte warten", "warn")
            return
        self.busy[path] = (verb, time.monotonic())
        self.quiet[addr] = time.monotonic() + 3600
        self.result.pop(path, None)
        self.event(addr, f"{verb}…", "work")
        self.refresh_all()
        try:
            await coro
            self.result[path] = ("ok", "✓ " + ok_text)
            self.event(addr, "✓ " + ok_text, "ok")
        except DBusError as e:
            short, hint = explain(f"{e.type} {e.text}")
            self.result[path] = ("err", "✗ " + short)
            self.event(addr, "✗ " + short, "err", hint or e.text)
        except Exception as e:  # noqa: BLE001  a bug or a dead bus: show it, keep the window
            self.result[path] = ("err", "✗ Fehler")
            self.event(addr, f"✗ {type(e).__name__}: {e}", "err")
        finally:
            self.busy.pop(path, None)
            self.quiet[addr] = time.monotonic() + 3  # late journal lines of this action
            self.refresh_all()

    def start(self, path, verb, coro, ok_text):
        self.bg(self.act(path, verb, coro, ok_text))

    def on_data_table_row_selected(self, event):
        path = event.row_key.value
        if self.confirm or path in self.busy:
            return  # a second Enter while it runs does nothing
        if self.bz.devices().get(path, {}).get("Connected"):
            self.start(path, "trenne", self.bz.disconnect(path), "getrennt")
        else:
            self.start(path, "verbinde", self.bz.connect(path), "verbunden")
            self.bg(self.audio_after(path))

    async def audio_after(self, path):
        while path in self.busy:
            await asyncio.sleep(0.2)
        if self.bz.devices().get(path, {}).get("Connected"):
            await self.audio_note(self.addr(path), path)

    def on_data_table_row_highlighted(self, _event):
        self.update_detail()

    async def _pair(self, path):
        try:
            await self.bz.pair(path, self)
            await self.bz.set_trusted(path, True)  # paired but untrusted devices do not reconnect alone
        finally:
            self.hide()  # a shown passkey is done either way

    def action_pair(self):
        if path := self.current():
            self.start(path, "kopple", self._pair(path), "gekoppelt + vertraut")

    def action_trust(self):
        if path := self.current():
            on = not self.bz.devices()[path].get("Trusted")
            self.start(
                path,
                "vertraue" if on else "entziehe Vertrauen",
                self.bz.set_trusted(path, on),
                "vertraut" if on else "nicht mehr vertraut",
            )

    def action_remove(self):
        if self.asking():
            return
        if path := self.current():
            self.confirm = path
            self.show(f"{self.bz.name(path)} entfernen (entkoppeln)?  y = ja  n = nein")

    def action_scan(self):
        on = not self.bz.adapter[1].get("Discovering")

        async def go():
            try:
                await self.bz.scan(on)
            except DBusError as e:
                short, hint = explain(f"{e.type} {e.text}")
                self.event(None, f"✗ Suche: {short}", "err", hint or e.text)
            except Exception as e:  # noqa: BLE001
                self.event(None, f"✗ Suche: {type(e).__name__}: {e}", "err")

        self.bg(go())

    def action_raw(self):
        sw = self.query_one("#logs", ContentSwitcher)
        sw.current = "raw" if sw.current == "events" else "events"
        sw.border_title = "Rohdaten (bt-log)" if sw.current == "raw" else "Ereignisse"

    def action_details(self):
        self.query_one("#detail").toggle_class("on")
        self.update_detail()

    def action_answer(self, yes: bool):
        if self.asking():
            self.answer.set_result(yes)
        elif self.confirm:
            path, self.confirm = self.confirm, None
            if yes:
                self.start(path, "entferne", self.bz.remove(path), "entfernt")
        else:
            return
        self.hide()

    # --- prompt line, used by remove and by the pairing agent -------------------

    def show(self, text):
        p = self.query_one("#prompt", Static)
        p.update(text)
        p.add_class("on")

    def hide(self):
        self.confirm = None  # a later y must never act on a question that is no longer shown
        self.query_one("#prompt").remove_class("on")
        self.query_one("#pin").remove_class("on")
        self.query_one("#devs").focus()

    def asking(self) -> bool:
        return bool(self.answer and not self.answer.done())

    async def ask(self, text) -> bool:
        if self.asking():
            return False  # one question at a time: a second one is rejected
        self.answer = asyncio.get_running_loop().create_future()
        self.show(text)
        try:
            return await self.answer
        finally:
            self.hide()

    async def ask_text(self, text):
        if self.asking():
            return None
        self.answer = asyncio.get_running_loop().create_future()
        self.show(text)
        pin = self.query_one("#pin", Input)
        pin.value = ""
        pin.add_class("on")
        pin.focus()
        try:
            got = await self.answer
            return got if isinstance(got, str) else None
        finally:
            self.hide()

    def on_input_submitted(self, event):
        if self.asking():
            self.answer.set_result(event.value.strip())

    def cancel(self):
        if self.asking():
            self.answer.set_result(False)
        self.hide()


def die_with_parent():
    ctypes.CDLL(None, use_errno=True).prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG


def main():
    BtMenu(log_cmd=os.environ.get("BT_LOG")).run()


if __name__ == "__main__":
    main()
