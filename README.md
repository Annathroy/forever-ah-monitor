# Forever AH Monitor

**WoW Forever · EU PvP · Alliance only**

See Auction House buyouts in item tooltips and estimate crafting profit before and after the 5% auction fee. Works with or without Auctionator.

**[Download for Windows](https://github.com/Annathroy/forever-ah-monitor/releases/latest)** — Choose the `.exe` under **Assets**. The unsigned installer includes the app, addon and Python. Requires 64-bit Windows 10 (1809 or later) or Windows 11.

## First-time setup

1. Run the installer. Choose an app folder, then select your `World of Warcraft` or `_forever_` folder.
2. Create a free API client in the [Battle.net Developer Portal](https://community.developer.battle.net/access/clients).
3. Open `setup.cmd` in the app folder. Paste your **Client ID**, press Enter, then repeat for your **Client Secret**. Both inputs are hidden. Keep your secret private.
4. Run `start.cmd` and wait for **item prices ready**. Leave the monitor running.
5. Enable **Forever AH** in WoW’s AddOns list. Restart WoW if it’s missing.

## In game

Hover over an item in your bags or on your action bar. **Auction API** shows the lowest buyout per item in the loaded Blizzard snapshot. Spells that create a known item show its price too. **No auction data** means there’s no usable buyout.

Recipe tooltips show the recipe and crafted item prices separately, even on loot rolls. Open a profession to see material costs and estimated profit per craft.

**Type `/reload` when Windows says new prices are ready.** The app checks about once a minute, but Blizzard publishes snapshots on its own schedule. The hourly reminder can appear even if nothing changed. Use `/fah` to check how old your prices are.

## Windows controls

- Click the tray icon to open the monitor. Right-click for **Open**, **Hide** or **Exit**. Checks continue while hidden.
- Press **U** in the monitor window to check for updates. By default, the monitor checks GitHub every six hours and asks before downloading an update for both the app and addon.

[Setup help](app/SETUP-README.txt) · [App commands](app/README.txt) · [Addon guide](app/ADDON-README.txt) · [Report a bug](https://github.com/Annathroy/forever-ah-monitor/issues) · [Buy me a coffee](https://buymeacoffee.com/annathroy)

[Contributing](CONTRIBUTING.md) · [How it works](docs/ARCHITECTURE.md) · [Changelog](CHANGELOG.md) · [MIT license](LICENSE) · [Third-party notices](THIRD-PARTY-NOTICES.txt)

Independent community project. Blizzard Entertainment does not sponsor or endorse it.
