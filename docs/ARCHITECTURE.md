# Architecture and data handling

## Companion app

`app/app.py` uses Blizzard OAuth client credentials and fetches two feeds from `eu.api.blizzard.com`, with namespace `dynamic-forever-eu`, ruleset `1`, and auction house `110`:

```text
/data/wow/ruleset/1/auctions/110
/data/wow/ruleset/1/auctions/110/commodities
```

Both feeds must succeed and validate before a new snapshot is committed. Conditional requests reuse cached rows on HTTP 304. The monitor waits 60 seconds after completing a check; server-requested retry delays can extend that wait.

The fingerprint covers canonicalized auction records. Exact duplicate records are removed; different records sharing an auction ID are retained. Response ordering, ETags, and Last-Modified metadata are not auction changes.

`data/latest.json` holds the most recent distinct snapshot and `previous.json` holds the one before it. Every check updates `status.json` and the console. The persistent log records new snapshots, changes and completed exports, including successful retries when auction data is unchanged.

## Windows tray and dialogs

During continuous monitoring, `windows_alert.py` starts the tray icon on a separate thread before the first price alert. A left-click or **Open** restores the existing window. **Hide** changes only its visibility and is disabled for shared or unsupported terminal windows. **Exit** signals the monitor loop to finish any current fetch, release its locks, and remove the icon.

The tray menu and update prompt request per-monitor DPI awareness on their respective threads when Windows supports it. The version already running draws the approval prompt, so the change takes effect after the upgrade.

## Price export

`price_export.py` calculates minimum unit buyouts using exact fractions, rounding the final minimum up to a whole copper. Listings divide buyout by stack size; commodities use unit price. Bid-only and zero-price rows do not supply a buyout. Item variants are flagged when pooled under a base item ID.

The generated `Data.lua` contains numeric data and fixed metadata. It excludes credentials and executable API strings. Writes use temporary files and atomic replacement. The monitor skips the write when the existing file matches the export. It retries failed exports after the next successful check.

## Addon

`Data.lua` loads before `Tooltip.lua`. The `TooltipDataProcessor` item and spell callbacks preserve Auctionator's rows and skip inaccessible or forbidden contexts. Action slots resolve through `GetActionInfo`. Spell prices require an output from a matching recipe, its schematic, or the bundled spell-to-item index. Nested items alone can be reagents and do not qualify. Slot, macro, and spell IDs are never used as item IDs. An unidentified output adds no rows to a spell tooltip.

Loot rolls and loot slots resolve the original link with `GetLootRollItemLink` and `GetLootSlotLink`. An embedded item link can point at a recipe's output. The recipe index at the end of `Tooltip.lua` maps teaching items to craft spells and, when available, output items. It is generated offline by `scripts/recipe_index.py` from the pinned Forever data in LibProfessionDB. No second addon or extra download is needed at runtime.

The recipe tooltip uses the spell's live schematic without reading the open profession's selections. It quotes the recipe and the output independently. It uses required materials only and never subtracts the scroll as a recurring expense. The profession panel values selected materials. Both views fill unallocated required quantities with the cheapest priced eligible option and mark missing inputs incomplete. A missing buyout shows **No auction data** on affected rows. Missing recipe details are reported separately. Recraft and salvage are not valued.

Output value is the unit buyout times the minimum yield. Before-fee profit subtracts reagent cost. After-fee profit also subtracts `floor(output value in copper / 20)`, based on [measured Alliance auction fees](https://wowfah.com/reports/wow-forever-auction-house-fees-measured). This assumes one successful sale. A refunded deposit has no net cost; expired or cancelled listings and rounding differences from split sales are excluded.

WoW loads exported Lua data at login or `/reload`. The addon cannot use normal APIs to inspect a newer external file during play. Windows alerts follow successful changed exports; the in-game reminder is explicitly time-based and waits until combat ends.

## Credentials and local state

Each user enters their own credentials locally. The saved credential object is encrypted with Windows DPAPI for that Windows account. `addon.json` stores only the installation destination. The source checkout, installer payload, and releases exclude both files and all auction history.

## Installer

Inno Setup installs per user, defaults to a writable Local AppData location, and asks for the WoW path. It validates `_forever_\Wow.exe`, checks write access, rejects unrelated target folders, and invokes the bundled app's addon installer before finalizing setup.

An existing addon must carry the companion's ownership marker. Existing generated prices are preserved if no local snapshot is available. The app uninstaller removes packaged app files and shortcuts while preserving generated settings/history and the separate game addon. It does not recursively delete a game directory or broaden folder permissions.

## Research references

- [Blizzard OAuth sample](https://github.com/Blizzard/oauth-client-sample)
- [Forever API community reports](https://us.forums.blizzard.com/en/blizzard/t/wow-forever-api-what-works-so-far-plus-a-ts-client/60334)
- [Forever house mapping](https://us.forums.blizzard.com/en/blizzard/t/wow-forever-auction-api-what-do-the-5-sets-of-auction-house/60822)
- [Forever client UI source used for compatibility](https://github.com/Ketho/wow-ui-source-forever/tree/e52e9b10ac9a55e7e3a7956f407da0872bf8a922)
- [TSM's documented reload workflow](https://support.tradeskillmaster.com/en_US/addon/why-does-my-addon-keep-telling-me-no-recent-auctiondb-scan-data-found)

The Forever endpoints are based on community observations and live verification, not a published Blizzard compatibility guarantee.

## Software update lifecycle

`app/updater.py` uses the public latest stable release endpoint for the fixed
`Annathroy/forever-ah-monitor` repository. Strict numeric versions prevent
downgrades. Exact asset URLs/names, bounded sizes, HTTPS redirect hosts, SHA-256
sidecars, and optional GitHub asset digests are validated before staging in
`updates/<version>/`. No Blizzard credentials are used or sent to GitHub.

Background checks run every six hours, separately from auction fetching.
Starting with 0.4.2, only an explicit **Yes** authorizes downloading and
installing the offered version. **No** skips that version in background checks;
**Cancel** or closing the prompt defers the decision until the next check.
Settings, the skipped version and deadlines persist in `updates/state.json`;
server backoff and failed-install cooldowns prevent retry loops.

The installed monitor accepts **U** or **u** in its CMD window without Enter.
It uses the same background worker as scheduled checks and never launches
a second check while one is running. Like `update.cmd`, the shortcut can
ask again about a skipped release and works without enabling automatic
checks. The `--check-update` command checks metadata without prompting or
downloading the installer.

Only marked Windows installations can apply updates. `update_handoff.py` copies the
helper outside the app, sends a JSON request, and waits for a validation
handshake. After finishing a complete auction check, the monitor exits with
code 42 so its launcher closes without pausing. The helper waits for process
exit and acquires the app-wide lock before replacing runtime or app files.
The app also retains its data-directory lock. Other monitors are not killed.

`update-helper.ps1` verifies the checksum again, backs up app/runtime and owned
addon code, and invokes the installer with saved app/WoW/custom-data paths.
The installer never packages credentials or generated data. The helper checks
the installed version and restarts the bundled Python console. On failure it
restores code backups and records `updates/result.json`; uninstall registry
metadata is managed by Inno and is not part of this code backup. If an installer
is still running after ten minutes, the helper records the timeout and leaves
it alone rather than restoring files underneath it or starting a second app.

The 0.4.0 and 0.4.1 clients download the installer and exit before they can
ask for permission. For these upgrades, installers from 0.4.2 onward ask before
replacing files. No is the default and a timeout does not grant permission.
The old helper can report a declined update as a failure and retry after
the 24-hour cooldown.

The checksum protects integrity, not a compromised project maintainer account.
Release publishing is the trust boundary; only tested stable releases should
be made latest. Temporary code backups contain no API credentials or auction
history. Old cache/backup folders may be removed manually after a successful
update while the monitor is stopped.
