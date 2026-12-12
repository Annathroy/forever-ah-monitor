Windows companion app and addon for **WoW Forever / EU / PvP / Alliance**.

**0.4.5 adds an update shortcut.** Focus the running monitor's CMD window and press **U** or **u**. No Enter or restart needed.

- CMD tells you if you're up to date. Pressing U again during a check won't start a second one.
- You can reconsider a skipped release or check with automatic checks off. Your automatic check preference stays the same.
- Auction checks continue while you decide. **Yes** downloads the update, installs both the app and addon, and restarts the monitor. **No** skips this version. **Cancel** asks again at the next check.

**Getting the shortcut:** On 0.4.2–0.4.4, choose **Yes** in the existing update prompt, or stop the monitor and run `update.cmd` to update sooner. After updating, type `/reload` in WoW.

On 0.4.0 or 0.4.1, setup asks after the old updater downloads the installer and pauses monitoring. Declining or letting the prompt expire can appear as a failed update in the old monitor. On 0.3.0, install `Forever-AH-Setup-0.4.5.exe` into the existing app and WoW folders.

New users: run the installer, choose your app/WoW folders, open the offered README, and enter your own Blizzard Client ID/Secret using `setup.cmd`. Python is included. No GitHub account or extra API key is needed for updates.

The installer contains no API credentials or personal auction data. It is not code-signed. The `.sha256` file records the installer checksum; `payload-manifest.json` lists bundled files and hashes.

See the repository README and included setup guide for instructions and market limitations.
