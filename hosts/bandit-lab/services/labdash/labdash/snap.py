"""labdash-snap OUTDIR [COLSxROWS]: render every tab once with live data and save SVG screenshots (headless, read-only)."""
import asyncio
import sys
from pathlib import Path

from .app import LabDash

TABS = ['overview', 'services', 'storage', 'net', 'logs', 'minecraft', 'deploy']


async def snap(out, size):
    app = LabDash()
    async with app.run_test(size=size) as pilot:
        await pilot.pause(3)  # psutil needs two samples for rates
        for i, tab in enumerate(TABS, 1):
            await pilot.press(str(i))
            await pilot.pause(6 if tab in ('net', 'minecraft', 'services') else 3)
            print(app.save_screenshot(filename=f'{i}-{tab}.svg', path=str(out)))


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else '.')
    out.mkdir(parents=True, exist_ok=True)
    cols, rows = map(int, (sys.argv[2] if len(sys.argv) > 2 else '160x48').split('x'))
    asyncio.run(snap(out, (cols, rows)))


if __name__ == '__main__':
    main()
