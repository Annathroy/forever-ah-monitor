Windows companion app and addon for **WoW Forever / EU / PvP / Alliance**.

**0.4.4 removes auction rows from ordinary spells.** A spell that mentions or consumes an item no longer shows that item's price. Action bars, the spellbook, macros and spell links show an auction row only when a recipe or the bundled index identifies what the spell creates.

- Confirmed products without a buyout still show **No auction data**.
- Loot rolls, bags and recipe links still show the recipe and crafted item separately, plus reagent cost and profit before and after the 5% AH cut.

**Updating:** On 0.4.2 or newer, choose **Yes** in the Windows prompt. **No** skips this version. **Cancel** asks again later. To update sooner, stop the monitor and run `update.cmd`. Then type `/reload` in WoW.

On 0.4.0 or 0.4.1, setup asks after the old updater downloads the installer and pauses monitoring. Declining or letting the prompt expire can appear as a failed update in the old monitor. On 0.3.0, install `Forever-AH-Setup-0.4.4.exe` into the existing app and WoW folders.

New users: run the installer, choose your app/WoW folders, open the offered README, and enter your own Blizzard Client ID/Secret using `setup.cmd`. Python is included. No GitHub account or extra API key is needed for updates.

The installer contains no API credentials or personal auction data. It is not code-signed. The `.sha256` file records the installer checksum; `payload-manifest.json` lists bundled files and hashes.

See the repository README and included setup guide for instructions and market limitations.
