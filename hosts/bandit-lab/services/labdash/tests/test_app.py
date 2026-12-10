"""Pilot tests: mouse clicks and keys drive the UI (no real system calls: collectors are faked)."""
import pytest
from textual.widgets import Checkbox, DataTable, Input, TabbedContent

from labdash import app as A

UNITS = [{'unit': 'grafana.service', 'active': 'active', 'sub': 'running', 'description': 'Grafana', 'scope': 'system'},
         {'unit': 'wf-fixfinder.service', 'active': 'active', 'sub': 'running', 'description': 'fix', 'scope': 'user'}]


@pytest.fixture
def fake(monkeypatch):
    calls = []
    monkeypatch.setattr(A.c, 'services', lambda show_all=False: UNITS)
    monkeypatch.setattr(A.c, 'units', lambda user=False: [])
    monkeypatch.setattr(A.c, 'gpu', lambda: 'nvidia-smi crashed (signal 11)')
    monkeypatch.setattr(A.c, 'run', lambda cmd, **k: (0, 'status of ' + cmd[-1]))

    async def no_journal(self):
        calls.append((self.query_one('#f-unit', Input).value, self.query_one('#f-err', Checkbox).value))
    monkeypatch.setattr(A.LabDash, 'follow_journal', no_journal)
    return calls


async def test_click_tab_and_unit_opens_its_log(fake):
    app = A.LabDash()
    async with app.run_test(size=(140, 40)) as pilot:
        await pilot.click('#--content-tab-services')  # mouse on the tab label
        await pilot.pause(0.3)
        assert app.query_one(TabbedContent).active == 'services'
        table = app.query_one('#svc', DataTable)
        assert table.row_count == 2
        await pilot.click('#svc', offset=(10, 3))  # second data row: border is y=0, header y=1
        await pilot.pause(0.3)
        if app.query_one(TabbedContent).active != 'logs':  # first click highlights, second selects
            await pilot.click('#svc', offset=(10, 3))
            await pilot.pause(0.3)
        assert app.query_one(TabbedContent).active == 'logs'
        assert app.query_one('#f-unit', Input).value == 'user:wf-fixfinder.service'
        assert fake[-1] == ('user:wf-fixfinder.service', False)


async def test_keys_switch_tabs_and_enter_selects(fake):
    app = A.LabDash()
    async with app.run_test(size=(140, 40)) as pilot:
        await pilot.press('2')
        await pilot.pause(0.3)
        assert app.query_one(TabbedContent).active == 'services'
        app.query_one('#svc', DataTable).focus()
        await pilot.press('enter')
        await pilot.pause(0.3)
        assert app.query_one(TabbedContent).active == 'logs'
        assert app.query_one('#f-unit', Input).value == 'grafana.service'
        app.query_one('#f-err', Checkbox).focus()
        await pilot.press('space')  # toggling "errors only" restarts the journal with -p err
        await pilot.pause(0.3)
        assert fake[-1] == ('grafana.service', True)


async def test_crashing_gpu_shows_text_not_crash(fake):
    app = A.LabDash()
    async with app.run_test(size=(140, 40)) as pilot:
        await pilot.pause(0.5)
        assert 'crashed' in str(app.query_one('#ov-gpu').render())


async def test_cards_render_text(fake):
    """Regression: rich's Text.rstrip() returns None, which once left the deploy and transfer cards empty."""
    app = A.LabDash()
    async with app.run_test(size=(140, 40)) as pilot:
        app.show_deploy({'version': {'nixosVersion': '26.11'}, 'current': '/nix/store/abc-sys', 'booted': '/nix/store/abc-sys',
                         'generations': [(574, 0, '/nix/store/abc-sys')], 'timer': {}, 'service': {'Result': 'success'},
                         'log': ['line one'], 'liefern': None})
        app.show_storage(([], [], {'rsync': [{'pid': 1, 'user': 'vino', 'age': 5, 'rchar': 10, 'file': '/x', 'cmd': 'rsync'}],
                                   'smb': [], 'log': ''}, []))
        await pilot.pause(0.2)
        assert '26.11' in str(app.query_one('#dp-sys').render()) and '574' in str(app.query_one('#dp-sys').render())
        assert 'line one' in str(app.query_one('#dp-apply').render())
        assert 'laptop' in str(app.query_one('#dp-liefern').render())
        assert 'rsync' in str(app.query_one('#st-xfer').render())


async def test_number_key_focuses_table_so_arrows_work(fake):
    app = A.LabDash()
    async with app.run_test(size=(140, 40)) as pilot:
        await pilot.press('2')
        await pilot.pause(0.3)
        assert app.focused is app.query_one('#svc', DataTable)
        await pilot.press('down')
        assert app.query_one('#svc', DataTable).cursor_row == 1
