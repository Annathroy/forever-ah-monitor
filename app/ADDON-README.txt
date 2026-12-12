FOREVER AH TOOLTIP ADDON

Target: WoW Forever 1.60.1 / EU / PvP / Alliance / Auction House 110.

WHAT YOU WILL SEE

Keep Auctionator enabled. Forever AH preserves its Vendor and Auction rows
and adds a yellow "Auction API" row with white prices and WoW's coin icons.
If Auctionator is not loaded, Forever AH also adds a Vendor row when the
client already has the item's vendor sell price cached.

Auction API is the lowest positive buyout per individual item in Blizzard's
latest downloaded snapshot. It is an asking price, not a completed-sale price.
Listings use buyout divided by quantity; commodities already have unit prices.
Bid-only listings do not supply a buyout. Fractional copper is rounded up.
Exact duplicate API rows are ignored; distinct records sharing an auction ID
are retained. The value is the lowest buyout reported in that snapshot.
"No auction data" means no usable buyout is loaded for that item;
it does not mean the item is worth zero or can never be sold.

Hover an action-bar item or a crafting spell to see the item's unit buyout.
Spell tooltips show an auction row only when WoW's recipe data or the
bundled recipe index identifies a product. Ordinary spells show no price
or warning, even when they mention a reagent. In the professions window,
"Output item unavailable" means the recipe's result could not be identified.

Equipment can have different bonuses or suffixes under one base item ID.
"from" before a price identifies a minimum pooled across item variants,
rather than claiming the hovered variant has that exact price.

SETUP AND UPDATES

1. The installer connects the addon to the WoW folder you select.
   Software updates include both the app and addon after you approve them.
   You only need install-addon.cmd to reconnect or change the saved location:
   install-addon.cmd "D:\Games\World of Warcraft\_forever_\Interface\AddOns"
   Without a saved path it tries the standard Program Files (x86) installation.
2. Restart the monitor with start.cmd after connecting the addon for the first
   time, so it picks up addon.json. Keep its CMD window open.
3. If WoW was already running when the new addon folder was installed, restart
   WoW once if Forever AH is missing from the AddOns list. Enable Forever AH.
4. Hover an item in your bags, bank, or a clicked chat item link.
5. After the CMD app writes newer prices, use /reload in game to load them.
   The app checks every minute and gives a Windows alert after a changed
   export succeeds. Unchanged checks leave Data.lua untouched.

/fah          Shows loaded item count, source age, and the fixed market target.
/fah reload   Requests a UI reload outside combat, equivalent to /reload.
/fah notify on|off|status   Controls the hourly reload reminder.
/fah crafting on|off       Shows/hides the crafting panel for this session.

RELOAD REMINDER

By default, the addon gives a chat message and a short yellow screen notice
once the loaded export's check time is at least one hour old. It waits until
combat ends and reminds at most once per hour, including across UI reloads.
It never reloads automatically. Reminder preferences and throttle time are
saved in ForeverAHSettings; prices are still only read from Data.lua.

This is a time-based reminder to check for updated prices. WoW cannot inspect
a newer file while the UI is running, so the reminder does not claim that
the app has definitely downloaded a new snapshot. Keep the CMD app running.
The Windows alert is the change-triggered notification; the in-game notice
is still an hourly reminder. Windows notification settings can suppress alerts.

CRAFTING

On a loot roll, Auction API (recipe) prices the scroll you're rolling on.
Crafted item (each) is the lowest buyout for one item it makes. This also
works on recipe links and bag items. You don't need the profession open.
The tooltip uses the cheapest priced options for required materials, with
no optional extras. For multiple outputs, Output value shows the minimum
batch. Profit is per craft and excludes the one-time cost of the recipe.
If WoW doesn't provide a usable schematic, you can still see the known
prices, but missing craft estimates show Unavailable.

Reagent and crafted-result item tooltips now show Auction API prices too.
The recipe/spell ID is resolved to the actual reagent or output item; recipe
IDs are not used as item IDs. Ambiguous reagent qualities require a known
displayed item rather than assuming the first quality.

A separate API estimate panel accompanies the profession crafting window.
It values selected materials at their API buyout prices, including materials
you already own, and estimates any unallocated required materials using the
cheapest priced eligible option. Selected optional materials are included.
Unknown item prices and non-gold currencies make the estimate incomplete;
they do not count as free ingredients, and profit is unavailable in that case.

The panel estimates one craft using the minimum yield, without bonus procs:
  Profit (before AH fees) = output value minus reagent cost.
  Profit (after 5% AH cut) also subtracts 5% of the output value, with the
  cut rounded down to whole copper. For example, a 10g sale with 8g of
  materials leaves 2g before fees and 1g 50s after fees.

This assumes one successful sale. The returned deposit has no net cost.
Split sales may round differently. Lost deposits on expired or cancelled
listings are excluded. Snapshot asking prices do not guarantee a sale.
"No auction data" appears on estimates that need a missing price. Missing
recipe information is shown as unavailable. Vendor sell prices are never
used as material costs. An enchant without an identifiable AH item output
has no output-price or profit estimate.
Salvage and recrafting estimates are unavailable because their special input
items are not included in the ordinary material list.

The addon cannot read changes to Data.lua while the UI is running. It loads
the exported price table at login/reload. An old tooltip snapshot (over two
hours) gets an age warning; a fresh download of unchanged old API data does
not reset its source age. Missing API source timestamps are marked unknown.

GAME AND DATA HANDLING

The monitor atomically replaces Data.lua only after both AH feeds succeed.
Failed exports keep the existing addon data, and the monitor logs the problem.
The data file is ordinary addon Lua, listed before Tooltip.lua in the TOC;
it is not a SavedVariables file and contains no credentials.

The addon uses Forever's TooltipDataProcessor item and spell callbacks. It skips
forbidden/inaccessible data and comparison/scanner/unsupported contexts. It
handles regular GameTooltip and ItemRefTooltip contexts, not every custom
tooltip another addon may create. The price source is fixed to EU PvP Alliance;
it refuses known Horde/non-EU contexts. PvP ruleset is not detected in game,
so do not use its value as a price for a different ruleset.

If an addon manager offers to replace this locally maintained addon, leave it
unmanaged. The companion controls its generated Data.lua file.

RESEARCH SOURCES

Player measurements of Alliance auction fees:
https://wowfah.com/reports/wow-forever-auction-house-fees-measured

The installed Auctionator v359 supports interface 16001 and uses modern
tooltip callbacks, C_Item.GetItemInfo and native-style money formatting.
Forever client UI source (build 71309; local client was 71346 during research):
https://github.com/Ketho/wow-ui-source-forever/blob/e52e9b10ac9a55e7e3a7956f407da0872bf8a922/Interface/AddOns/Blizzard_SharedXMLGame/Tooltip/TooltipDataHandler.lua

TSM's documented desktop-to-addon data and /reload approach:
https://support.tradeskillmaster.com/en_US/addon/why-does-my-addon-keep-telling-me-no-recent-auctiondb-scan-data-found
https://support.tradeskillmaster.com/how-do-i-fix-an-error-about-appdatalua-being-empty

The application uses normal addon APIs and exported data files.
