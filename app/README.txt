FOREVER AH MONITOR
WoW Forever / Europe / PvP / Alliance

This Windows command-line app checks Blizzard's Auction House snapshots. Each
check shows a timestamp, whether auction data changed, and the next check time.
Checks run every minute. Only new auction versions are written to monitor.log,
the saved snapshots, and the addon's price file. status.json records each check.
Its Forever AH companion addon displays those prices in item tooltips after
login or /reload. These are published API snapshots, not live AH prices.

FIRST-TIME SETUP

Python 3.15.3 is included: no separate Python installation is needed. Keep this
entire folder together, including runtime/. RUNTIME.txt records its source
and license information.

1. Sign in with your Battle.net account at:
   https://develop.battle.net/access/clients
2. Create an API client. Give it a name such as Forever AH Monitor. If the form
   requires a redirect URL, use http://localhost:8080. This app uses client-credentials
   authentication, so it does not use a browser callback.
3. Keep the new client ID and client secret handy. Blizzard API access is free;
   you do not need a paid data service or a server for this local app.
4. Double-click setup.cmd, or open this folder in CMD and run:

   setup.cmd

5. Enter the client ID and secret when prompted. Both inputs are hidden.
   Enter the secret only in the local setup prompt, never in chat. Setup
   verifies the credentials by requesting an API token before saving them.
6. Double-click start.cmd, or start the monitor from CMD:

   start.cmd

Press U in CMD to check GitHub for updates. Press Ctrl+C to stop.
Run setup.cmd again if you need to replace the saved credentials.

WINDOWS TRAY CONTROLS

The Forever AH Monitor icon appears near the clock when monitoring starts.
Check the hidden icons under the arrow if needed. Click once to restore the
running monitor or right-click for these options.

   Open   Bring the existing CMD window to the front.
   Hide   Keep checks and notifications running with the window hidden.
   Exit   Stop the monitor after the current auction check finishes.

Hide is unavailable in shared or unsupported terminal windows. Run the
monitor in its own CMD window to use Hide.

COMMANDS

   setup.cmd          Configure credentials (python app.py --setup).
   start.cmd          Start continuous monitoring.
   start.cmd --once   Check once, show the suggested next interval, then exit.
   start.cmd --status Show the saved monitor status.
   install-addon.cmd Install/update the companion addon and connect exports.
   start.cmd --export-addon  Export the saved snapshot without a new API call.

install-addon.cmd reuses the WoW location saved by the installer. To select a
different location, pass its _forever_\Interface\AddOns folder, for example:
   install-addon.cmd "D:\Games\World of Warcraft\_forever_\Interface\AddOns"
Without a saved location, the helper tries the standard Program Files (x86)
World of Warcraft installation, then asks you to provide the correct path.

IN-GAME PRICES

The companion addon lives in the game's _forever_/Interface/AddOns/ForeverAH
folder. It preserves Auctionator's tooltip rows and adds a yellow Auction API
row with native coin icons, including on action-bar items and spells with an
identifiable item output. The crafting panel shows estimated profit before
and after a 5% AH cut. "No auction data" indicates a missing buyout.
See ADDON-README.txt for setup and price meaning.
Restart WoW once if the new addon does not appear in the AddOns list. Enable
Forever AH, then log in. After later exports, use /reload to load new prices.
Use /fah in game to see the loaded data's age and target (EU PvP Alliance).
Keep the monitor running, visible or hidden, to download and export new data.
After changed prices are successfully exported, a Windows notification asks you
to type /reload in WoW. Unchanged checks do not send notifications. Windows
notification settings, Do Not Disturb, or full-screen mode can hide alerts;
the timestamped ADDON message in CMD also confirms when an export is ready.
The in-game reminder remains time-based because normal addon APIs cannot read
the companion's changed price file until login/reload.

CHECK TIMING

The app checks immediately when started.

   First successful fetch: save a baseline; next check in 1 minute.
   Changed auction data:   save/export the new version; next in 1 minute.
   Unchanged auction data:  keep existing files; next check in 1 minute.
   Failed check:           keep the previous good snapshot; retry in 1 minute.
   Server-requested delay: honor Blizzard's Retry-After if longer than 1 minute.

The wait begins after each check finishes; API requests can take additional
time. Unchanged checks and errors are shown in CMD and status.json, without
appending to monitor.log. An export that fails is retried on the next successful
check even if the API data is unchanged. Windows alerts follow successful new
exports, so a failed download or export never claims new prices are ready.

All actual auction-record changes count, including listing, price, quantity,
or time-left changes. Reordering records or changing response metadata alone
does not count. Exact duplicate rows are ignored. If Blizzard publishes distinct
records with the same auction ID, all distinct records are kept and compared,
and the monitor prints a source note. Changes describe API records, not sales.
Both the listings and commodities feeds must succeed before
the saved snapshot is updated. Restarting the app keeps the previous
successful snapshot available for comparison.
Blizzard appears to publish Forever snapshots about hourly, but can skip an
update. Checking more often cannot make Blizzard publish fresher data.

LOCAL FILES AND CREDENTIALS

The app's data/ folder contains:
   latest.json   Latest distinct successful auction snapshot.
   previous.json Previous different snapshot, once one is available.
   status.json   Last probe, last success, snapshot time, and next check time.
   monitor.log   Timestamped new snapshot/change summaries and completed exports.

Logs rotate automatically, keeping up to three older log files.
The app saves config.json beside app.py. Windows DPAPI encrypts the entire
credential object for the current Windows user. Another user or computer cannot normally
decrypt that saved configuration; run setup.cmd there to enter credentials.
addon.json separately records the companion addon's installation directory.
Only numeric prices and public snapshot metadata are exported to Data.lua;
Blizzard credentials stay in the app. WoW never writes back that price file.

Alternatively, advanced users can supply these environment variables:
   BLIZZARD_CLIENT_ID
   BLIZZARD_CLIENT_SECRET

Do not share config.json or your client secret. No credentials are needed in
this README or in chat. The app obtains and refreshes OAuth tokens itself.

DATA SOURCE

The app uses Blizzard's API at https://eu.api.blizzard.com with namespace
dynamic-forever-eu, ruleset 1, and Auction House 110 (Alliance PvP).

It checks both feeds so commodity auctions are included:
   /data/wow/ruleset/1/auctions/110
   /data/wow/ruleset/1/auctions/110/commodities

The Forever route and house mapping come from community developer reports
on Blizzard's forums, rather than a published Blizzard guarantee. These
routes may change. The app needs working credentials to verify live access.
If setup fails, its error explains an authentication or connection problem.
If monitoring reports an unavailable endpoint, valid credentials alone cannot
fix it; the app keeps the previous good snapshot and retries after 1 minute
(or a longer Retry-After requested by Blizzard).

Blizzard's OAuth example and developer setup:
   https://github.com/Blizzard/oauth-client-sample
   https://develop.battle.net/access/clients

Forever house mapping (community report, November 26, 2026):
   https://us.forums.blizzard.com/en/blizzard/t/wow-forever-auction-api-what-do-the-5-sets-of-auction-house/60822

Forever auction and commodities routes (community report, November 6, 2026):
   https://us.forums.blizzard.com/en/blizzard/t/wow-forever-api-what-works-so-far-plus-a-ts-client/60334

Observed snapshot cadence (independent tracker):
   https://ahprices.com/about

SOFTWARE UPDATES

In 0.4.5 or later, focus the monitor's CMD window and press U or u. No
Enter needed. CMD tells you if you're up to date. Repeated presses won't
start a second check while one is running. You can check even with automatic
checks off, and the shortcut leaves that setting unchanged.

Installed copies check GitHub for stable releases at startup when due and
every six hours while running. From 0.4.2 onward, Windows asks before
downloading each update. Auction checks continue every minute while you decide.

  Yes      Download and verify the installer, then update the app and addon
           after the current auction check finishes. The console reopens.
  No       Skip this version in background checks. Press U to reconsider.
  Cancel   Ask again at the next check. Closing the prompt does the same.

Starting with 0.4.6, the update prompt and tray menu use each display's
Windows scaling. This change takes effect after the upgrade.

App settings, API credentials, history, and saved WoW paths remain.
Use /reload after the Windows update notice. A future addon adding files may
need a full WoW restart. The source checkout never overwrites itself.

Stop the monitor before changing settings or running a manual installation:
  update.cmd                       Check now and ask before installing
  start.cmd --check-update         Check only (no installer download)
  start.cmd --auto-update off      Disable background software checks
  start.cmd --auto-update on       Enable background software checks
  start.cmd --auto-update status   Show the saved setting
  start.cmd --version              Show the application version

On 0.4.2 through 0.4.4, accept the update prompt or stop the monitor and
run update.cmd to get the shortcut.
Versions 0.4.0 and 0.4.1 download setup and pause the monitor before setup
asks to replace files. Version 0.3.0 needs a manual installation to get the
updater. No GitHub account or extra API key is needed. See SETUP-README.txt
for recovery.
