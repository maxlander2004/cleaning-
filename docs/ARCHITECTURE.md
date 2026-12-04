# Architecture

## Layers

```
catalogue_client  ->  models  ->  module_installer  ->  db
                                        |
                                  module_runtime (Contract V4)
                                        |
                                    app_state  ->  ui/
```

`app_state.dart` is the only mutable global. Screens read it through `provider` and never touch `dio`, the filesystem or the database directly.

## How the two catalogue files are joined

The repository publishes two indexes that overlap but are not identical:

- `repository.json` — signed releases: `moduleId`, `moduleFamilyId`, `moduleIdentity`, `moduleIdentityNumber`, `contentType`, `version`, `minAppVersion`, `packageUrl`, `packagePath`, `sha256`, `signature`, plus a `bundle` object.
- `catalogue.json` — presentation: `file`, `presentation {category, purpose, recommended, language, languages, iconUrl}`, `changelog`.

`catalogue.json` has no checksums and `repository.json` has no icons or categories, so a module only becomes installable when both are joined by the basename of the zip (`Synthetiq-Anime-1.0.5-beta.8.zip` in one, `modules/Synthetiq-Anime-1.0.5-beta.8.zip` in the other).

They can drift: at the time of writing `repository.json` advertised `Synthetiq-Anime-1.0.5-beta.8` while `SHA256SUMS` listed `...-beta.9`. So:

1. `SHA256SUMS` is the checksum authority when it has an entry for the file.
2. The release `sha256` is the fallback.
3. A mismatch between the two is surfaced in the Modules screen rather than hidden — it means the repository is mid-publish, and installing then would download a file whose checksum nobody agrees on.

## Database

`sqflite`, one file, five tables:

| table | holds |
| --- | --- |
| `modules` | installed module id, version, category, icon, install path, checksum, enabled |
| `library` | saved titles, keyed by `moduleId:mediaId`, with a JSON payload for whatever the module returned |
| `progress` | resume position per item, written every 5 s while playing |
| `downloads` | queue rows: url, kind (file/HLS), status, bytes, local path, error |
| `kv` | settings (catalogue url, update url, wifi-only, auto-update) |

## Downloads

One worker, FIFO, because parallel segment grabs against the same host are the fastest way to get rate-limited.

- **Progressive file:** `dio.download` with a Range resume — if a partial file exists and the server answers 206, the transfer continues instead of restarting.
- **HLS:** fetch the master playlist, pick the highest `BANDWIDTH` variant, fetch that playlist, then download segments in order into a single `.ts` file. Anything the playlist marks `EXT-X-KEY` is refused rather than silently saved broken — a downloaded file that cannot be decrypted is worse than a clear error.
- **Download all (season):** the detail screen enqueues every episode in order at `best` quality; each is a normal queue row, so a failure on episode 7 does not stop 8.
- **Storage guard:** before each item the worker checks free space against the remaining `CONTENT-LENGTH` plus a 200 MB floor and parks the queue if it would not fit.
- **Cleanup:** deleting a download removes its row and its files; a settings action prunes orphaned directories under `downloads/` that no row points at.

## Update check

`update_checker.dart` fetches a `check.json` shaped like the one Tuneify uses:

```json
{ "version": "0.2.0", "build": 2, "apkUrl": "https://...", "sha256": "...", "changelog": ["..."] }
```

Compared against `PackageInfo`. A newer `build` shows a dialog with the changelog; the user opts in, and the APK is downloaded and handed to the system installer. Nothing installs silently — an app that can silently replace itself is a supply-chain hole.

## What is deliberately not here

Accounts, sync, telemetry, recommendation feeds, a built-in browser. The first three need a backend that does not exist; a module host with a WebView is a second, much larger security surface.
