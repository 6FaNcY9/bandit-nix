"""Read-only data collectors for labdash. Every function only reads (/proc, /sys, systemctl, journalctl, tailscale, ss).

The parse_* functions are pure so tests can feed them fixed text.
"""
import json
import os
import re
import socket
import ssl
import struct
import subprocess
import time
import urllib.request
from pathlib import Path

import psutil

HUB = os.environ.get('LABDASH_HUB', 'https://bandit-lab.tail7facc9.ts.net:8445')  # mcbots hub, same default as botchef
MC = (os.environ.get('LABDASH_MC_HOST', '127.0.0.1'), int(os.environ.get('LABDASH_MC_PORT', '25565')))

# Base NixOS/systemd units that are not "the lab's services"; shown only with the "all" switch.
BORING = re.compile(
    r'^(systemd-|dbus|getty@|serial-getty@|autovt@|user@|user-runtime-dir@|polkit|nscd|sshd|dhcpcd|NetworkManager|kmod|modprobe@|'
    r'nix-daemon|nix-gc|nix-optimise|reload-|udisks|accounts-daemon|rtkit|upower|wpa_supplicant|avahi|chronyd|cron|auditd|audit|acpid|'
    r'earlyoom|lvm|mount-|nixos-|network-|resolvconf|suid-|logrotate|firewall|kbd|dm-event|post-resume|pre-sleep|save-hwclock|'
    r'home-manager-|linger-|mdmonitor|nvidia-persistenced|mkswap|fwupd|bluetooth|ModemManager|power-profiles|thermald|fstrim|'
    r'shadow|sysstat|irqbalance|smartd|dbus-broker|gcr-ssh-agent|xdg-|pipewire|wireplumber|tailscaled-autoconnect|generate-shutdown)')


def run(cmd, timeout=5):
    """(rc, stdout). rc -1: missing or timed out; a negative signal number means it crashed (nvidia-smi segfaults)."""
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, errors='replace')
    except (FileNotFoundError, subprocess.TimeoutExpired, PermissionError):
        return -1, ''
    return p.returncode, p.stdout


def human(n, unit='B'):
    for u in ('', 'K', 'M', 'G', 'T', 'P'):
        if abs(n) < 1024 or u == 'P':
            return f'{n:.0f}{u}{unit}' if u == '' else f'{n:.1f}{u}{unit}'
        n /= 1024


def ago(seconds):
    s = int(max(seconds, 0))
    if s >= 86400:
        return f'{s // 86400}d{s % 86400 // 3600}h'
    if s >= 3600:
        return f'{s // 3600}h{s % 3600 // 60:02d}m'
    if s >= 60:
        return f'{s // 60}m{s % 60:02d}s'
    return f'{s}s'


# ---------- overview ----------

def parse_gpu(out):
    rows = []
    for line in out.strip().splitlines():
        f = [x.strip() for x in line.split(',')]
        if len(f) < 6:
            continue
        num = lambda x: float(x) if re.fullmatch(r'[\d.]+', x) else None  # "[N/A]" stays None
        rows.append({'name': f[0], 'temp': num(f[1]), 'util': num(f[2]), 'power': num(f[3]), 'mem_used': num(f[4]), 'mem_total': num(f[5])})
    return rows


def gpu():
    """List of GPUs, or a string saying why there is none (nvidia-smi segfaulted on this driver before)."""
    rc, out = run(['nvidia-smi', '--query-gpu=name,temperature.gpu,utilization.gpu,power.draw,memory.used,memory.total',
                   '--format=csv,noheader,nounits'], timeout=8)
    if rc < -1:
        return f'nvidia-smi crashed (signal {-rc})'
    if rc != 0:
        return 'nvidia-smi not available' if rc == -1 else f'nvidia-smi failed (exit {rc})'
    return parse_gpu(out) or 'no GPU reported'


def temps():
    """Interesting sensors only: CPU package, NVMe, ACPI."""
    out = []
    for chip, entries in (psutil.sensors_temperatures() or {}).items():
        for e in entries:
            if chip == 'coretemp' and not e.label.startswith('Package'):
                continue  # per-core values are noise next to the package value
            out.append((f'{chip} {e.label}'.strip(), e.current, e.high or e.critical))
    return out


def overview():
    vm, sw, freq = psutil.virtual_memory(), psutil.swap_memory(), psutil.cpu_freq()
    return {
        'cpu': psutil.cpu_percent(percpu=True),
        'freq': freq.current if freq else None,
        'load': os.getloadavg(),
        'cores': psutil.cpu_count(),
        'mem': (vm.used, vm.total, vm.available), 'swap': (sw.used, sw.total),
        'uptime': time.time() - psutil.boot_time(),
        'temps': temps(),
        'net': {k: (v.bytes_recv, v.bytes_sent) for k, v in psutil.net_io_counters(pernic=True).items() if k != 'lo'},
        'up': {k: s.isup for k, s in psutil.net_if_stats().items()},
        'procs': len(psutil.pids()),
        'time': time.time(),
    }


# ---------- services ----------

def parse_units(out):
    try:
        return [u for u in json.loads(out or '[]') if u.get('load') != 'not-found']
    except json.JSONDecodeError:
        return []


def units(user=False):
    cmd = ['systemctl'] + (['--user'] if user else []) + ['list-units', '--type=service,timer', '--all', '-o', 'json', '--no-pager']
    return parse_units(run(cmd)[1])


def services(show_all=False):
    """Failed first, then running lab services, then the rest. Each row: unit, active, sub, description, scope."""
    rows = [dict(u, scope='system') for u in units()] + [dict(u, scope='user') for u in units(user=True)]
    if not show_all:
        rows = [u for u in rows if u['active'] == 'failed' or not (BORING.match(u['unit']) or u['active'] == 'inactive'
                                                                   or u['description'].startswith('[systemd-run]'))]  # podman healthcheck timers
    order = {'failed': 0, 'activating': 1, 'deactivating': 1, 'active': 2, 'reloading': 2}
    return sorted(rows, key=lambda u: (order.get(u['active'], 3), u['unit']))


# ---------- network ----------

def parse_tailscale(status, serve):
    """Peers (mullvad exit nodes folded into a count) and Tailscale Services with their local backends."""
    st = json.loads(status or '{}')
    peers, mullvad = [], 0
    for p in (st.get('Peer') or {}).values():
        if 'tag:mullvad-exit-node' in (p.get('Tags') or []):
            mullvad += 1
            continue
        peers.append({'host': p.get('HostName', '?'), 'ip': (p.get('TailscaleIPs') or ['?'])[0], 'os': p.get('OS', ''),
                      'online': bool(p.get('Online')), 'rx': p.get('RxBytes', 0), 'tx': p.get('TxBytes', 0),
                      'via': p.get('CurAddr') or (f"relay {p['Relay']}" if p.get('Relay') else ''),
                      'tags': ','.join(p.get('Tags') or []), 'seen': p.get('LastSeen', '')})
    peers.sort(key=lambda p: (not p['online'], p['host']))
    sv = json.loads(serve or '{}')
    services = []
    for name, s in (sv.get('Services') or {}).items():
        for host, w in (s.get('Web') or {}).items():
            for path, h in (w.get('Handlers') or {}).items():
                services.append((name, f'{host.removesuffix(":443")}{path if path != "/" else ""}', h.get('Proxy') or h.get('Path') or '?'))
    for hostport, w in (sv.get('Web') or {}).items():
        for path, h in (w.get('Handlers') or {}).items():
            services.append(('node:' + hostport.rsplit(':', 1)[-1], hostport, h.get('Proxy') or '?'))
    self_ = st.get('Self') or {}
    return {'self': {'host': self_.get('HostName', '?'), 'ips': self_.get('TailscaleIPs') or [], 'online': self_.get('Online')},
            'peers': peers, 'mullvad': mullvad, 'services': services, 'backend': st.get('BackendState', '?')}


def tailscale():
    rc, status = run(['tailscale', 'status', '--json'])
    if rc != 0:
        return None
    return parse_tailscale(status, run(['tailscale', 'serve', 'status', '--json'])[1])


def parse_ss(out, exposed=None):
    """Listening sockets from `ss -ltnupH`; exposed maps local port -> Tailscale Service name."""
    rows = []
    for line in out.splitlines():
        f = line.split()
        if len(f) < 5:
            continue
        addr, port = f[4].rsplit(':', 1)
        proc = re.search(r'\(\("([^"]+)"', line)
        rows.append({'proto': f[0], 'addr': addr, 'port': int(port) if port.isdigit() else 0,
                     'proc': proc.group(1) if proc else '', 'svc': (exposed or {}).get(port, '')})
    seen, out_rows = set(), []
    for r in sorted(rows, key=lambda r: (r['port'], r['proto'], r['addr'])):
        k = (r['proto'], r['addr'], r['port'])
        if k not in seen:
            seen.add(k)
            out_rows.append(r)
    return out_rows


def ports(ts=None):
    exposed = {}
    for name, _, backend in (ts or {}).get('services', []):
        m = re.search(r':(\d+)', backend.split('//', 1)[-1])
        if m:
            exposed.setdefault(m.group(1), name)
    return parse_ss(run(['ss', '-ltnupH'])[1], exposed)


# ---------- storage ----------

def disks():
    out = []
    for d in sorted(Path('/sys/block').iterdir()):
        if d.name.startswith(('loop', 'ram', 'zram', 'dm-', 'sr')):
            continue
        rd = lambda p: (d / p).read_text().strip() if (d / p).exists() else ''
        size = int(rd('size') or 0) * 512
        if not size:
            continue
        hw = next(iter(sorted((d / 'device').glob('hwmon/hwmon*/temp1_input'))), None) if (d / 'device').exists() else None
        out.append({'dev': d.name, 'model': rd('device/model') or rd('device/name'), 'size': size,
                    'rot': rd('queue/rotational') == '1', 'temp': int(hw.read_text()) / 1000 if hw else None})
    return out


def filesystems():
    """One row per device (btrfs subvolumes share one), statvfs only."""
    by_dev = {}
    for p in psutil.disk_partitions(all=False):
        if p.fstype in ('efivarfs', 'squashfs') or p.mountpoint.startswith(('/nix/store', '/run', '/boot/efi')):
            continue
        by_dev.setdefault(p.device, (p, []))[1].append(p.mountpoint)
    rows = []
    for dev, (p, mps) in by_dev.items():
        try:
            u = psutil.disk_usage(mps[0])
        except OSError:
            continue
        rows.append({'dev': dev, 'fs': p.fstype, 'mounts': sorted(mps, key=len), 'used': u.used, 'total': u.total, 'pct': u.percent})
    return sorted(rows, key=lambda r: r['mounts'][0])


def transfers():
    """Running rsync and SMB sessions, from /proc only (logic of ~/src/transfer-dash/collect.sh). Never opens the files."""
    rsync, smb = [], []
    for p in psutil.process_iter(['pid', 'name', 'cmdline', 'create_time', 'username']):
        name, cmd = p.info['name'] or '', p.info['cmdline'] or []
        if name == 'rsync':
            try:
                rchar = p.io_counters().read_chars
                cur = next((f.path for f in p.open_files()), '')
            except (psutil.AccessDenied, psutil.NoSuchProcess):
                rchar, cur = None, ''
            rsync.append({'pid': p.info['pid'], 'user': p.info['username'], 'age': time.time() - p.info['create_time'],
                          'rchar': rchar, 'file': cur, 'cmd': ' '.join(cmd)[:120]})
        elif name == 'smbd' or (cmd and cmd[0].startswith('smbd: client')):
            m = re.search(r'client \[([^\]]+)\]', ' '.join(cmd))
            if m:
                smb.append({'pid': p.info['pid'], 'client': m.group(1), 'age': time.time() - p.info['create_time']})
    log = Path.home() / 'backup/vinosdata-rsync.log'
    last = ''
    if log.exists():
        with log.open('rb') as fh:
            fh.seek(max(log.stat().st_size - 400, 0))
            last = next((x for x in reversed(fh.read().decode(errors='replace').replace('\r', '\n').splitlines()) if x.strip()), '')
    return {'rsync': rsync, 'smb': smb, 'log': last}


def smart():
    """smartctl needs root; smartd (root) logs its findings to the journal, which we may read."""
    rc, out = run(['journalctl', '-u', 'smartd', '-n', '6', '--no-pager', '-o', 'short', '--no-hostname'])
    return [line for line in out.splitlines() if line.strip() and not line.startswith('-- ')][-6:]


# ---------- minecraft ----------

def _varint(n):
    out = b''
    while True:
        b, n = n & 0x7F, n >> 7
        out += bytes([b | (0x80 if n else 0)])
        if not n:
            return out


def _read_varint(sock):
    n = shift = 0
    while True:
        b = sock.recv(1)
        if not b:
            raise ConnectionError('closed')
        n |= (b[0] & 0x7F) << shift
        if not b[0] & 0x80:
            return n
        shift += 7


def mc_ping(host, port, timeout=2.0):
    """Minecraft server list ping (status only, no login): players, version, motd."""
    with socket.create_connection((host, port), timeout=timeout) as s:
        hs = _varint(0) + _varint(767) + _varint(len(host)) + host.encode() + struct.pack('>H', port) + _varint(1)
        s.sendall(_varint(len(hs)) + hs + b'\x01\x00')
        _read_varint(s), _read_varint(s)
        n, data = _read_varint(s), b''
        while len(data) < n:
            chunk = s.recv(n - len(data))
            if not chunk:
                break
            data += chunk
    return json.loads(data)


def minecraft():
    st = {'units': [u for u in units() if re.match(r'(minecraft-|mc-|docker-mcbots|mcbots)', u['unit'])]}
    marker = Path('/run/mc-sleep/asleep')
    st['asleep'] = marker.exists()
    la = Path('/run/mc-sleep/last-active')
    st['last_active'] = time.time() - la.stat().st_mtime if la.exists() else None
    try:
        st['ping'] = mc_ping(*MC)
    except (OSError, ValueError) as e:
        st['ping'] = str(e) or type(e).__name__
    st['bots'] = None
    if not st['asleep']:  # the hub sleeps with the stack
        try:
            with urllib.request.urlopen(HUB + '/api/state', timeout=4, context=ssl.create_default_context()) as r:
                st['bots'] = json.loads(r.read()).get('bots') or []
        except (OSError, ValueError) as e:
            st['bots'] = str(e)
    return st


# ---------- deploy ----------

def unit_props(unit, *props):
    rc, out = run(['systemctl', 'show', unit, '-p', ','.join(props), '--timestamp=pretty'])
    return dict(line.split('=', 1) for line in out.splitlines() if '=' in line)


def deploy():
    d = {'version': json.loads(run(['nixos-version', '--json'])[1] or '{}'), 'current': os.path.realpath('/run/current-system'),
         'booted': os.path.realpath('/run/booted-system')}
    gens = []
    prof = Path('/nix/var/nix/profiles')
    for link in prof.glob('system-*-link'):
        try:
            gens.append((int(link.name.split('-')[1]), link.lstat().st_mtime, os.path.realpath(link)))
        except (ValueError, OSError):
            pass
    d['generations'] = sorted(gens, reverse=True)[:8]
    try:  # list-timers resolves monotonic timers to wall-clock time, `systemctl show` does not
        d['timer'] = json.loads(run(['systemctl', 'list-timers', '--all', '-o', 'json', 'lab-update-apply.timer'])[1])[0]
    except (ValueError, IndexError):
        d['timer'] = {}
    d['service'] = unit_props('lab-update-apply.service', 'ActiveState', 'Result', 'ExecMainExitTimestamp')
    d['log'] = run(['journalctl', '-u', 'lab-update-apply', '-n', '14', '--no-pager', '-o', 'short', '--no-hostname'])[1].splitlines()
    q = Path.home() / '.local/state/liefern'  # only exists where liefern runs (the laptop)
    d['liefern'] = {k: sorted(p.name for p in (q / k).glob('*') if not p.name.endswith('.eintrag')) for k in ('warten', 'geparkt')} if q.exists() else None
    return d
