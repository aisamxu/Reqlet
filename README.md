<p align="center">
  <img src="assets/logo.png" width="128" height="128" alt="Reqlet app icon">
</p>

<h1 align="center">Reqlet</h1>

<p align="center">
  <b>A featherweight API client for macOS.</b><br>
  <sub>轻一点，调 API。</sub>
</p>

<p align="center">
  Paste a cURL command, hit <kbd>⌘</kbd><kbd>↩</kbd>, read the response, and save it to a collection.
</p>

<p align="center">
  <a href="https://github.com/aisamxu/reqlet/releases/latest"><b>Download</b></a>
</p>

## Why

Reqlet is a small SwiftUI app for the 90% of API work that doesn't need an account, workspaces or a heavyweight Electron app. It starts instantly, follows the macOS look (light and dark), keeps everything on your Mac, encrypted, and can bring your Postman collections along.

## Features

**Requests**
- **Tabs** for working on several requests at once. They're restored when you reopen the app, and <kbd>⇧</kbd><kbd>⌘</kbd><kbd>T</kbd> reopens tabs you closed.
- **Query params stay in sync with the URL.** Edit either one, and switch individual params and headers on or off.
- **Secrets stay hidden.** Values of headers like `Authorization`, `Cookie`, `X-API-Key` or anything named with "token", "secret" or "key" show as dots until you hover over the value or edit it. You can turn this off in Settings (<kbd>⌘</kbd><kbd>,</kbd>).
- **Header autocomplete.** Common header names as you type, then typical values for that header (`Content-Type`, `Accept`, `Authorization: Bearer …`). Headers you've used before are suggested too, but never the values of secret ones.
- **Body** as JSON (highlighted, with Beautify), plain text, or form fields. Content-Type is set for you unless you set it yourself.

**Environments**
- **Named environments** live at the top of the sidebar. Pick the active one there, or press <kbd>⇧</kbd><kbd>⌘</kbd><kbd>E</kbd> to manage them.
- Use `{{name}}` in the URL, query params, headers, body and cookies. Variable values can reference other variables (up to 10 levels).
- **Undefined names** are sent as written and the URL bar shows a warning; the request isn't blocked.
- **Secret variables** are masked in the editor with the same setting as secret headers. They're still sent in the request; tabs, history and collections keep the `{{name}}` placeholder.
- **Copy as cURL** expands variables using the active environment. Environments aren't included in collection exports.

**Cookies**
- A **Cookies tab** on every request, saved with it. cURL's `-b` lands there, and Copy as cURL puts it back.
- A **cookie jar**, like a browser's: cookies a server sets are kept per domain and sent with later requests to it, following domain, path, Secure and expiry rules, and through redirects. Log in once and stay logged in. See and edit the jar's cookies for a URL in its Cookies tab, or turn the jar off in Settings.
- A **Cookies tab on responses** shows what the server set, with domain, path, expiry and Secure/HttpOnly/SameSite.

**Collections**
- **Save requests with <kbd>⌘</kbd><kbd>S</kbd>** into named collections. Saved requests are kept until you delete them; they're never trimmed like history.
- A tab opened from a collection stays linked: a dot marks unsaved changes and <kbd>⌘</kbd><kbd>S</kbd> updates the saved request. **Save As…** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>S</kbd>) makes a copy.
- Give a collection a color; its tabs show a dot in that color.
- Rename, duplicate, delete, copy as cURL, or save any history entry to a collection from the right-click menu.
- **Export and import** collections as JSON files. Secret values (tokens, API keys, cookies, passwords) are left out of exports unless you tick "Include secret values", so files are safe to share by default.
- **Import from Postman** (Collection v2.0/v2.1): folders become "Folder / Request" names, Bearer/Basic/API-key auth becomes headers or parameters, and JSON, form and GraphQL bodies carry over. `{{variables}}` are kept as text.

**cURL**
- **Paste anywhere.** <kbd>⌘</kbd><kbd>V</kbd> with a cURL command on the clipboard opens it in a new tab.
- Understands Chrome/Safari **"Copy as cURL"**, including multi-line commands and `$'…'` quoting.
- Supports `-X`, `-H`, `-d`/`--data`/`--data-ascii`/`--data-raw`/`--data-binary`, `--data-urlencode`, `--json`, `-u`, `-b`, `-A`, `-e`, `-G`, `-I`, `--url` and `-F`. `-d @file`, `--data-binary @file` and `--json @file` read local files (up to 10 MiB; `-d` drops CR/LF like curl).
- Options it doesn't use, like `--compressed`, `-k`, `-L`, `-D`/`--dump-header`, `--proto`, `--proto-redir`, `--proto-default` and `--aws-sigv4`, are ignored without being mistaken for the URL.
- **Copy as cURL** turns any request back into a command. `HEAD` exports as `curl -I` without a body.

**Responses**
- **Preview, Pretty and Raw** views:
  - JSON opens in a collapsible tree, with right-click to copy any value.
  - HTML is rendered, with JavaScript off.
  - XML and HTML are pretty-printed without rewriting their content.
- **Search** with <kbd>⌘</kbd><kbd>F</kbd> works across every view: highlighted matches and next/previous in text, matches revealed in the JSON tree, and filtering for headers.
- **Redirects are shown, not hidden.** Reqlet follows them, and a "2 redirects" badge next to the status lists each hop: status, URL, where it pointed, protocol and time.
- **Details on click:** what the status code means, a timing waterfall (DNS, TCP, TLS, time to first byte, download), request and response sizes (compressed and uncompressed), HTTP version, IP addresses, TLS version and cipher, and the server certificate.

**Appearance**
- **Light, Dark or Auto** (follows macOS), in Settings (<kbd>⌘</kbd><kbd>,</kbd>) or View › Appearance.
- Follows the macOS look: a translucent sidebar, text tabs like Apple's own apps, and the open request in the window title.

**History**
- The last 500 requests are kept and can be grouped **by date or by host**, searched, reopened, copied as cURL, saved to a collection or deleted.
- The **History menu** in the menu bar lists your recent requests. Query strings are left out of the menu, since they often carry tokens.
- Tabs, collections, history, cookies and environments are **encrypted on disk**, with the key kept in your Keychain.

## Download

Get the latest DMG for your Mac from [Releases](https://github.com/aisamxu/reqlet/releases/latest): **Reqlet-x.y.z-arm64.dmg** for Apple silicon or **Reqlet-x.y.z-x86_64.dmg** for Intel. Open it and drag **Reqlet** to Applications. `SHA256SUMS.txt` is attached too. The app is signed with a Developer ID certificate but not notarized, so the first launch needs a right-click → **Open**, or run `sudo xattr -dr com.apple.quarantine /Applications/Reqlet.app`. It runs on Apple silicon and Intel Macs with macOS 15 or later.

## Requirements

- macOS 15 or later
- Xcode 26 or later (Swift 6.2 toolchain), only needed to build it. The Command Line Tools alone aren't enough: SwiftUI's macros ship only with Xcode.

## Build & install

```bash
git clone https://github.com/aisamxu/reqlet.git && cd reqlet

swift test                      # run the test suite
./scripts/build-app.sh          # builds build/Reqlet.app for this Mac
ARCH=arm64 ./scripts/build-app.sh   # or build one architecture explicitly
./scripts/build-app.sh --install  # …and copies it to /Applications
```

`swift run Reqlet` also works for quick iterations.

If the build fails with `plugin for module 'SwiftUIMacros' not found`, Swift is using the Command Line Tools instead of Xcode. Point it at Xcode:

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
# or, for a single command:
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

The build script signs with `CODESIGN_IDENTITY` when set, and ad-hoc signs otherwise. CI releases use a Developer ID certificate when the repository secrets are configured, so updates keep the same signing identity and macOS doesn't need to re-authorize Keychain access after every rebuild. Developer ID builds still aren't notarized, so the first launch needs a right-click → **Open**.

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| Send request | <kbd>⌘</kbd><kbd>↩</kbd> |
| Cancel request | <kbd>⌘</kbd><kbd>.</kbd> |
| New tab / close tab | <kbd>⌘</kbd><kbd>T</kbd> / <kbd>⌘</kbd><kbd>W</kbd> (or middle-click a tab) |
| Reopen closed tab | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>T</kbd> |
| Settings | <kbd>⌘</kbd><kbd>,</kbd> |
| Manage environments | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>E</kbd> |
| Next / previous tab | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>]</kbd> / <kbd>⇧</kbd><kbd>⌘</kbd><kbd>[</kbd> |
| Import cURL from clipboard | <kbd>⌘</kbd><kbd>V</kbd> anywhere, or <kbd>⇧</kbd><kbd>⌘</kbd><kbd>V</kbd> |
| Save / Save As | <kbd>⌘</kbd><kbd>S</kbd> / <kbd>⇧</kbd><kbd>⌘</kbd><kbd>S</kbd> |
| Copy as cURL | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>C</kbd> |
| Find in response | <kbd>⌘</kbd><kbd>F</kbd>, then <kbd>⌘</kbd><kbd>G</kbd> / <kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd> |

## Data & privacy

- **Tabs, collections, history, cookies and environments** (the last 500 requests, including headers) are stored **encrypted** in `~/Library/Application Support/Reqlet/`:
  - The encryption is AES-256-GCM. The key is generated once and kept in your login Keychain.
  - Files from older versions are encrypted and their plain-text copies deleted on first launch.
  - If the Keychain item is missing but encrypted data already exists, Reqlet refuses to create a new key, tells you, and doesn't write that session; it never falls back to plain text or overwrites the old files.
  - If saving fails for any reason, Reqlet shows it once instead of silently pretending the change was saved.
  - A file that can't be opened is renamed (`*.unreadable-<timestamp>`) instead of being overwritten.
  - The data files alone are unreadable. The key isn't synced via iCloud, but like your other saved passwords it is included when you back up or migrate your whole user account, so a restored account can still open them.
- **Environment variables are expanded only when sending or copying as cURL.** Tabs, history, collections and disk files keep the `{{name}}` placeholders, so secret values stored in an environment aren't duplicated into every saved request.
- **Hidden values are only hidden on screen.** Secret headers and secret environment variables are still sent, saved (encrypted where applicable) and included in Copy as cURL.
- **Closed tabs** can be reopened until you quit. They aren't saved to disk.
- **No cookies or cache between requests.** Each request uses a fresh connection, which is also what makes the full DNS/TCP/TLS timing available every time.
- **Exported collection files are plain JSON**, not encrypted. By default they don't contain secret values.
- **HTML previews** run without JavaScript and with no persistent storage. Links open in your browser.
- **Other data folders:** set `REQLET_DATA_DIR=/some/folder` to run against another folder, handy for demos.

## Releasing

Push a version tag and GitHub Actions runs the tests, builds Reqlet.app for Apple silicon and Intel separately, signs each with the Developer ID certificate, packages one DMG per architecture (`…-arm64.dmg` and `…-x86_64.dmg`) with `SHA256SUMS.txt`, and publishes a release:

```bash
git tag v0.1.0 && git push origin v0.1.0
```

Release signing uses these repository secrets (Settings → Secrets and variables → Actions): `MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD` and `KEYCHAIN_PASSWORD`. Without them the workflow falls back to ad-hoc signing. Running the **Release** workflow by hand from the Actions tab builds the DMGs as a workflow artifact without publishing a release.

The tag sets the version shown in About Reqlet, and the release notes list the commit titles since the previous tag (edit them on GitHub afterwards if needed).

## Project layout

```
Sources/
  ReqletCore/   Parsing, formatting, networking and storage: cURL parser/exporter, JSON tree,
                 XML/HTML formatter, HTTP client with metrics, collections, environments,
                 encrypted file store. No UI; fully unit tested.
  Reqlet/       The SwiftUI app: state, Keychain-backed persistence and views.
Tests/
  ReqletCoreTests/   Swift Testing suite (`swift test`)
Resources/       Info.plist and the icon master (AppIcon.png)
scripts/         build-app.sh (bundle + install), make-dmg.sh, release-notes.sh,
                 make-icon.sh, prepare-icon.swift
.github/         Release workflow (tests, per-architecture builds, signing, DMG)
```

## Known limitations

- `-F` multipart fields are imported as URL-encoded form fields, so file uploads aren't supported yet.
- `@-` (reading data from stdin) isn't supported. Relative `@file` paths resolve against the app's working directory, so prefer absolute paths when pasting commands from a shell.
- Environments aren't exported with collections, and collections can't be nested or reordered yet.
- Postman import: file uploads in form-data, and auth types other than Bearer, Basic and API key, aren't carried over (the import tells you).
- Over HTTP/2 and HTTP/3, header sizes are the compressed on-the-wire bytes, so they're approximate.
- Redirects are always followed. Each hop is listed, but the network and timing details describe the final response.
- The JSON tree is limited to 128 levels of nesting. Deeper documents open in Pretty view instead.

## Built with AI, free of AI

Reqlet was written with the help of an AI coding assistant ([Claude Code](https://claude.com/claude-code)).

The app itself contains no AI. It has no AI features, it doesn't talk to any AI service, and it has no analytics or telemetry. It only connects to the servers you send requests to, plus, in HTML Preview, whatever images and stylesheets that page loads, just like a browser would.

## License

MIT. See [LICENSE](LICENSE).
