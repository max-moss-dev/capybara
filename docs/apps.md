# Apps

Capybara ships built-in apps inside the app bundle. Each app is one island page in the notch. Claude Desktop and
Claude Code can also write and install custom island pages on request.

| Folder | Name | What it does |
| --- | --- | --- |
| `Apps/claude` | Claude | Claude Code sessions, live and recent; tokens, estimated cost and plan limits. Drawn natively. |
| `Apps/media` | Player | Whatever plays on the Mac, with controls. Drawn natively. |
| `Apps/files` | Media | Screenshots, recordings and files carried to the notch; drag them out again. Drawn natively. |
| `Apps/recorder`, `Apps/screenshot` | Recorder, Screenshot | Record or capture; what they make shows there and in Media. Drawn natively. |
| `Apps/running-apps` | Memory & CPU | CPU and memory now and the top apps. Kept in the island (pin), the closed notch shows CPU. |

How the notch looks and behaves: [claude-notch.md](claude-notch.md).

## Custom apps from Claude Desktop

Install `Capybara.mcpb` in **Claude Desktop → Settings → Desktop app → Extensions → Manage → Advanced settings →
Install Extension…**. In the older layout, start in **Settings → Extensions**. Open a chat and ask Claude to
create a miniapp in Capybara. Enable the Capybara tools in the chat if prompted. A Capybara build with the
custom app loader shows successful installs in its launcher.

The bundled extension is available in **Capybara → Settings → Integrations → Claude Desktop**.
Drag the file onto Claude Desktop’s extension drop zone or click **Open in Claude…**.

Build the bundle with `bash script/build_claude_desktop.sh`. It packages the server and its dependencies in
`dist/Capybara.mcpb`. The authoring tools read and save custom miniapps in Capybara's local `ClaudeApps` directory.

### Artifacts and the notch

An Artifact opened in Claude Desktop (its panel or the app installed from it) reaches Capybara through the
extension. Capybara must be running. Claude gets the working browser code from `get_capybara_artifact_kit`; ask it to
fly on the presses you name, or to share state with a miniapp.

| Tool | What it does |
| --- | --- |
| `fly_to_notch` | A card flies from the pointer into the notch and appears there as it lands. No miniapp needed. |
| `read_capybara_app_sync` | The miniapp's shared state and its `revision`. With `since` and `wait` (up to 25 s) it answers when the state changes. |
| `write_capybara_app_sync` | Saves the complete state; `flight` flies a card with the same call. |
| `get_capybara_artifact_kit` | The tested JavaScript and rules for the Artifact and the miniapp. |

Rules the code relies on:

- The app is the only writer. A state whose numeric `ts` is not newer than the saved one is not applied.
- A flight happens only when a page asks for it, and only with a write that was applied. It is never inferred from
  state, and it does not depend on which app is in front.
- Claude allows an Artifact about 30 tool calls a minute across all its open views. Pages therefore wait for changes
  with one long read instead of polling, save only on user actions, and retry a refused save.
- The shared snapshot is a JSON object of at most 16 KB, stored apart from each app's other data. A miniapp uses
  `window.capybara.artifactSync.read()`, `.write(state)` and `.onChange(callback)`, scoped to itself, and
  `window.capybara.artifactFlight(options)`.
- Timers share their deadline and each side derives the passing of time while drawing; nothing saves on a timer.

`claude-desktop/examples/xpomodoro` is a complete pair: `artifact.html` and `miniapp.html`.

How it works, the protocol, build and test commands and troubleshooting: [claude-artifacts.md](claude-artifacts.md).

## Custom apps from Claude Code

### Add Capybara to Claude from the notch

Capybara is not in Claude's directory yet, so the app carries `Capybara.mcpb` (the extension for Claude Desktop) in
`Capybara.app/Contents/Resources/`. In the notch's **Claude** app, until the extension is in Claude, the Sessions page
shows a card with one **Install** button, and the **Install** tab shows the same row (a check once it is connected,
read from `extensions-installations.json`). The button opens the file with Claude, which asks "Install Extension?",
and the notch hides at once so it does not cover that dialog.

One install is enough: the extension's server instructions carry what the `create-app` skill says, so the separate
`claude-plugin` (kept for Claude Code, `script/build_claude_plugin.sh`, also in `Resources/Capybara.plugin`) is not
offered in the notch.
`claude-plugin/.claude-plugin/plugin.json` and upload the new file over the old one.

Build the file alone with `bash script/build_claude_plugin.sh` (`dist/Capybara.plugin`).

### Use it from a folder

On the Mac that runs Capybara, point Claude Code at the plugin inside the app bundle.

```sh
claude --plugin-dir "/Applications/Capybara.app/Contents/Resources/ClaudePlugin"
```

From a development checkout, use the plugin directory in the source tree.

```sh
claude --plugin-dir "$PWD/claude-plugin"
```

Ask Claude to build or update an app for Capybara in plain language, or invoke `/capybara:create-app`.
For ongoing use across sessions, install the plugin from this checkout.

```sh
claude plugin marketplace add "$PWD"
claude plugin install capybara@capybara-local
```

The plugin uses Python 3 to install a self-contained HTML page under
`~/Library/Application Support/Capybara/ClaudeApps/<id>/`. A compatible Capybara build picks it up
in the launcher without a restart. An update keeps the ID and its local data. The app can show native notch
status and actions, and uses per-app storage. Published browser Artifacts use their existing integration.

The folder names and manifest ids stay those of the Orc apps they replace, so their saved data carries over:
Pomodoro's local storage, and Notes' `notes.json`, whose open to-dos Tasks imports once.

## Where things are

- Source: `Apps/<folder>/` in this repo: `manifest.json`, `island.html`, `css/`, `js/`.
- Bundle: `script/lib/bundle.sh` copies `Apps/` to `Capybara.app/Contents/Resources/Apps/` (read only).
- Data: `~/Library/Application Support/Capybara/Data/<folder>/` (`capybara.getAppState` / `setAppState` write `state.json`
  there). Local storage is per app (`WKWebsiteDataStore(forIdentifier:)` from the manifest id).
- Loader: `AppStore.reloadRuntimeMiniApps`, `AppStore.appsRootURL`.
- Bridge: `window.capybara`, injected by `RuntimeWebAppHostView`; calls go to `RuntimeBridgeDispatcher`.

## Rules for an app

- `manifest.json`: `schemaVersion` 1, `entry` and the island surface both `island.html`, no `backend`.
- The page is transparent, light text on the black island, 380 px wide, no horizontal scrolling or sideways drags
  (a two-finger swipe switches apps). It sizes itself with `capybara.island.resize(height)` (60–480).
  Big view (pin icon in the island, or a pinch outward): the island becomes a large fixed window (780 × 660 page). The host
  fixes the page height then, so ignore `resize`; `await capybara.island.view()` gives `{big}` and `capybara.island.on('view', ...)`
  fires on change: toggle a `big` class on `<html>` and let the page fill `100vh`. Time's `capybara.tracker.open(source)` brings
  a logged task forward (the page of a mini app then gets a `focus` event with the activity `key`).
- Load `css/capybara.css` first: the shared island look (buttons, segmented control, switch, inputs). Each app keeps its own
  copy, since a page can only read its own folder.
- No libraries, no network for the UI; plain scripts.
- Settings that the user changes live inside the page (Pomodoro's durations) and are saved with `capybara.settings.set`
  (declared in the manifest's `settings`).
- Closed island status: `capybara.island.update({...})` when it changes, `capybara.island.end()` when nothing runs and on
  `pagehide`. Timers send `startedAt` / `endsAt` or a `trailing` clock; see `IslandContent`.

## `window.capybara`

`environment`, `invoke`, `getCPUUsage`, `getMemoryUsage`, `getActiveApps`, `getAppIcon`, `performActiveAppAction`,
`getAppState`, `setAppState`, `readDataFile(name)` (a `.json` file in the app's data folder), `copyToClipboard`, `openURL`,
`notify`, `surfaces`, `surface(zone)`, `island`, `app.open`, `connections`, `settings`. Calls that need a permission check
the manifest's `permissions`.

## Working on an app

```bash
CAPYBARA_APPS_DIR="$PWD/Apps" dist/Capybara.app/Contents/MacOS/Capybara
```

With `CAPYBARA_APPS_DIR` set, apps load from that folder and reload when a file changes. `node --check` every script;
`Tests/OrcTests/BundledAppsTests.swift` checks the manifests. The pages also run in a browser with a stub `window.capybara`.
