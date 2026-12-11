Windows companion app and addon for **WoW Forever / EU / PvP / Alliance**.

**0.4.0 adds automatic app and addon updates from GitHub.** Install `Forever-AH-Setup-0.4.0.exe` once into your existing app and WoW folders. Existing API credentials and auction history are preserved. Friends do this once too; subsequent stable versions update automatically while the app runs.

- Checks for software updates every six hours when due, independently of the one-minute auction checks.
- Verifies downloads, waits for the current auction check, exits safely, installs into saved folders, and restarts the monitor.
- Keeps credentials and price history; backs up app/runtime and addon code for installation failure recovery.
- Displays an update notice asking you to type `/reload` in WoW. Future releases adding addon files may need a full WoW restart.
- Includes `update.cmd`, `start.cmd --check-update`, and `start.cmd --auto-update on|off|status`.

New users: run the installer, choose your app/WoW folders, open the offered README, and enter your own Blizzard Client ID/Secret using `setup.cmd`. Python is included. No GitHub account or extra API key is needed for updates.

The installer contains no API credentials or personal auction data. It is not code-signed. The `.sha256` file records the installer checksum; `payload-manifest.json` lists bundled files and hashes.

See the repository README and included setup guide for instructions and market limitations.
