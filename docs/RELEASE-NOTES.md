Windows companion app and addon for **WoW Forever / EU / PvP / Alliance**.

**0.4.6 adds Windows tray controls and improves display scaling.**

- Click the **Forever AH Monitor** icon near the clock to restore the running monitor. Right-click for **Open**, **Hide**, and **Exit**.
- **Hide** keeps checks and notifications running. If Hide is unavailable, start the monitor in its own CMD window. **Exit** stops monitoring after the current auction check.
- The tray menu and future update prompts use each display's Windows scaling to reduce blur. The prompt offering this update still comes from your previous version.

**On 0.4.5, press U** in the monitor's CMD window, without Enter. On 0.4.2–0.4.4, wait for the update prompt or stop the monitor and run `update.cmd`.

Choose **Yes** to download and install the app and addon together. The monitor restarts automatically. **No** skips this version. **Cancel** asks again at the next check. After updating, type `/reload` in WoW.

On 0.4.0 or 0.4.1, setup asks after the old updater downloads the installer and pauses monitoring. Declining or letting the prompt expire can appear as a failed update in the old monitor. On 0.3.0, install `Forever-AH-Setup-0.4.6.exe` into the existing app and WoW folders.

New users: run the installer, choose your app/WoW folders, open the offered README, and enter your own Blizzard Client ID/Secret using `setup.cmd`. Python is included. No GitHub account or extra API key is needed for updates.

The installer contains no API credentials or personal auction data. It is not code-signed. The `.sha256` file records the installer checksum; `payload-manifest.json` lists bundled files and hashes.

See the repository README and included setup guide for instructions and market limitations.
