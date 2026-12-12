# Changelog

## 0.4.6 — 2026-12-12

- Show a tray icon as soon as monitoring starts. Click to restore the window or right-click for **Open**, **Hide**, and **Exit**. The monitor keeps checking while hidden.
- Use per-monitor Windows scaling for the update prompt and tray menu to reduce blur on high-DPI displays.

## 0.4.5 — 2026-12-12

- Press **U** in the running monitor to check GitHub immediately, even for a skipped release or with automatic checks off. Auction checks continue while you decide whether to update.

## 0.4.4 — 2026-12-12

- Remove auction prices and missing-data warnings from spells without an identified item output. Reagents mentioned by a spell no longer count as its product.
- Use the recipe index to identify crafted items when the profession API has no output data. Keep **No auction data** for a confirmed item without a buyout.

## 0.4.3 — 2026-12-12

- Fix recipe loot rolls showing the crafted result's buyout in place of the recipe itself.
- Show the recipe and crafted item's separate prices, required reagent cost, minimum batch value for multiple outputs, and estimated profit before and after the 5% AH cut. Also works on recipe links and bag items.
- Keep known prices visible when a schematic or buyout is missing. Incomplete recipes never show a guessed profit.

## 0.4.2 — 2026-12-12

- Ask for permission in Windows before downloading and installing an app and addon update. Background checks still run every six hours.
- Choose **No** to skip a version or **Cancel** to decide at the next check. Stop the monitor and run `update.cmd` to reconsider sooner.
- Ask before replacing files when upgrading from 0.4.0 or 0.4.1. Those clients download the installer and pause the monitor before the prompt.

## 0.4.1 — 2026-12-12

- Show estimated crafting profit before and after the 5% Alliance AH cut, assuming one successful sale of the minimum yield.
- Show Auction API prices on action-bar items and spells with identifiable item outputs.
- Label missing buyouts as **No auction data** in tooltips and crafting estimates. Distinguish missing item or recipe information from missing prices.

## 0.4.0 — 2026-12-11

- Automatic stable GitHub release checks every six hours while the monitor runs.
- Verified installer downloads, safe shutdown, app/addon installation into saved folders, and automatic restart.
- Preserved credentials, auction history, price data, and custom data directories.
- Backups of app/runtime and owned addon code for failed-install recovery; 24-hour failed-version cooldown.
- Manual update/check commands, persistent opt-out, version command, and Windows update/reload notice.
- Offline updater tests and Windows installer smoke coverage for successful updates and failed-update recovery.
- Existing 0.3.0 users need one final manual installation to acquire the updater.

## 0.3.0 — 2026-12-10

- First public source and installer release.
- One-minute API checks, changes-only snapshot/log/export writes, and Windows export notifications.
- Auction API tooltip rows alongside Auctionator, crafting tooltips and recipe cost/profit estimates.
- Hourly in-game reload reminders with combat deferral.
- Installer with app/WoW folder choices, optional desktop shortcut, and setup README.
- Portable offline tests, verified dependency staging, and automated installer builds.
