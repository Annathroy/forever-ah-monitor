FOREVER AH MONITOR - SETUP GUIDE

WoW Forever / EU / PvP / Alliance

1. INSTALL THE APP AND ADDON

The installer asks for two folders:

  App folder: where Forever AH Monitor and its included Python runtime live.
  The default is your user's Local AppData\Programs\Forever AH Monitor.
  Choose a folder your Windows account can write to, such as a Desktop folder.

  WoW folder: select World of Warcraft, its _forever_ folder, or the Forever
  Interface\AddOns folder. Setup checks for _forever_\Wow.exe and installs only
  its own ForeverAH addon. Retail and other game editions are not accepted.

The installer remembers the chosen game folder and can create a desktop
shortcut. It does not include anyone's API credentials or auction history.
Before reinstalling, stop the monitor with Exit in the tray or Ctrl+C in CMD.
Your existing credentials, auction history, and generated prices are kept.

2. GET FREE BLIZZARD API CREDENTIALS

Open https://develop.battle.net/access/clients and sign in to Battle.net.
Create a client named, for example, Forever AH Monitor. If a redirect URL is
required, use http://localhost:8080. This app does not use a browser callback.
Copy the client ID and client secret for the next step. Keep the secret private.

3. RUN THE LOCAL CREDENTIAL SETUP

From the Start menu, open Forever AH Monitor > Set up API credentials,
or double-click setup.cmd in your chosen app folder.

Paste the client ID and client secret into the two prompts. Input is hidden,
so characters may not appear while you type. Press Enter after each value.
Setup verifies access before saving encrypted credentials for your Windows
account. Run this as your normal user. Do not send the secret to anyone.

If credentials are already configured in this same app folder, skip this step.

4. START MONITORING

Use the Forever AH Monitor desktop/Start menu shortcut, or start.cmd.
The app fetches immediately and waits 60 seconds between checks unless
Blizzard requests a longer retry delay. In CMD, press Ctrl+C to stop or
press U to check for software updates without restarting.

Look for Forever AH Monitor near the clock or under the hidden icons arrow.
Click its icon to restore the window. Right-click for Open, Hide, or Exit.
Hide keeps checks and notifications running. If Hide is unavailable, run the
monitor in its own CMD window. Exit stops it after the current check.

Every check has a timestamp in CMD. Only changed auction data updates the
saved snapshots, change log, and addon export. Windows alerts ask you to
/reload after a changed export succeeds. Windows Do Not Disturb, notification
settings, or full-screen mode can hide an alert; CMD also reports the export.

5. ENABLE THE ADDON IN WOW

Restart WoW once after the first addon installation, then enable Forever AH
in the AddOns list. Keep Auctionator enabled if you use it; its rows stay.

Hover an item, including one on your action bar, to see the lowest buyout
per item in the yellow Auction API row. Spells that create items also show
the price when WoW identifies the result. "No auction data" means there is
no usable buyout in the loaded snapshot.

Open a profession and select a recipe for material cost, output value and
estimated profit before and after the 5% AH cut. The estimate assumes one
successful sale of the minimum yield. Missing prices never count as zero.

After the app exports newer data, type /reload in game to load it.
The Windows alert follows actual exports. The hourly in-game reminder is
time-based: the running addon cannot read a rewritten price file by itself.

Useful commands:
  /fah                    Loaded price count, source age, and market.
  /fah reload             Reload outside combat.
  /fah notify on|off       Enable/disable the hourly in-game reminder.
  /fah crafting on|off     Show/hide the crafting panel for this session.

MOVING WOW, UPDATING, AND REMOVING

Run the installer again to choose a different app or WoW location. Choosing a
different app folder makes a fresh installation; credentials/history are not
automatically migrated. Stop the old copy before using the new one.

install-addon.cmd reinstalls the addon to the remembered game location.
To select another location from CMD, pass its _forever_\Interface\AddOns path
as a quoted argument, or run the installer again.

Windows Settings > Apps can uninstall the packaged app files and shortcuts.
It keeps generated credentials/settings/history and the ForeverAH addon so
your data is not deleted. Remove those remaining folders yourself if desired.
Never delete the whole WoW Interface\AddOns directory to remove this addon.

SOFTWARE UPDATES

  To check now, focus the monitor's CMD window and press U or u without
  Enter. CMD tells you if you're up to date. Pressing U during a check
  won't start a duplicate. It also works when automatic checks are off
  and leaves that setting unchanged.

  The running app checks GitHub for stable releases every six hours. No extra
  API key or GitHub account is needed. From 0.4.2 onward, Windows asks before
  downloading an update. Auction checks continue while you decide.

  Yes: download and verify the installer, update both app and addon in the
  saved folders, then restart the monitor. Use /reload in WoW after the
  update notice. A release adding addon files may require a full WoW restart.
  No: skip this version in background checks. Press U to reconsider.
  Cancel or close the prompt: ask again at the next check.

  Starting with 0.4.6, the update prompt and tray menu use each display's
  Windows scaling. You'll see the change after installing the update.

  To check only, run start.cmd --check-update from CMD.
  To disable background software checks,
  stop the monitor and run start.cmd --auto-update off; use on to re-enable.

  Upgrading from 0.4.2 through 0.4.4: accept the existing update prompt
  or stop the monitor and run update.cmd. The U shortcut starts in 0.4.5.

  Upgrading from 0.4.0 or 0.4.1: those versions download setup and pause the
  monitor first. Setup then asks before replacing files. No is the default.
  If you decline or the prompt times out, the old updater may report a failed
  update and ask again after 24 hours.

  Upgrading from 0.3.0: install this release into the SAME app and WoW folders.
  Your API setup stays in place. Future updates require your approval.

TROUBLESHOOTING

  Failed software update: the helper restores backed-up app/runtime and owned
  addon code, then tries to restart. Open start.cmd if it did not reopen.
  Check updates/result.json and the temporary ForeverAH-Update folder's
  install.log. Background checks wait 24 hours before offering the same failed
  version again. Press U to retry sooner or rerun the latest installer.

  No prices: finish setup.cmd, start.cmd, wait for an ADDON export message,
  then /reload. A freshly installed addon has no data until the first fetch.

  Wrong WoW path: choose the folder containing the Forever client, not Retail.
  A valid Forever client contains _forever_\Wow.exe.

  Cannot write folder: choose a writable app location. For WoW, your account
  needs write access to its own Interface\AddOns\ForeverAH folder. Setup does
  not change permissions across your game installation.

  API/network error: check the CMD message. Previous prices are preserved and
  the app retries. Authentication errors may require running setup.cmd again.

  Stale or missing price: Blizzard publishes snapshots, not live sales.
  Missing buyout data does not mean an item is worth zero. Prices are fixed to
  EU PvP Alliance and must not be used as another market's prices.

README.txt contains app/reference details. ADDON-README.txt explains price
calculations, variant minima, crafting limitations, and addon commands.
