# Synthetiq Player

An Android media app built around the [kas021/Synthetiq-Modules](https://github.com/kas021/Synthetiq-Modules) catalogue: install modules, browse and search them, play, download for offline, and check for app updates. The shape is CloudStream / Stremio / Sky Stream: a lean client plus a catalogue of content modules.

**Status: never compiled.** The Dart in this repository has not been built or run. `flutter analyze` and `flutter build apk` have not been executed on it, because the machine that wrote it had no Flutter or Android SDK. It is a first draft that needs a build machine, not a working app.

## Read this before anything else

`Synthetiq-Modules` is a **binary-only signed module catalogue for Synthetiq Player**. Its README says editable module source is intentionally not published, every module declares `"minAppVersion": "8.0.0"`, and every release carries a `sha256` plus a base64 `signature`.

What this app does today:

- reads the catalogue (`repository.json`, `catalogue.json`, `SHA256SUMS`)
- downloads a module zip and verifies its SHA-256 against `SHA256SUMS`
- unpacks it, records it, and lets you enable, disable and remove it

What it does **not** do:

- **run a module.** Nobody outside the Synthetiq project knows what is inside those zips or how the entry point is invoked. `ModuleRuntime` is an interface with a QuickJS attempt and a clear failure path — not a working Contract V4 host.
- **verify the signature.** The Ed25519 public key the official app checks against is not published. SHA-256 proves the bytes match the catalogue; the signature would prove who published them. Only the first guarantee exists here.

A module that loads in this app is still unverified code doing network work. The spike that decides whether the rest of this project is worth building is in [docs/CONTRACT-V4.md](docs/CONTRACT-V4.md).

## Stack

| Concern | Choice | Why |
| --- | --- | --- |
| UI + app | Flutter 3.22+, Material 3 | one codebase, phone and Android TV |
| Playback | `media_kit` + libmpv | HLS, MP4, subtitles and audio tracks without per-format work |
| Storage | `sqflite` | see the drift note below |
| Module code | `flutter_js` (QuickJS) | only viable if the zip turns out to contain JS |
| Networking | `dio` | Range requests, progress, cancellation |
| Archive | `archive` | unzip module packages and bundle |

**Deviation from the original plan:** `drift` was dropped for raw `sqflite`. Drift needs generated `*.g.dart` files from `build_runner`, and none could be generated here, so the project would not compile at all. The schema in `lib/core/db/app_database.dart` ports to drift directly if you want the type-safe queries back.

## Build

The repository ships no `android/` folder — a Gradle wrapper binary cannot be authored from here. CI generates it, and so should you:

```bash
flutter create --platforms=android --org com.synthetiq --project-name synthetiq_player __scaffold
cp -r __scaffold/android . && rm -rf __scaffold
flutter pub get
flutter build apk --release
```

`.github/workflows/android-release.yml` does exactly that on every push to `main`, uploads the APKs, and attaches them to a GitHub release on a `v*` tag.

## Layout

```
lib/
  main.dart                     entry point, service wiring
  app.dart                      theme + MaterialApp
  core/
    models.dart                 catalogue, module and media models
    app_state.dart              ChangeNotifier that holds everything
    db/app_database.dart        sqflite schema and queries
    catalogue/
      catalogue_client.dart     fetch + parse + checksum the catalogue
      module_installer.dart     download, verify, unzip, register
    module/
      module_runtime.dart       the Contract V4 interface
      quickjs_runtime.dart      QuickJS attempt, documented failure path
    downloads/download_service.dart  queue, HLS, resume, cleanup
    update/update_checker.dart  check.json auto-update
  ui/                           8 screens + shared widgets
```

## Legal

This app ships no media and hosts nothing. Modules point at third-party sites; what they return, and whether you may watch it where you live, is on you and on whoever published the module. CloudStream is GPL-3.0 — copying its source would make this project GPL-3.0 too. Nothing in this repository is derived from it.
