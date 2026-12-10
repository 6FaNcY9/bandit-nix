"""labdash: nerdy read-only TUI dashboard for bandit-lab. Mouse and keyboard (Tab, arrows, Enter, 1-7)."""
import asyncio
import json
import os
import socket
import time
from collections import deque
from datetime import datetime

from rich.table import Table
from rich.text import Text
from textual import on
from textual.app import App, ComposeResult
from textual.binding import Binding
from textual.containers import Grid, Horizontal, Vertical, VerticalScroll
from textual.theme import Theme
from textual.widgets import Checkbox, DataTable, Footer, Input, RichLog, Sparkline, Static, TabbedContent, TabPane

from . import collect as c
from .collect import ago, human

# The owner's palette (~/src/transfer-dash/index.html).
BG, FG, DIM, BORDER = '#121110', '#e2dbd9', '#8f8a88', '#2b2827'
GREEN, YELLOW, ORANGE, RED, PURPLE, BLUE = '#61bb46', '#fdb827', '#f5821f', '#ed4749', '#bc61bc', '#009ddc'
RAINBOW = [GREEN, YELLOW, ORANGE, RED, PURPLE, BLUE]
THEME = Theme(name='bandit', primary=BLUE, secondary=PURPLE, accent=YELLOW, warning=ORANGE, error=RED, success=GREEN,
              foreground=FG, background=BG, surface='#1a1817', panel=BORDER, dark=True,
              variables={'border': BORDER, 'footer-key-foreground': YELLOW, 'block-cursor-background': BLUE})
STATE = {'active': GREEN, 'failed': RED, 'activating': YELLOW, 'deactivating': YELLOW, 'reloading': YELLOW, 'inactive': DIM}
PRIO = {0: RED, 1: RED, 2: RED, 3: RED, 4: ORANGE, 5: BLUE, 6: FG, 7: DIM}
EVERY = {'services': 5, 'storage': 10, 'net': 10, 'minecraft': 10, 'deploy': 30}  # seconds between refreshes of the visible tab


def heat(pct):
    return GREEN if pct < 60 else YELLOW if pct < 85 else RED


def bar(pct, width=24):
    pct = max(0.0, min(float(pct or 0), 100.0))
    full = round(pct / 100 * width)
    return Text.assemble(('█' * full, heat(pct)), ('░' * (width - full), BORDER))


def dot(state):
    return Text('●', STATE.get(state, DIM))


def trim(t):
    t.rstrip()  # rich's Text.rstrip works in place and returns None
    return t


def rainbow(s):
    return Text.assemble(*((ch, f'bold {RAINBOW[i % 6]}') for i, ch in enumerate(s)))


class Card(Static):
    """A bordered box; the border title names it."""

    def __init__(self, title, **kw):
        super().__init__(**kw)
        self.border_title = title


class Banner(Static):
    def on_click(self):
        if getattr(self, 'failed', 0):
            self.app.action_tab('services')


class LabDash(App):
    TITLE = 'labdash'
    ENABLE_COMMAND_PALETTE = False  # its "save screenshot" writes files; the dashboard stays read-only
    CSS = f"""
    Screen {{ background: {BG}; }}
    Banner {{ height: 1; background: {BORDER}; padding: 0 1; }}
    #stripe {{ height: 1; }}
    Card, .card {{ border: round {BORDER}; border-title-color: {YELLOW}; border-title-style: bold; padding: 0 1; height: auto; }}
    Card:hover {{ border: round {BLUE}; }}
    #ov {{ grid-size: 2; grid-columns: 1fr 1fr; grid-rows: auto; height: auto; }}
    #ov-net {{ column-span: 2; }}
    Sparkline {{ height: 2; margin: 0 0 0 0; }}
    #cpu-spark > .sparkline--max-color {{ color: {RED}; }}
    #cpu-spark > .sparkline--min-color {{ color: {GREEN}; }}
    #net-spark > .sparkline--max-color {{ color: {PURPLE}; }}
    #net-spark > .sparkline--min-color {{ color: {BLUE}; }}
    DataTable {{ height: 1fr; background: {BG}; border: round {BORDER}; border-title-color: {YELLOW}; }}
    DataTable:focus {{ border: round {BLUE}; }}
    DataTable > .datatable--header {{ color: {YELLOW}; background: {BG}; text-style: bold; }}
    .bar {{ height: auto; padding: 0 1; }}
    .bar Input {{ width: 30; }}
    .bar Checkbox {{ width: auto; }}
    #unit-detail {{ height: 9; border: round {BORDER}; padding: 0 1; color: {DIM}; }}
    #net-right {{ width: 1fr; }}
    #peers {{ width: 1fr; }}
    #log {{ height: 1fr; background: {BG}; border: round {BORDER}; border-title-color: {YELLOW}; }}
    #bots {{ height: 1fr; }}
    TabbedContent {{ height: 1fr; }}
    TabPane {{ padding: 0; }}
    """
    BINDINGS = [
        Binding('1', "tab('overview')", 'overview'), Binding('2', "tab('services')", 'services'),
        Binding('3', "tab('storage')", 'storage'), Binding('4', "tab('net')", 'net'), Binding('5', "tab('logs')", 'logs'),
        Binding('6', "tab('minecraft')", 'minecraft'), Binding('7', "tab('deploy')", 'deploy'),
        Binding('r', 'refresh_now', 'refresh'), Binding('q', 'quit', 'quit'),
    ]

    def __init__(self):
        super().__init__()
        self.cpu_hist = deque([0.0] * 120, maxlen=120)
        self.net_hist = deque([0.0] * 120, maxlen=120)
        self.prev_net = None
        self.prev_rchar = {}
        self.last = {}
        self.host = socket.gethostname()

    def compose(self) -> ComposeResult:
        yield Banner(id='banner')
        yield Static(Text.assemble(*(('▀' * 400, col) for col in RAINBOW)), id='stripe')
        with TabbedContent(initial='overview'):
            with TabPane('1 overview', id='overview'):
                with VerticalScroll():
                    with Grid(id='ov'):
                        with Card('cpu', id='ov-cpu'):
                            yield Static(id='cpu-text')
                            yield Sparkline(list(self.cpu_hist), id='cpu-spark')
                        yield Card('memory · load', id='ov-mem')
                        yield Card('gpu', id='ov-gpu')
                        yield Card('temperatures', id='ov-temp')
                        with Card('network', id='ov-net'):
                            yield Static(id='net-text')
                            yield Sparkline(list(self.net_hist), id='net-spark')
            with TabPane('2 services', id='services'):
                with Horizontal(classes='bar'):
                    yield Checkbox('all units (incl. base system)', id='all-units')
                    yield Static(id='svc-count')
                yield DataTable(id='svc', cursor_type='row', zebra_stripes=True)
                yield Static('↑↓ pick a unit · Enter/click: open its log', id='unit-detail')
            with TabPane('3 storage', id='storage'):
                with VerticalScroll():
                    yield Card('filesystems', id='st-fs')
                    yield Card('disks', id='st-disks')
                    yield Card('transfers (rsync · smb)', id='st-xfer')
                    yield Card('smartd (journal)', id='st-smart')
            with TabPane('4 net', id='net'):
                with Horizontal():
                    yield DataTable(id='peers', cursor_type='row', zebra_stripes=True)
                    with Vertical(id='net-right'):
                        yield DataTable(id='tsvc', cursor_type='row')
                        yield DataTable(id='ports', cursor_type='row', zebra_stripes=True)
            with TabPane('5 logs', id='logs'):
                with Horizontal(classes='bar'):
                    yield Input(placeholder='unit (e.g. grafana, user:wf-fixfinder)', id='f-unit')
                    yield Input(placeholder='grep (regex)', id='f-grep')
                    yield Checkbox('errors only', id='f-err')
                yield RichLog(id='log', max_lines=2000, wrap=False, markup=False)
            with TabPane('6 minecraft', id='minecraft'):
                yield Card('server', id='mc-info')
                yield DataTable(id='bots', cursor_type='row', zebra_stripes=True)
            with TabPane('7 deploy', id='deploy'):
                with VerticalScroll():
                    yield Card('system', id='dp-sys')
                    yield Card('lab-update-apply', id='dp-apply')
                    yield Card('liefern queue', id='dp-liefern')
        yield Footer()

    def on_mount(self):
        self.register_theme(THEME)
        self.theme = 'bandit'
        self.query_one('#svc', DataTable).add_columns(' ', 'unit', 'state', 'sub', 'scope', 'description')
        self.query_one('#peers', DataTable).add_columns(' ', 'peer', 'ip', 'os', 'via', 'rx', 'tx', 'tags')
        self.query_one('#tsvc', DataTable).add_columns('tailscale service', 'url', 'backend')
        self.query_one('#ports', DataTable).add_columns('proto', 'listen', 'port', 'process', 'served as')
        self.query_one('#bots', DataTable).add_columns(' ', 'bot', 'hp', 'food', 'pos', 'doing')
        self.query_one('#peers').border_title = 'tailnet peers'
        self.tick()
        self.set_interval(2, self.tick)
        self.start_journal()

    # ---------- scheduling ----------

    def load(self, group, fn, render):
        """Run a collector in a thread, render on the UI; errors become a toast instead of killing the app."""
        async def job():
            try:
                data = await asyncio.to_thread(fn)
            except Exception as e:  # a broken collector must not take the dashboard down
                self.notify(f'{group}: {e}', severity='error', timeout=6)
                return
            render(data)
        self.run_worker(job(), group=group, exclusive=True, exit_on_error=False)

    def tick(self, force=False):
        self.load('overview', c.overview, self.show_overview)
        if time.time() - self.last.get('gpu', 0) > 4:
            self.last['gpu'] = time.time()
            self.load('gpu', c.gpu, self.show_gpu)
        tab = self.query_one(TabbedContent).active
        if tab in EVERY and (force or time.time() - self.last.get(tab, 0) >= EVERY[tab]):
            self.last[tab] = time.time()
            getattr(self, f'refresh_{tab}')()
        if time.time() - self.last.get('failed', 0) > 10:
            self.last['failed'] = time.time()
            self.load('failed', lambda: [u for u in c.units() if u['active'] == 'failed'], self.show_failed)

    def action_tab(self, tab):
        """Number keys: switch and focus the tab's main widget, so arrows work at once."""
        self.query_one(TabbedContent).active = tab
        main = self.query_one(f'#{tab}').query('DataTable, RichLog, VerticalScroll')
        if main:
            self.call_after_refresh(main.first().focus)

    def action_refresh_now(self):
        self.tick(force=True)

    @on(TabbedContent.TabActivated)
    def tab_changed(self, ev):
        self.tick(force=True)

    # ---------- banner + overview ----------

    def show_failed(self, failed):
        b = self.query_one(Banner)
        b.failed = len(failed)
        self.render_banner()

    def render_banner(self, ov=None):
        b = self.query_one(Banner)
        ov = ov or getattr(self, 'ov', None)
        parts = [rainbow('labdash'), Text(f'  {self.host}', f'bold {FG}')]
        if ov:
            parts += [Text(f'  up {ago(ov["uptime"])}', DIM), Text(f'  load {ov["load"][0]:.2f}', heat(ov['load'][0] / ov['cores'] * 100))]
        n = getattr(b, 'failed', 0)
        parts.append(Text(f'  ⚠ {n} failed' if n else '  ✓ no failed units', f'bold {RED}' if n else GREEN))
        parts.append(Text(f'  {datetime.now():%a %H:%M:%S}', DIM))
        b.update(Text.assemble(*parts))

    def show_overview(self, ov):
        self.ov = ov
        self.render_banner(ov)
        cores = ov['cpu']
        total = sum(cores) / len(cores)
        self.cpu_hist.append(total)
        t = Text.assemble(('total ', DIM), bar(total, 30), (f' {total:5.1f}%', heat(total)),
                          (f'   {ov["cores"]} threads · {ov["freq"] or 0:.0f} MHz\n', DIM))
        cols = 4
        for i, p in enumerate(cores):
            t.append_text(Text.assemble((f'{i:>2} ', DIM), bar(p, 8), (f'{p:4.0f}% ', heat(p))))
            if i % cols == cols - 1:
                t.append('\n')
        self.query_one('#cpu-text', Static).update(trim(t))
        self.query_one('#cpu-spark', Sparkline).data = list(self.cpu_hist)

        used, tot, avail = ov['mem']
        su, st = ov['swap']
        l1, l5, l15 = ov['load']
        m = Text.assemble(('ram   ', DIM), bar(used / tot * 100), f' {human(used)} / {human(tot)}\n',
                          ('swap  ', DIM), bar(su / st * 100 if st else 0), f' {human(su)} / {human(st)}\n',
                          ('free  ', DIM), f'{human(avail)} available\n',
                          ('load  ', DIM), (f'{l1:.2f}', heat(l1 / ov['cores'] * 100)), f'  {l5:.2f}  {l15:.2f}',
                          (f'   ({ov["cores"]} threads)\n', DIM),
                          ('procs ', DIM), f'{ov["procs"]}   ', ('uptime ', DIM), ago(ov['uptime']))
        self.query_one('#ov-mem', Card).update(m)

        tt = Text()
        for label, cur, high in ov['temps']:
            limit = high or 100
            tt.append_text(Text.assemble((f'{label[:22]:<22} ', DIM), bar(cur / limit * 100, 16), (f' {cur:5.1f}°C\n', heat(cur / limit * 100))))
        self.query_one('#ov-temp', Card).update(trim(tt) if tt.plain else Text('no sensors readable', DIM))

        # network rates per interface since the last sample
        now, rates, total_rate = ov['time'], [], 0.0
        if self.prev_net:
            dt = max(now - self.prev_net[0], 0.1)
            for nic, (rx, tx) in sorted(ov['net'].items()):
                prx, ptx = self.prev_net[1].get(nic, (rx, tx))
                r, s = max(rx - prx, 0) / dt, max(tx - ptx, 0) / dt
                rates.append((nic, r, s, rx, tx))
                total_rate += r + s
        self.prev_net = (now, ov['net'])
        self.net_hist.append(total_rate)
        tbl = Table.grid(padding=(0, 2))
        for col in ('iface', '↓ rx/s', '↑ tx/s', 'rx total', 'tx total'):
            tbl.add_column(col, justify='left' if col == 'iface' else 'right')
        tbl.add_row(*(Text(h, f'bold {YELLOW}') for h in ('iface', '↓ rx/s', '↑ tx/s', 'rx total', 'tx total')))
        for nic, r, s, rx, tx in sorted(rates, key=lambda x: -(x[1] + x[2]))[:10]:
            up = ov['up'].get(nic, False)
            tbl.add_row(Text(nic, (BLUE if nic == 'tailscale0' else FG) if up else DIM), Text(human(r), GREEN if r > 1e6 else FG),
                        Text(human(s), PURPLE if s > 1e6 else FG), Text(human(rx), DIM), Text(human(tx), DIM))
        self.query_one('#net-text', Static).update(tbl)
        self.query_one('#net-spark', Sparkline).data = list(self.net_hist)

    def show_gpu(self, g):
        card = self.query_one('#ov-gpu', Card)
        if isinstance(g, str):
            card.update(Text(g, ORANGE))
            return
        t = Text()
        for x in g:
            mem = x['mem_used'] / x['mem_total'] * 100 if x['mem_used'] is not None and x['mem_total'] else 0
            t.append_text(Text.assemble((x['name'] + '\n', f'bold {FG}'),
                                        ('util  ', DIM), bar(x['util'] or 0), f' {x["util"] or 0:.0f}%\n',
                                        ('vram  ', DIM), bar(mem), f' {x["mem_used"] or 0:.0f} / {x["mem_total"] or 0:.0f} MiB\n',
                                        ('temp  ', DIM), (f'{x["temp"] or 0:.0f}°C', heat(x['temp'] or 0)),
                                        ('   power ', DIM), f'{x["power"] or 0:.1f} W'))
        card.update(t)

    # ---------- services ----------

    def refresh_services(self):
        show_all = self.query_one('#all-units', Checkbox).value
        self.load('services', lambda: c.services(show_all), self.show_services)

    @on(Checkbox.Changed, '#all-units')
    def _all_units(self):
        self.refresh_services()

    def show_services(self, rows):
        dt = self.query_one('#svc', DataTable)
        keep = dt.cursor_row
        dt.clear()
        for u in rows:
            col = STATE.get(u['active'], DIM)
            dt.add_row(dot(u['active']), Text(u['unit'][:56], f'bold {RED}' if u['active'] == 'failed' else FG), Text(u['active'], col),
                       Text(u['sub'], col), Text(u['scope'], DIM), Text(u['description'][:60], DIM), key=f"{u['scope']}:{u['unit']}")
        if rows:
            dt.move_cursor(row=min(keep, len(rows) - 1))
        n = {k: sum(u['active'] == k for u in rows) for k in ('active', 'failed')}
        self.query_one('#svc-count', Static).update(Text.assemble(
            ('  ', ''), (f'{len(rows)} units  ', FG), (f'{n["active"]} active  ', GREEN), (f'{n["failed"]} failed', RED if n['failed'] else DIM)))

    @on(DataTable.RowHighlighted, '#svc')
    def _unit_highlighted(self, ev):
        if ev.row_key.value:
            scope, unit = ev.row_key.value.split(':', 1)
            cmd = ['systemctl'] + (['--user'] if scope == 'user' else []) + ['status', '--no-pager', '-n', '0', '--lines=0', unit]
            self.load('unit-detail', lambda: c.run(cmd)[1], lambda out: self.query_one('#unit-detail', Static).update(
                Text(out.strip() or unit, FG) if out.strip() else Text(unit)))

    @on(DataTable.RowSelected, '#svc')
    def _unit_selected(self, ev):
        """Enter or click on a unit: show its journal in the logs tab."""
        scope, unit = ev.row_key.value.split(':', 1)
        self.query_one('#f-unit', Input).value = ('user:' if scope == 'user' else '') + unit
        self.query_one('#f-err', Checkbox).value = False
        self.action_tab('logs')
        self.start_journal()

    # ---------- storage ----------

    def refresh_storage(self):
        self.load('storage', lambda: (c.filesystems(), c.disks(), c.transfers(), c.smart()), self.show_storage)

    def show_storage(self, data):
        fs, disks, xfer, smart = data
        t = Table.grid(padding=(0, 2))
        for _ in range(5):
            t.add_column()
        for f in fs:
            mounts = ' '.join(f['mounts'][:4]) + (' …' if len(f['mounts']) > 4 else '')
            t.add_row(Text(f['dev'], FG), Text(f['fs'], DIM), bar(f['pct'], 20), Text(f'{human(f["used"])} / {human(f["total"])}', heat(f['pct'])),
                      Text(mounts, DIM))
        self.query_one('#st-fs', Card).update(t)
        d = Table.grid(padding=(0, 2))
        for _ in range(4):
            d.add_column()
        for x in disks:
            d.add_row(Text(x['dev'], FG), Text(x['model'] or '?', DIM), Text(human(x['size']), FG),
                      Text(('hdd' if x['rot'] else 'ssd') + (f'  {x["temp"]:.0f}°C' if x['temp'] is not None else ''), DIM))
        self.query_one('#st-disks', Card).update(d)
        lines = Text()
        now = time.time()
        for r in xfer['rsync']:
            prev = self.prev_rchar.get(r['pid'])
            rate = (r['rchar'] - prev[1]) / max(now - prev[0], 0.1) if prev and r['rchar'] is not None else None
            if r['rchar'] is not None:
                self.prev_rchar[r['pid']] = (now, r['rchar'])
            lines.append_text(Text.assemble(('rsync ', f'bold {GREEN}'), f'pid {r["pid"]} ', (f'{r["user"]} ', DIM), f'since {ago(r["age"])} ',
                                            (f'read {human(r["rchar"])} ' if r['rchar'] is not None else 'io hidden (other user) ', DIM),
                                            (f'{human(rate)}/s ' if rate is not None else '', YELLOW), '\n',
                                            (f'   {r["file"] or r["cmd"]}\n', DIM)))
        for s in xfer['smb']:
            lines.append_text(Text.assemble(('smb   ', f'bold {BLUE}'), f'client {s["client"]} ', (f'since {ago(s["age"])}\n', DIM)))
        if xfer['log']:
            lines.append_text(Text.assemble(('backup log  ', DIM), (xfer['log'][-120:], FG)))
        self.query_one('#st-xfer', Card).update(trim(lines) if lines.plain else Text('no rsync or SMB transfer running', DIM))
        self.query_one('#st-smart', Card).update(Text('\n'.join(smart) or 'smartd has logged nothing (it reports only problems; full SMART data needs root)', DIM))

    # ---------- net ----------

    def refresh_net(self):
        def get():
            ts = c.tailscale()
            return ts, c.ports(ts)
        self.load('net', get, self.show_net)

    def show_net(self, data):
        ts, ports = data
        peers, tsvc, pt = (self.query_one(f'#{i}', DataTable) for i in ('peers', 'tsvc', 'ports'))
        for t in (peers, tsvc, pt):
            t.clear()
        if ts:
            on_ = sum(p['online'] for p in ts['peers'])
            peers.border_title = f'tailnet peers · {on_}/{len(ts["peers"])} online · +{ts["mullvad"]} mullvad exits · {ts["backend"]}'
            for p in ts['peers']:
                peers.add_row(dot('active' if p['online'] else 'inactive'), Text(p['host'], FG if p['online'] else DIM), p['ip'],
                              Text(p['os'], DIM), Text(p['via'][:22], DIM), human(p['rx']), human(p['tx']), Text(p['tags'], PURPLE))
            for name, url, backend in sorted(ts['services']):
                tsvc.add_row(Text(name, BLUE), Text(url.replace('.tail7facc9.ts.net', ''), FG), Text(backend, DIM))
        else:
            peers.border_title = 'tailscale status not readable'
        tsvc.border_title = f'tailscale services · {tsvc.row_count}'
        for p in ports:
            col = DIM if p['addr'].startswith(('127.', '[::1]', '127.0.0.53%')) else YELLOW if p['addr'] in ('0.0.0.0', '*', '[::]') else FG
            pt.add_row(p['proto'], Text(p['addr'], col), str(p['port']), Text(p['proc'], DIM), Text(p['svc'], BLUE))
        pt.border_title = f'listening sockets · {pt.row_count}  (yellow: all interfaces)'

    # ---------- logs ----------

    @on(Input.Submitted)
    @on(Checkbox.Changed, '#f-err')
    def start_journal(self, *_):
        self.run_worker(self.follow_journal(), group='journal', exclusive=True, exit_on_error=False)

    async def follow_journal(self):
        unit = self.query_one('#f-unit', Input).value.strip()
        grep = self.query_one('#f-grep', Input).value.strip()
        log = self.query_one('#log', RichLog)
        log.clear()
        cmd = ['journalctl', '-f', '-n', '300', '-o', 'json', '--no-pager',
               '--output-fields=PRIORITY,SYSLOG_IDENTIFIER,MESSAGE,_SYSTEMD_UNIT,_COMM']
        if unit:
            cmd += ['--user-unit', unit[5:]] if unit.startswith('user:') else ['-u', unit]
        if grep:
            cmd += ['--grep', grep]
        if self.query_one('#f-err', Checkbox).value:
            cmd += ['-p', 'err']
        log.border_title = 'journalctl -f ' + ' '.join(cmd[8:])
        proc = await asyncio.create_subprocess_exec(*cmd, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT)
        try:
            while line := await proc.stdout.readline():
                log.write(journal_line(line))
        finally:
            if proc.returncode is None:
                proc.kill()
                await proc.wait()

    # ---------- minecraft ----------

    def refresh_minecraft(self):
        self.load('minecraft', c.minecraft, self.show_minecraft)

    def show_minecraft(self, mc):
        t = Text()
        state = ('asleep (nobody plays, no bot works; wake: botchef wake on the laptop)', PURPLE) if mc['asleep'] else ('awake', GREEN)
        t.append_text(Text.assemble(('stack  ', DIM), state))
        if mc['last_active'] is not None:
            t.append(f'   last active {ago(mc["last_active"])} ago', DIM)
        p = mc['ping']
        if isinstance(p, dict):
            pl = p.get('players') or {}
            names = ', '.join(x.get('name', '?') for x in pl.get('sample') or [])
            motd = p.get('description')
            motd = motd.get('text', '') if isinstance(motd, dict) else str(motd or '')
            t.append_text(Text.assemble(('\nping   ', DIM), (f'{pl.get("online", 0)}/{pl.get("max", "?")} players ', f'bold {GREEN}'),
                                        (names + ' ', FG), (f'· {(p.get("version") or {}).get("name", "?")} ', DIM), (motd.strip()[:60], DIM)))
        else:
            t.append_text(Text.assemble(('\nping   ', DIM), (f'{c.MC[0]}:{c.MC[1]} {p}', ORANGE)))
        t.append('\nunits  ', DIM)
        for u in mc['units']:
            if u['active'] != 'inactive' or u['unit'].startswith('minecraft-server'):
                t.append_text(Text.assemble(dot(u['active']), (f' {u["unit"].removesuffix(".service")}  ', FG if u['active'] != 'inactive' else DIM)))
        self.query_one('#mc-info', Card).update(t)
        dt = self.query_one('#bots', DataTable)
        dt.clear()
        bots = mc['bots']
        if isinstance(bots, list):
            dt.border_title = f'bots · {sum(bool(b.get("online")) for b in bots)}/{len(bots)} online (hub {c.HUB})'
            for b in bots:
                st = 'failed' if b.get('dead') else 'active' if b.get('online') else 'inactive'
                job = b.get('job') or {}
                doing = f"{job.get('label') or job.get('type')}: {b.get('activity') or ''}" if job else (f"queue {len(b['queue'])}" if b.get('queue') else 'idle')
                dt.add_row(dot(st), b.get('name', '?'), str(round(b.get('health') or 0)), str(b.get('food', '?')),
                           ' '.join(map(str, b.get('pos') or [])), Text(doing[:70], DIM))
        else:
            dt.border_title = 'bots: hub sleeps with the stack' if mc['asleep'] else f'bots: hub not readable ({bots})'

    # ---------- deploy ----------

    def refresh_deploy(self):
        self.load('deploy', c.deploy, self.show_deploy)

    def show_deploy(self, d):
        v = d['version']
        t = Text.assemble(('nixos     ', DIM), (v.get('nixosVersion', '?'), f'bold {FG}'), ('   kernel ', DIM), v.get('kernelVersion', '?'),
                          ('\nnixpkgs   ', DIM), (v.get('nixpkgsRevision', '?')[:12], BLUE),
                          ('\ncurrent   ', DIM), (d['current'].removeprefix('/nix/store/')[:60], FG),
                          ('\nbooted    ', DIM), (d['booted'].removeprefix('/nix/store/')[:60], FG if d['booted'] == d['current'] else ORANGE),
                          ('  (reboot pending)' if d['booted'] != d['current'] else '', ORANGE), ('\n\ngenerations\n', f'bold {YELLOW}'))
        for n, mt, path in d['generations']:
            cur = path == d['current']
            t.append_text(Text.assemble(('▶ ' if cur else '  ', GREEN), (f'{n:>4}  ', FG if cur else DIM),
                                        (f'{datetime.fromtimestamp(mt):%Y-%m-%d %H:%M}  ', DIM), (path.removeprefix('/nix/store/')[:12] + '\n', DIM)))
        self.query_one('#dp-sys', Card).update(trim(t))
        tm, sv = d['timer'], d['service']
        when = lambda us: f'{datetime.fromtimestamp(us / 1e6):%a %Y-%m-%d %H:%M}' if us else '?'
        a = Text.assemble(('last run  ', DIM), when(tm.get('last')), ('   next ', DIM), when(tm.get('next')),
                          ('\nresult    ', DIM), (sv.get('Result', '?'), GREEN if sv.get('Result') == 'success' else RED),
                          (f'  ({sv.get("ActiveState", "?")})\n', DIM))
        for line in d['log'][-12:]:
            a.append(line[:160] + '\n', RED if 'rror' in line or 'fail' in line.lower() else ORANGE if 'arning' in line else DIM)
        self.query_one('#dp-apply', Card).update(trim(a))
        q = d['liefern']
        self.query_one('#dp-liefern', Card).update(
            Text('liefern runs on the laptop; its queue is not on this host', DIM) if q is None else
            Text.assemble((f'{len(q["warten"])} waiting\n', f'bold {YELLOW}' if q['warten'] else GREEN), *((f'  {x}\n', FG) for x in q['warten']),
                          (f'{len(q["geparkt"])} parked', DIM)))


def journal_line(raw):
    """One `journalctl -o json` line -> coloured text; non-JSON lines (errors, `-- No entries --`) pass through."""
    try:
        e = json.loads(raw)
    except ValueError:
        return Text(raw.decode(errors='replace').rstrip(), ORANGE)
    msg = e.get('MESSAGE', '')
    if isinstance(msg, list):  # journald sends non-UTF-8 messages as a byte array
        msg = bytes(msg).decode(errors='replace')
    prio = int(e.get('PRIORITY', 6) or 6)
    ts = datetime.fromtimestamp(int(e.get('__REALTIME_TIMESTAMP', 0)) / 1e6)
    who = e.get('SYSLOG_IDENTIFIER') or e.get('_COMM') or (e.get('_SYSTEMD_UNIT') or '?').removesuffix('.service')
    return Text.assemble((f'{ts:%m-%d %H:%M:%S} ', DIM), (f'{who[:18]:<18} ', PURPLE), (str(msg).rstrip(), PRIO.get(prio, FG)))


def main():
    os.environ.setdefault('SYSTEMD_COLORS', '0')
    LabDash().run()


if __name__ == '__main__':
    main()
