OFFLINE TEST SUITE

Run from the repository root:

  python -m unittest discover -s tests -p "test_*.py" -v
  npm ci
  node tests/run-lua-tests.cjs

You can run one Lua suite with:

  node tests/run-lua-tests.cjs tooltip
  node tests/run-lua-tests.cjs reminder

All paths resolve relative to the checkout. Tests use invented auction data,
mock API responses, and temporary directories. They do not read real Blizzard
credentials, connect to Blizzard, modify an installed WoW addon, or display
desktop notifications. Windows-specific DPAPI, locking, and ABI checks run
only on Windows; their synthetic credentials stay in temporary test files.

Python tests cover polling, comparisons, repeat auction IDs, changed-only
exports/logging, export recovery, installer CLI routing, and notifications.
Updater tests simulate approval, skipping a version, postponing a decision,
and requesting a skipped update manually. They do not open a Windows dialog.
Lua tests exercise the production addon with mocked WoW APIs, covering item,
crafting and action-bar tooltips, profit before and after fees, missing
prices, and timed reload reminders. The reminder suite extracts its block
from the actual Tooltip.lua source.

The original live Data.lua inspection helper is intentionally not part of
this suite: price_export tests already validate generated output from invented
snapshots. No personal auction snapshot is needed in this repository.

These are offline behavior tests. Actual WoW layout, native secret-value
restrictions, and Windows notification presentation require manual testing.
