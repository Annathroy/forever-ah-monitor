# Changelog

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
