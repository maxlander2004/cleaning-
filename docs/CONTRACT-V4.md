# The Contract V4 spike

Everything else in this repository is replaceable. This is the question that decides whether the project has a future.

## The question

Can a module zip published by `kas021/Synthetiq-Modules` be executed by a third-party client?

## What the catalogue tells us

- Modules are `.zip` releases, `contentType` `video` or `image`, versioned, with `minAppVersion: 8.0.0`.
- Each carries a `sha256` and a base64 `signature` alongside `bundle.signature`.
- The repo README: *"Binary-only module catalogue for Synthetiq Player... Editable module source code is intentionally not published here."*
- `bundle` exists as a separate versioned package, implying a shared runtime that modules link against.

That last point is the problem. A *bundle* plus per-module packages is the signature of native code (DEX/APK/JAR) loaded into a shared host, not of scripts. If the modules are DEX or an APK plugin, then no JavaScript engine — QuickJS, V8, or a WebView — can execute them, and this client's module layer is theoretical.

## The 30-minute test

Do this before writing another line of module code:

```bash
curl -L -o mod.zip <packageUrl from repository.json>
unzip -l mod.zip            # what is actually in it?
sha256sum mod.zip           # compare with SHA256SUMS
strings mod.zip | head -50  # any readable entry point?
```

Then answer these, in order:

1. **Is there a `main.js`, `index.js` or similar?** If yes, keep going. If the zip holds `.dex`, `.so`, `.jar` or `classes.dex`, stop: a JavaScript host cannot run it. Only an Android host that loads it as code can, and that is a different (and riskier) app.
2. **Is there a manifest describing an entry point and a contract version?** If the manifest names `contract: 4` and exports lifecycle functions, the shape is at least knowable.
3. **Do the modules import anything from the bundle?** If they call a host object (`synthetiq.http`, `synthetiq.cache`, `synthetiq.log`), those must be implemented exactly. The bundle itself — or the official app's DEX — is where that surface is defined.
4. **Which key verifies `signature`?** Without the public key, a third-party host either skips validation (ships unverified code) or refuses every module. There is no third option.

## Three outcomes

**A. Scripts.** The zip contains JS with a documented host API. Then `quickjs_runtime.dart` is the right shape: fill in the host bindings, keep the sandbox tight (no filesystem, an allowlisted HTTP bridge, a wall-clock timeout per call), and the rest of this app works.

**B. Native.** DEX/APK modules. Then a third-party Flutter client cannot host the official catalogue at all. Options narrow to: write your own modules against a format you control, or become a shell around the official app — which is not this project.

**C. Opaque.** Nothing readable, obfuscated, or the zip is a container for a downloaded payload. Treat as B for planning purposes.

## What is implemented now

`lib/core/module/module_runtime.dart` defines the interface the UI needs: `load`, `home`, `search`, `detail`, `sources`. `quickjs_runtime.dart` implements it against QuickJS with the host bridge stubbed and every unknown marked.

`ModuleRuntimeException.unimplemented` is what you will actually see when you enable a real module today, and that is the honest answer: the client can install the catalogue; it cannot yet speak the contract.
