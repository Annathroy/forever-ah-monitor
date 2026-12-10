# Architecture and data handling

## Companion app

`app/app.py` uses Blizzard OAuth client credentials and fetches two feeds from `eu.api.blizzard.com`, with namespace `dynamic-forever-eu`, ruleset `1`, and auction house `110`:

```text
/data/wow/ruleset/1/auctions/110
/data/wow/ruleset/1/auctions/110/commodities
```

Both feeds must succeed and validate before a new snapshot is committed. Conditional requests reuse cached rows on HTTP 304. The monitor waits 60 seconds after completing a check; server-requested retry delays can extend that wait.

The fingerprint covers canonicalized auction records. Exact duplicate records are removed; different records sharing an auction ID are retained. Response ordering, ETags, and Last-Modified metadata are not auction changes.

`data/latest.json` is the latest different snapshot, `previous.json` the preceding different snapshot. Unchanged probes update only `status.json` and the console. The persistent log records new snapshot/change summaries and completed exports.

## Price export

`price_export.py` calculates minimum unit buyouts using exact fractions, rounding the final minimum up to a whole copper. Listings divide buyout by stack size; commodities use unit price. Bid-only and zero-price rows do not supply a buyout. Item variants are flagged when pooled under a base item ID.

The generated `Data.lua` contains numeric data and fixed metadata, never credentials or executable API strings. Writes use temporary files and atomic replacement. An unchanged committed snapshot produces identical bytes and does not rewrite the file. Failed exports are retried after the next successful probe.

## Addon

`Data.lua` loads before `Tooltip.lua`. The modern `TooltipDataProcessor` item callback appends an Auction API row to regular item and item-reference tooltips. It preserves Auctionator's rows and skips inaccessible/forbidden contexts.

Crafting resolves actual reagent/output item IDs instead of treating recipe spell IDs as items. It values selected materials, fills unallocated required quantities with the cheapest priced eligible option, and marks missing inputs incomplete. Output uses the minimum yield; profit excludes AH fees. Recraft and salvage are not valued.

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
