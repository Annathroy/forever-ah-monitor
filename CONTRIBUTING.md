# Contributing

Open an issue or pull request with the behavior you want to improve. Keep the fixed EU PvP Alliance market explicit until another market has been verified end to end.

## Run from source

Use Python 3.11 or later. The monitor uses the standard library. Run these commands on Windows from the repository root, replacing the example path with your Forever AddOns folder.

```powershell
python app/app.py --setup
python app/app.py --install-addon "C:\Games\World of Warcraft\_forever_\Interface\AddOns"
python app/app.py
```

The CMD launchers use the Python runtime bundled with the installer. Source checkouts do not install software updates over themselves.

## Local checks

Use Node.js 24 and npm for the Lua tests. The tests use synthetic data and mocked APIs.

```sh
python -m unittest discover -s tests -p "test_*.py" -v
python -m unittest discover -s scripts -p "test_*.py" -v
npm ci --ignore-scripts
npm test
```

Python tests use only the standard library. Lua tests execute the actual addon under Fengari with WoW APIs mocked. Windows-specific credential, lock, and notification behavior is tested on Windows CI. Also check tooltip/crafting presentation in the actual game when changing UI code.

## Build the Windows installer

Run `.\scripts\build-installer.ps1 -BootstrapCompiler` in PowerShell. To use an existing compiler instead, run `.\scripts\build-installer.ps1 -ISCC "C:\Program Files\Inno Setup 7\ISCC.exe"`.

The script stages files in `.build/` and writes the installer, checksum and manifest to `dist/`. It verifies the Python archive and, when bootstrapping, the compiler download and publisher signature. [GitHub Actions](https://github.com/Annathroy/forever-ah-monitor/actions/workflows/checks.yml) also builds and tests the installer on pushes to `main` and pull requests.

## Data and packaging rules

- Never commit `config.json`, `.env` files, API tokens, `addon.json`, real auction exports, logs, or personal paths.
- Keep `app/addon/ForeverAH/Data.lua` an empty template. Actual price tables are generated after successful downloads.
- Commit source and lockfiles, not `node_modules`, the Python runtime, compiler binaries, or built installers.
- Save a snapshot only after both feeds succeed. If the addon export fails, preserve the previous price file and retry on the next successful check. Never treat missing buyouts as free ingredients.
- Keep setup path handling independent of the developer's machine. Limit writes to the selected app folder and the owned `ForeverAH` addon folder.
- Do not add game input automation, automatic reloads, or memory access.

## Releasing

1. Match the version in `app/version.py`, `app/addon/ForeverAH/ForeverAH.toc`, `installer/build-config.json`, `installer/ForeverAH.iss`, `package.json` and `package-lock.json`. Update `CHANGELOG.md` and `docs/RELEASE-NOTES.md`.
2. Run the tests and build the installer from a clean checkout.
3. Check custom app/game paths, an existing installation, and preservation of settings/data. Use disposable fixtures, not a live game folder.
4. Push a matching `vX.Y.Z` tag only for a tested stable release. The workflow checks the version, reruns tests, builds the installer and publishes it with its checksum and manifest. Installed monitors use GitHub Releases for updates.

The pinned Inno Setup build is used under its non-commercial terms for this community project. Check the compiler's licensing requirements before using it commercially.
