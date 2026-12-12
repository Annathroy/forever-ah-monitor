FOREVER AH MONITOR - SETUP GUIDE
WoW Forever / EU PvP / Alliance only

1. INSTALL

Use 64-bit Windows 10 (version 1809 or later) or Windows 11. Python and the
addon are included. Download the .exe under Assets at
https://github.com/Annathroy/forever-ah-monitor/releases/latest

Choose an app folder you can write to, or keep the default. For the game,
select World of Warcraft or its _forever_ folder. Setup looks for
_forever_\Wow.exe and adds ForeverAH to that client's Interface\AddOns folder.

2. CONNECT YOUR BATTLE.NET ACCOUNT

Sign in at https://community.developer.battle.net/access/clients and create
an API client. You can name it Forever AH Monitor. If the form requires a
redirect URL, use http://localhost:8080. The monitor needs no web server.

Open "Set up API credentials" from the Windows Start menu or double-click
setup.cmd in the app folder. Paste the Client ID and press Enter. Do the
same for the Client Secret. Both entries stay hidden while you type.

Setup checks the credentials and saves them encrypted for your Windows
account. Each person needs their own client. Keep your secret private.
Skip this step if you already set up this installation.

3. START THE MONITOR

Open Forever AH Monitor from the Start menu or double-click start.cmd.
Wait for "item prices ready" on the first successful export.

Keep the app running. Click the tray icon near the clock to open the
window. Right-click for Open, Hide or Exit. Hide keeps checks running.
If Hide is unavailable, run the monitor in its own CMD window.

4. CHECK PRICES IN WOW

Enable Forever AH in the AddOns list. If it is missing, restart WoW.
Auctionator is optional. Its Vendor and Auction rows stay in place.

Hover over an item to see its lowest buyout per unit in the Auction API row.
Open a profession to see material costs and estimated profit before and
after a 5% auction fee. See ADDON-README.txt for details.

The app checks about once a minute. Blizzard can take longer to publish
new data. When Windows or the monitor reports new prices, type /reload
in WoW. The hourly in-game reminder is a timer. It cannot detect new files.

  /fah                       Show the market, price count and data age.
  /fah reload                Reload outside combat.
  /fah notify on|off|status  Control or check the hourly reminder.
  /fah crafting on|off       Show or hide the crafting panel for this session.

SOFTWARE UPDATES

The installed monitor checks GitHub every six hours by default. Press U
in the monitor window to check now. No Enter or GitHub account is needed.

  Yes     Update both the app and addon, then restart the monitor.
  No      Skip this version. Press U to reconsider.
  Cancel  Ask again at the next check. Closing the prompt does the same.

After an update, type /reload in WoW. Restart WoW if new addon files
are missing. See README.txt for update settings and commands.

UPGRADING OLDER VERSIONS

  0.4.2 to 0.4.4   Accept the update prompt or stop the monitor and run
                   update.cmd. The U shortcut starts in 0.4.5.
  0.4.0 or 0.4.1   The monitor downloads setup and pauses first. Setup
                   asks before replacing files. Declining or timing out
                   can show as a failed update and prompt again in 24 hours.
  0.3.0            Run the latest installer in the same app and WoW folders.

TROUBLESHOOTING

  No prices       Check setup.cmd and start.cmd. Wait for the first export
                  and type /reload. "No auction data" on a particular item
                  means there is no usable buyout in the loaded snapshot.
  No alert        Check the ADDON message in CMD. Windows can hide alerts.
  API error       The monitor retries and keeps the last good prices.
                  For login errors, run setup.cmd again.
  Folder error    Check for _forever_\Wow.exe and write access to the app
                  and Interface\AddOns\ForeverAH folders.
  Failed update   The updater tries to restore the previous files. Open
                  start.cmd if needed. Check updates\result.json and the
                  temporary update folder's install.log. Press U to retry.

MOVING OR UNINSTALLING

Stop the monitor before reinstalling. To reconnect WoW, run the installer
again in the same app folder and choose the new WoW folder. Choosing a
different app folder starts fresh without migrating settings or history.
Use install-addon.cmd to reinstall in the saved WoW location.

Uninstalling via Windows Settings keeps your settings, credentials,
price history and the separate ForeverAH addon. To remove the addon,
delete only the ForeverAH folder inside _forever_\Interface\AddOns.
