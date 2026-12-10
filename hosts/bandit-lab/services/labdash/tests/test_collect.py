import json

from labdash import collect as c
from labdash.app import journal_line


def test_parse_gpu_handles_na():
    g = c.parse_gpu('NVIDIA GeForce RTX 4090 Laptop GPU, 50, 0, [N/A], 264, 16376\nbroken line\n')
    assert g == [{'name': 'NVIDIA GeForce RTX 4090 Laptop GPU', 'temp': 50.0, 'util': 0.0, 'power': None, 'mem_used': 264.0, 'mem_total': 16376.0}]


def test_gpu_crash_is_reported(monkeypatch):
    monkeypatch.setattr(c, 'run', lambda *a, **k: (-11, ''))
    assert c.gpu() == 'nvidia-smi crashed (signal 11)'


def test_services_filter_and_order(monkeypatch):
    rows = [{'unit': 'systemd-journald.service', 'load': 'loaded', 'active': 'active', 'sub': 'running', 'description': ''},
            {'unit': 'grafana.service', 'load': 'loaded', 'active': 'active', 'sub': 'running', 'description': ''},
            {'unit': 'smartd.service', 'load': 'loaded', 'active': 'failed', 'sub': 'failed', 'description': ''},
            {'unit': 'gone.service', 'load': 'not-found', 'active': 'inactive', 'sub': 'dead', 'description': ''}]
    monkeypatch.setattr(c, 'run', lambda cmd, **k: (0, '[]' if '--user' in cmd else json.dumps(rows)))
    assert [u['unit'] for u in c.services()] == ['smartd.service', 'grafana.service']  # failed first, even if boring
    assert len(c.services(show_all=True)) == 3
    assert c.parse_units('not json') == []


def test_parse_tailscale():
    status = {'BackendState': 'Running', 'Self': {'HostName': 'bandit-lab', 'TailscaleIPs': ['100.1.1.1'], 'Online': True},
              'Peer': {'a': {'HostName': 'laptop', 'TailscaleIPs': ['100.2.2.2'], 'Online': True, 'OS': 'linux', 'CurAddr': '1.2.3.4:41641'},
                       'b': {'HostName': 'us-lax', 'Tags': ['tag:mullvad-exit-node']},
                       'c': {'HostName': 'albert', 'TailscaleIPs': ['100.3.3.3'], 'Online': False, 'Relay': 'vie'}}}
    serve = {'Services': {'svc:grafana': {'Web': {'grafana.ts.net:443': {'Handlers': {'/': {'Proxy': 'http://127.0.0.1:3000'}}}}}},
             'Web': {'bandit-lab.ts.net:8445': {'Handlers': {'/': {'Proxy': 'http://10.250.77.1:8101'}}}}}
    ts = c.parse_tailscale(json.dumps(status), json.dumps(serve))
    assert [p['host'] for p in ts['peers']] == ['laptop', 'albert'] and ts['mullvad'] == 1
    assert ts['peers'][1]['via'] == 'relay vie'
    assert ('svc:grafana', 'grafana.ts.net', 'http://127.0.0.1:3000') in ts['services']
    assert ('node:8445', 'bandit-lab.ts.net:8445', 'http://10.250.77.1:8101') in ts['services']


def test_parse_ss_dedupes_and_maps_services():
    out = ('tcp LISTEN 0 4096 127.0.0.1:3000 0.0.0.0:* users:(("grafana",pid=1,fd=3))\n'
           'tcp LISTEN 0 4096 127.0.0.1:3000 0.0.0.0:*\n'
           'tcp LISTEN 0 128 [::]:22 [::]:*\n')
    rows = c.parse_ss(out, {'3000': 'svc:grafana'})
    assert [(r['addr'], r['port'], r['proc'], r['svc']) for r in rows] == [('[::]', 22, '', ''), ('127.0.0.1', 3000, 'grafana', 'svc:grafana')]


def test_varint_roundtrip():
    class S:
        def __init__(self, b): self.b = b
        def recv(self, n): x, self.b = self.b[:n], self.b[n:]; return x
    for n in (0, 1, 127, 128, 300, 2 ** 21):
        assert c._read_varint(S(c._varint(n))) == n


def test_journal_line_bytes_message_and_passthrough():
    line = json.dumps({'__REALTIME_TIMESTAMP': '1765380000000000', 'PRIORITY': '3', 'SYSLOG_IDENTIFIER': 'x', 'MESSAGE': list(b'hi\xff')}).encode()
    t = journal_line(line)
    assert 'x' in t.plain and t.plain.endswith('hi�')
    assert journal_line(b'-- No entries --\n').plain == '-- No entries --'


def test_human_and_ago():
    assert c.human(512) == '512B' and c.human(2048) == '2.0KB'
    assert c.ago(59) == '59s' and c.ago(3700) == '1h01m' and c.ago(90000) == '1d1h'
