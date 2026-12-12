# Forever AH Monitor

[![Checks](https://github.com/Annathroy/forever-ah-monitor/actions/workflows/checks.yml/badge.svg)](https://github.com/Annathroy/forever-ah-monitor/actions/workflows/checks.yml)
[![MIT license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A Windows CMD app and WoW addon that put Blizzard's auction snapshot prices into item tooltips and crafting estimates.

**Current market: WoW Forever · EU · PvP · Alliance.** This is a fixed market, not a universal Retail/Classic or realm-selection tool.

## Install

**[Download the latest installer](https://github.com/Annathroy/forever-ah-monitor/releases/latest).** Choose the `.exe` under Assets, not GitHub's automatic source-code ZIP.

1. Run the installer and choose the app folder and your WoW folder. It accepts `World of Warcraft`, `_forever_`, `Interface`, or `AddOns` and checks the Forever client path.
2. Open the setup README when prompted at the end.
3. Create your own client at the [Battle.net Developer Portal](https://develop.battle.net/access/clients), then run `setup.cmd` to enter your Client ID and Secret locally.
4. Run `start.cmd` or the installed shortcut. You can hide the CMD window from the Windows system tray.
5. Restart WoW once after the first addon install, enable **Forever AH**, and keep Auctionator enabled if you use it.
6. When the Windows notification says new prices are ready, type `/reload` in game.

The installer includes Python. Friends use their own API credentials; no credentials, personal settings, or auction history are shipped. Release installers are not code-signed.

See the [complete setup guide](app/SETUP-README.txt), [app reference](app/README.txt), and [addon reference](app/ADDON-README.txt).

## Features

- Fetches both listings and commodities immediately, then waits **60 seconds** between checks. Longer server `Retry-After` delays are respected.
- Shows timestamped checks and changes in CMD. Unchanged checks leave the saved log, snapshots, and addon export untouched.
- Counts changes to listings, prices, quantities, time remaining, and other auction fields. Record order and transport metadata do not count.
- Sends a Windows notification after a changed addon export succeeds. Windows notification settings can suppress display.
- Preserves Auctionator's Vendor/Auction rows and adds **Auction API** with native coin icons.
- Shows prices on reagents, crafted results, and action-bar items. Spell tooltips show a price only for a confirmed item output. **No auction data** means the snapshot has no usable buyout for that item.
- Shows reagent cost, output value, and estimated **profit before and after the 5% AH cut** in a draggable crafting panel. Assumes one successful sale of the minimum yield. Missing prices never count as zero.
- Hover a recipe on a loot roll, in your bags, or in a chat link to see **Auction API (recipe)** and **Crafted item (each)** separately. The tooltip also estimates reagent cost and profit per craft. The recipe is learned once, so its buyout is not a recurring material cost.
- Provides an hourly in-game reload reminder, deferred during combat. This reminder is time-based; it cannot detect external file changes while WoW's UI is running.
- Automatically checks GitHub for stable releases and asks before updating the app and addon together.

## Windows tray controls

The **Forever AH Monitor** icon appears near the clock when monitoring starts. Check the hidden icons under the arrow if you don't see it. Click once to bring back the running monitor. Right-click for **Open**, **Hide**, or **Exit**.

**Hide** keeps auction checks and notifications running. If Hide is unavailable, run the monitor in its own CMD window. **Exit** lets the current auction check finish and stops the monitor.

## Software updates

**Press U in the running monitor's CMD window** to check GitHub now. Uppercase or lowercase works without Enter. CMD tells you if you're up to date. A check already in progress won't be duplicated. The shortcut works even with automatic checks off and leaves that setting unchanged.

The shortcut requires 0.4.5 or later. On 0.4.2–0.4.4, accept the existing Windows update prompt, or stop the monitor and run `update.cmd` to get it sooner.

Starting with 0.4.6, the update prompt and tray menu use each display's Windows scaling. The prompt offering 0.4.6 still uses the previous version's display settings.

**Starting with 0.4.2, you decide whether to install each release.** The installed app checks GitHub when due at startup, then every six hours in the background. Auction checks continue every minute while the Windows prompt is open.

- **Yes** downloads the installer and verifies its SHA-256 checksum and GitHub asset digest when available. After the current auction check finishes, the monitor closes, updates the app and addon in the saved folders, and restarts. Settings and auction history stay in place. Type `/reload` in WoW after the notification. A future release that adds addon files may require a WoW restart.
- **No** skips that version in background checks. Press **U** to reconsider. A newer release gets its own prompt.
- **Cancel** or closing the prompt defers the decision until the next check.

**Upgrading from 0.4.0 or 0.4.1:** These versions download the installer and pause the monitor first. Setup then asks before replacing files. The default is **No**. If you decline or the prompt times out, the old updater may report a failed update and ask again after 24 hours.

**Upgrading from 0.3.0:** Install the latest release once into your existing app and WoW folders to get the updater. Your API setup stays in place.

No GitHub account or extra API key is needed. A source checkout does not install updates over itself. The updater uses the public [GitHub Releases API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release); project maintainer access to the release channel remains the trust boundary. Checksums detect damaged or mismatched downloads; they are not publisher signatures.

From CMD in the installed app folder:

| Command | Action |
| --- | --- |
| `start.cmd --check-update` | Check without downloading or installing |
| `update.cmd` | Check now and ask before installing, even for a skipped version; stop the monitor first |
| `start.cmd --auto-update off` | Disable background software checks; stop the monitor first |
| `start.cmd --auto-update on` | Re-enable background software checks; stop the monitor first |
| `start.cmd --auto-update status` | Show the saved setting |
| `start.cmd --version` | Show the app version |

Network failures leave monitoring running. Failed installations restore backed-up app/runtime and owned addon code, then try to restart the monitor. Background checks wait 24 hours before offering the same failed version again; press **U** to retry sooner. Details are in `updates/result.json` and the temporary update folder's `install.log`. If Windows prevents restarting, open `start.cmd` or rerun the latest installer. Updates require write access to the existing folders and do not request administrator privileges.

## Price meaning and limits

Prices are the lowest positive buyout per individual item in Blizzard's published snapshot, **not completed-sale prices or live AH prices**. Checking every minute does not make Blizzard publish new data every minute.

Missing prices are unavailable, never free ingredients. Variant prices are marked `from`; they are minima across variants of a base item. Crafting estimates include selected optional materials and value materials you already own at their API asking price. Salvage/recraft estimates are unavailable. No game memory access, input automation, or automatic reload is used.

## In-game commands

| Command | Action |
| --- | --- |
| `/fah` | Show loaded prices, source age, and market |
| `/fah reload` | Reload outside combat |
| `/fah notify on\|off\|status` | Control the hourly in-game reminder |
| `/fah crafting on\|off` | Show/hide the crafting panel for this session |

## Project layout

```text
app/                    Python monitor, CMD launchers, end-user guides
  addon/ForeverAH/       Lua addon and empty price-data template
installer/              Inno Setup wizard source
scripts/                Verified runtime staging and installer build
tests/                  Offline Python and Lua behavior tests
.github/workflows/      Automated checks, installer artifacts, tagged releases
```

## Develop and test

Use Python 3.11+ and Node.js 24+ with npm. The Python app has no third-party runtime dependencies. Its saved credentials and desktop notifications require Windows.

```sh
python -m unittest discover -s tests -p "test_*.py" -v
python -m unittest discover -s scripts -p "test_*.py" -v
npm ci
npm test
```

Tests use synthetic data and mocked credentials. They do not call Blizzard, send desktop alerts, or touch a real WoW installation. Offline Lua tests cannot replace an in-game visual check.

To run directly from source on Windows:

```powershell
python app/app.py --setup
python app/app.py --install-addon "C:\Games\World of Warcraft\_forever_\Interface\AddOns"
python app/app.py
```

The CMD launchers expect the bundled runtime; use the installer or build its payload first.

## Build the installer

From a Windows checkout with Python available:

```powershell
.\scripts\build-installer.ps1 -BootstrapCompiler
```

Or use an existing Inno Setup compiler:

```powershell
.\scripts\build-installer.ps1 -ISCC "C:\Program Files\Inno Setup 7\ISCC.exe"
```

The build downloads the pinned Python embeddable distribution, verifies its SHA-256, and stages only an explicit allowlist. Compiler bootstrap verifies the pinned download and its publisher signature. Generated runtime files stay in `.build/`; the installer and checksum appear in `dist/`.

Read [architecture and data handling](docs/ARCHITECTURE.md) and [contribution guidance](CONTRIBUTING.md) before changing exports or packaging.

## Releases and contributions

Pull requests run offline tests and build an installer artifact on Windows. The same workflow on `main` provides a downloadable build artifact. Maintainers publish a version tag such as `v0.4.2` to build a GitHub Release with the installer and checksum. Set the same version in `app/version.py`, `app/addon/ForeverAH/ForeverAH.toc`, `installer/build-config.json`, `installer/ForeverAH.iss`, and package metadata. Only publish tested, stable releases: installed apps use this repository as their update source.

Use [Issues](https://github.com/Annathroy/forever-ah-monitor/issues) for bugs and feature requests. Include the app/addon version and relevant error text; do not attach `config.json` or secrets.

## License and credits

Project code is [MIT licensed](LICENSE). Bundled Python and its components retain their own licenses; the installer includes `runtime/LICENSE.txt`. Fengari is a development-only Lua test dependency. See [third-party notices](THIRD-PARTY-NOTICES.txt).

This is an independent community project, not affiliated with or endorsed by Blizzard Entertainment. Auctionator remains a separate addon.

## Buy me a coffee

Link if You would like to support me: https://buymeacoffee.com/annathroy
