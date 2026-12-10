# Contributing

Open an issue or pull request with the behavior you want to improve. Keep the fixed EU PvP Alliance market explicit until another market has been verified end to end.

## Local checks

```sh
python -m unittest discover -s tests -p "test_*.py" -v
python -m unittest discover -s scripts -p "test_*.py" -v
npm ci
npm test
```

Python tests use only the standard library. Lua tests execute the actual addon under Fengari with WoW APIs mocked. Windows-specific credential, lock, and notification behavior is tested on Windows CI. Also check tooltip/crafting presentation in the actual game when changing UI code.

## Data and packaging rules

- Never commit `config.json`, `.env` files, API tokens, `addon.json`, real auction exports, logs, or personal paths.
- Keep `app/addon/ForeverAH/Data.lua` an empty template. Actual price tables are generated after successful downloads.
- Commit source and lockfiles, not `node_modules`, the Python runtime, compiler binaries, or built installers.
- Preserve the last complete snapshot when either feed or an export fails. Missing buyouts must not become zero-valued ingredients.
- Keep setup path handling independent of the developer's machine. Limit writes to the selected app folder and the owned `ForeverAH` addon folder.
- Do not add game input automation, automatic reloads, or memory access.

## Releasing

1. Update the version in the installer and package metadata, and describe the changes in `CHANGELOG.md`.
2. Run the tests and build the installer from a clean checkout.
3. Check custom app/game paths, an existing installation, and preservation of settings/data. Use disposable fixtures, not a live game folder.
4. Push a matching `vX.Y.Z` tag. The release workflow checks the version, reruns tests, builds the installer, and attaches its checksum.

The pinned Inno Setup build is used under its non-commercial terms for this community project. Check the compiler's licensing requirements before using it commercially.
