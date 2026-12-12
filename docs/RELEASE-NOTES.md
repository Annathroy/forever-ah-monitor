Windows companion app and addon for **WoW Forever / EU / PvP / Alliance**.

**0.4.3 fixes recipe prices on loot rolls.** Hover a recipe on a roll, in your bags, or in a chat link:

- **Auction API (recipe)** is the scroll's buyout. **Crafted item (each)** is one finished item's buyout.
- Reagent cost and profit before and after the 5% AH cut are per craft. The recipe is learned once and isn't charged on every craft. The estimate uses the cheapest priced required options and the minimum yield, without optional materials.
- No profession window is required. If WoW can't supply the recipe details, the tooltip keeps known prices visible and marks incomplete estimates unavailable.

On **0.4.2**, accept the Windows prompt to update, then type `/reload` in WoW.

If you're on **0.4.0 or 0.4.1**, the old updater downloads setup and pauses the monitor first. Setup asks before replacing files. Choose **Yes** to install 0.4.3. **No** is the default. If you decline or the prompt times out, the old updater may report a failed update and ask again after 24 hours.

From **0.4.2 onward**, Windows asks **before downloading** each new release. Checks run every six hours while the monitor is open. **No** skips that version in background checks. **Cancel** or closing the prompt defers the decision until the next check. To reconsider sooner, stop the monitor and run `update.cmd`. To check without downloading, run `start.cmd --check-update`.

On **0.3.0**, install `Forever-AH-Setup-0.4.3.exe` into your existing app and WoW folders. Your credentials and history stay in place. After any successful update, type `/reload` in WoW.

**Also included if you're coming from 0.4.0 or earlier:**

- Select a recipe to compare profit before and after the Alliance AH's 5% cut. The estimate assumes one successful sale of the minimum output. It excludes lost deposits from cancelled or expired listings.
- Hover an action-bar item or a spell with an identifiable item output to see the lowest buyout per item. Ordinary combat spells have no price row.
- **No auction data** means a buyout is missing. Affected estimates stay unknown, even when some materials have prices. Missing item or recipe details are reported separately.

New users: run the installer, choose your app/WoW folders, open the offered README, and enter your own Blizzard Client ID/Secret using `setup.cmd`. Python is included. No GitHub account or extra API key is needed for updates.

The installer contains no API credentials or personal auction data. It is not code-signed. The `.sha256` file records the installer checksum; `payload-manifest.json` lists bundled files and hashes.

See the repository README and included setup guide for instructions and market limitations.
