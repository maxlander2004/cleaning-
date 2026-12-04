# The Contract V4 module host

## What runs

`lib/core/module/webview_bridge.dart` loads a blank page into an Android
WebView and injects the module's `index.js`. The script is ordinary JavaScript:
it builds its own helpers, scrapes pages, and returns JSON.

There are exactly two ways the page and the app talk:

1. **The page calls the app.** `fetchv2(url, headers, method, body)` returns a
   promise. The page posts `{kind: "fetch", id, url, headers, method, body}` on
the `SynthetiqHost` channel; Dart performs the request with dio and injects
   `window.__resolveFetch(id, json)` back into the page. This is what lets a
   module send a desktop User-Agent and a `Referer` that a browser `fetch` is
   not allowed to set.
2. **The app calls the page.** `window.__callModule(id, name, argsJson)` awaits
   the module function and posts the result back as JSON text.

The page also offers `fetchv3` (an alias), overrides `window.fetch` with the
same path so modules that use it still reach the network, and forwards
`console.log` plus uncaught errors as `{kind: "log"}` messages.

## Loading a module

1. Read `module.json`; the entry point is `config.runtime.entry` (default
   `index.js`).
2. Inject `index.js` inside a `try` block, so a syntax error is reported
   instead of silently doing nothing.
3. Check that at least one of `searchResults`, `discoveryHome` or
   `extractDetails` exists. A script that exported none of them is a load
   failure, not an empty feed.

## Mapping to the app

`webview_runtime.dart` turns the module's JSON into `MediaItem`,
`MediaDetail`, `Episode` and `StreamSource`. Items use `href` as the id when
present, because that is what the module expects back in `extractDetails` and
`extractStreamUrl`. Streams prefer the `servers[]` array and carry its
per-URL headers into the player and the downloader; a host that needs a
`Referer` gets one.

## Deadlines

Nothing waits forever. The page has 20 seconds to start, a call has 120
seconds, and each request has dio's own connect/receive timeouts. A request
that fails reaches the module as a resolved response with `ok: false` and an
`error` field, which is what these modules already handle; a call that times
out becomes a `ModuleRuntimeException` shown on the screen.

## Known limits

- One WebView per module, one module at a time. Switching modules disposes the
  previous page.
- Bodies are capped at 4 MB. A module that needs more should page its own
  requests.
- Encrypted HLS (`EXT-X-KEY` without `METHOD=NONE`) is refused by the
  downloader rather than saved as an unplayable file.
