# Utility Tray Phase 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A menu bar app whose menu items come from plugin folders, so one click on "Restart Bluetooth" fixes a dropped keyboard with the mouse alone.

**Architecture:** A SwiftPM package with two targets. `UtilityTrayCore` holds everything testable without AppKit: manifest parsing, plugin loading, state, the menu model, the process runner and the log. `UtilityTray` is the AppKit app: status item, menu, review prompt, folder watcher, notifications. Shell scripts bundle, sign and install the `.app`.

**Tech Stack:** Swift 6 toolchain (language mode 5), AppKit, UserNotifications, XCTest, POSIX `posix_spawn`, `/bin/sh` scripts.

**Spec:** `docs/superpowers/specs/2026-12-18-utility-tray-design.md` (read it first). This plan covers the spec's Phase 1 only: "Core and menu: manifests, actions, runner, log, Info.plist keys, bundle and install, `bluetooth-restart`." Jobs, dynamic menus, the settings window and the catalog are later plans.

## Global Constraints

- macOS 13 or later, Apple Silicon only (`swift build --arch arm64`). `platforms: [.macOS(.v13)]`.
- No third-party Swift dependencies.
- Bundle id `me.agate.UtilityTray`; executable `UtilityTray`; display name `Utility Tray`; `LSUIElement` true.
- Not sandboxed, no hardened runtime. Signed with the keychain identity `Utility Tray Local Signing` when present, else ad-hoc with a warning.
- Commands run as `/bin/zsh -lc <run>`, working directory = the plugin folder.
- Default action timeout 60 s. On timeout: SIGTERM to the run's process group, SIGKILL 5 s later.
- Plugins folder `~/.config/utility-tray/plugins/<id>/`; state `~/Library/Application Support/UtilityTray/state.json`; per-plugin data `~/Library/Application Support/UtilityTray/data/<id>/`; log `~/Library/Logs/UtilityTray/utility-tray.log`.
- Run environment adds `UTILITY_TRAY=1`, `UTILITY_TRAY_PLUGIN_DIR`, `UTILITY_TRAY_DATA_DIR`, `UTILITY_TRAY_REASON` (`click` in this phase).
- A plugin the app has never enabled runs nothing (trust gate). Enabled ids live in `state.json`.
- No permission prompt at launch. Notification authorization is requested only right before the first notification.
- The status line convention: the last stdout line starting `UTILITY_TRAY_STATUS:` is the run's one-line result.
- All code, comments and docs in English.

## Review Focus

1. A command that starts a background child which keeps stdout open (`sleep 100 &`): the run must finish when the main process exits, not hang on the pipe. Test: Task 4 `testBackgroundChildDoesNotBlockCompletion`.
2. A command that prints megabytes: no pipe deadlock, kept output capped at 64 KiB. Test: Task 4 `testLargeOutputIsCappedWithoutDeadlock`.
3. Output that is not valid UTF-8: decoded lossily, never dropped or crashing. Test: Task 4 `testInvalidUTF8IsDecodedLossily`.
4. A plugin folder path with spaces or quotes in it: the command still runs in that folder. Test: Task 4 `testRunsInDirectoryWithSpaces`.
5. A plugin deleted and later re-added under the same id must be reviewed again, not silently trusted. Test: Task 3 `testPruneDropsIdsWhoseFolderIsGone`.

---

## File Structure

```
utility-tray/
  Package.swift
  .gitignore                          .build/, build/, *.p12
  README.md                           what it is, install, write a plugin (phase-1 subset)
  Sources/UtilityTrayCore/
    Paths.swift                       every on-disk location, from a home URL
    Manifest.swift                    PluginManifest, PluginAction, parseManifest, parseDuration
    PluginLoader.swift                LoadedPlugin, loadPlugins, findExecutable, folderSignature, loginShellPath
    AppState.swift                    AppState, RunSummary, load/save, pruneEnabled
    MenuModel.swift                   MenuEntry, buildMenu
    Runner.swift                      RunRequest, RunOutcome, Runner, runEnvironment
    Outcome.swift                     OutcomeKind, classify, statusText
    RunLog.swift                      RunLog
  Sources/UtilityTray/
    main.swift                        NSApplication bootstrap
    AppDelegate.swift                 wiring: load, watch, run, save, notify
    MenuController.swift              [MenuEntry] -> NSMenu
    ReviewPrompt.swift                NSAlert for a new plugin
    TrayIcon.swift                    drawn template image
    Notifier.swift                    UNUserNotificationCenter, lazy authorization
  Tests/UtilityTrayCoreTests/         one file per Core file
  plugins/bluetooth-restart/          plugin.json, restart.sh
  scripts/
    make-signing-cert.sh              one-time self-signed code-signing identity
    bundle.sh                         build/UtilityTray.app (Info.plist, signature)
    install.sh, uninstall.sh          ~/Applications copy, login job, plugin seeding
  tests/
    test_bundle.sh                    Info.plist keys and signature of the built app
    test_bluetooth_restart.sh         the plugin against a fake blueutil
```

---

### Task 1: Package, paths and manifest parsing

**Files:**
- Create: `Package.swift`, `.gitignore`, `Sources/UtilityTrayCore/Paths.swift`, `Sources/UtilityTrayCore/Manifest.swift`, `Sources/UtilityTray/main.swift` (prints nothing, `NSApplication.shared.run()` placeholder so the target builds)
- Test: `Tests/UtilityTrayCoreTests/ManifestTests.swift`, `Tests/UtilityTrayCoreTests/PathsTests.swift`

**Interfaces:**
- Produces:
  - `public struct Paths { public init(home: URL); public let plugins, appSupport, stateFile, data, logFile: URL; public func dataDir(for id: String) -> URL }`
  - `public func parseDuration(_ s: String) -> TimeInterval?` — accepts `<int>s|m|h`, e.g. `"30s"`, `"5m"`, `"1h"`; rejects `"0s"`, `"5"`, `"-1m"`, `"1.5h"`.
  - `public struct PluginAction: Codable, Equatable { public var title: String; public var run: String; public var timeout: String?; public var confirm: Bool?; public var terminal: Bool?; public var okExitCodes: [Int32]?; public var skipExitCodes: [Int32]? }` plus `public var timeoutSeconds: TimeInterval` (parsed, default 60).
  - `public struct PluginManifest: Codable, Equatable { public var id, name: String; public var description, author, version, icon: String?; public var permissions, requires: [String]?; public var actions: [PluginAction] }` — unknown keys (`jobs`, `menu`, `settings`) are ignored in this phase.
  - `public enum ManifestError: Error, Equatable, CustomStringConvertible { case invalidJSON(String), missingField(String), badId(String), idMismatch(id: String, folder: String), emptyField(String), badTimeout(action: String, value: String), noActions }`
  - `public func parseManifest(_ data: Data, folderName: String) -> Result<PluginManifest, ManifestError>`

- [ ] **Step 1: `git init`, write `Package.swift`** (targets `UtilityTrayCore`, executable `UtilityTray` depending on it, test target `UtilityTrayCoreTests`; `swiftLanguageModes: [.v5]`) and `.gitignore`.
- [ ] **Step 2: Write the failing tests**

```swift
func testParseDuration() {
    XCTAssertEqual(parseDuration("30s"), 30); XCTAssertEqual(parseDuration("5m"), 300); XCTAssertEqual(parseDuration("1h"), 3600)
    for bad in ["0s", "5", "-1m", "1.5h", "", "m"] { XCTAssertNil(parseDuration(bad), bad) }
}
func testParsesBluetoothManifest()            // the spec's example JSON: id, name, permissions ["bluetooth"], requires ["blueutil"], one action, timeoutSeconds 30
func testDefaultsTimeoutTo60Seconds()         // action without timeout -> timeoutSeconds == 60
func testIgnoresUnknownKeys()                 // manifest with "jobs": [] and "menu": {} parses
func testRejectsIdNotMatchingFolder()         // .failure(.idMismatch(id: "a", folder: "b"))
func testRejectsBadId()                       // "Bad_Id", "-x", 65 chars -> .badId; pattern ^[a-z0-9][a-z0-9-]{0,63}$
func testRejectsEmptyTitleOrRun()             // .emptyField("actions[0].run")
func testRejectsBadTimeout()                  // .badTimeout(action: "Restart Bluetooth", value: "soon")
func testRejectsNoActions()                   // "actions": [] -> .noActions
func testRejectsInvalidJSON()                 // "{" -> .invalidJSON(_)
func testMissingNameIsMissingField()          // .missingField("name")
func testPathsFromHome()                      // home /tmp/h -> plugins /tmp/h/.config/utility-tray/plugins, logFile /tmp/h/Library/Logs/UtilityTray/utility-tray.log, dataDir(for:"x") .../UtilityTray/data/x
```

- [ ] **Step 3: Run `swift test --filter 'ManifestTests|PathsTests'`** — expected: compile failure (types missing).
- [ ] **Step 4: Implement** `Paths`, `parseDuration`, the manifest types and `parseManifest` (decode with `JSONDecoder`; map `DecodingError.keyNotFound` to `.missingField(key)`; then validate in the order of the tests).
- [ ] **Step 5: Run `swift test --filter 'ManifestTests|PathsTests'`** — expected: all pass. Also `swift build` succeeds.
- [ ] **Step 6: Commit** `feat: package scaffold, paths and plugin manifest parsing`.

### Task 2: Plugin loading

**Files:**
- Create: `Sources/UtilityTrayCore/PluginLoader.swift`
- Test: `Tests/UtilityTrayCoreTests/PluginLoaderTests.swift`

**Interfaces:**
- Consumes: `parseManifest`, `ManifestError` (Task 1).
- Produces:
  - `public struct LoadedPlugin: Equatable { public let id: String /* folder name */; public let folder: URL; public let manifest: PluginManifest?; public let error: String?; public let missing: [String] }`
  - `public func loadPlugins(in dir: URL, searchPath: String) -> [LoadedPlugin]` — one entry per non-hidden subfolder, sorted by display name (manifest name, else id), case-insensitive. No `plugin.json` -> error `"no plugin.json"`. `missing` = `requires` entries `findExecutable` cannot find.
  - `public func findExecutable(_ name: String, searchPath: String) -> URL?` — colon-separated PATH, executable regular file.
  - `public func folderSignature(_ dir: URL) -> String` — names, sizes and modification times of every file up to two levels deep, sorted; changes when any plugin file is added, removed or edited.
  - `public func loginShellPath(shell: String = "/bin/zsh") -> String` — runs `shell -lc 'printf %s "$PATH"'` with a 5 s limit; on failure returns `"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"`.

- [ ] **Step 1: Write the failing tests** (each builds a temp dir with `FileManager`):

```swift
func testLoadsValidAndBrokenPluginsSortedByName()   // "zeta" valid name "Alpha", "beta" broken JSON -> ["Alpha" ok, "beta" error non-nil]
func testFolderWithoutManifestIsBroken()            // error == "no plugin.json"
func testSkipsHiddenFoldersAndFiles()                // ".git", ".DS_Store" ignored
func testMissingRequirementsAreListed()              // requires ["definitely-not-a-cmd-xyz", "sh"], searchPath "/bin:/usr/bin" -> missing == ["definitely-not-a-cmd-xyz"]
func testFindExecutableIgnoresNonExecutableFiles()  // a 0644 file named "tool" in a PATH dir -> nil
func testSignatureChangesOnEditAddRemove()          // edit plugin.json contents (size change), add a file, remove a folder: each yields a new signature
func testMissingPluginsDirYieldsEmptyList()
func testLoginShellPathContainsUsrBin()             // loginShellPath().split(":").contains("/usr/bin")
```

- [ ] **Step 2: Run `swift test --filter PluginLoaderTests`** — expected: compile failure.
- [ ] **Step 3: Implement** the four functions in `PluginLoader.swift`. `loginShellPath` uses `Process` with a semaphore wait of 5 s, then `terminate()`.
- [ ] **Step 4: Run `swift test --filter PluginLoaderTests`** — expected: pass.
- [ ] **Step 5: Commit** `feat: load plugin folders and detect missing commands`.

### Task 3: App state and the menu model

**Files:**
- Create: `Sources/UtilityTrayCore/AppState.swift`, `Sources/UtilityTrayCore/MenuModel.swift`
- Test: `Tests/UtilityTrayCoreTests/AppStateTests.swift`, `Tests/UtilityTrayCoreTests/MenuModelTests.swift`

**Interfaces:**
- Consumes: `LoadedPlugin` (Task 2).
- Produces:
  - `public struct RunSummary: Codable, Equatable { public var at: Date; public var kind: String /* "ok"|"skipped"|"failed"|"timedOut" */; public var status: String? }`
  - `public struct AppState: Codable, Equatable { public var enabled: Set<String>; public var lastResults: [String: RunSummary] /* key: actionKey */ ; public init() }`
  - `public func loadAppState(from url: URL) -> AppState` (missing or corrupt file -> `AppState()`); `public func saveAppState(_ s: AppState, to url: URL) throws` (creates parent dirs, atomic write, ISO-8601 dates).
  - `public func actionKey(pluginId: String, index: Int) -> String` returns `"\(pluginId)#\(index)"`.
  - `public func pruneEnabled(_ enabled: Set<String>, presentIds: [String]) -> Set<String>`
  - `public indirect enum MenuEntry: Equatable { case action(key: String, title: String, enabled: Bool, hint: String?); case submenu(title: String, items: [MenuEntry]); case review(pluginId: String, name: String); case broken(pluginId: String, message: String); case separator }`
  - `public func buildMenu(plugins: [LoadedPlugin], enabled: Set<String>) -> [MenuEntry]`

Menu rules (`buildMenu`):
1. Enabled, valid plugins in `plugins` order: one action -> a top-level `.action` titled by the action; several -> `.submenu(title: manifest.name, ...)`. If `missing` is non-empty, every action of that plugin is `enabled: false, hint: "Needs \(missing.joined(separator: ", ")) on PATH"`.
2. Then, if any exist, a `.separator` followed by `.review` for each valid plugin not in `enabled`, then `.broken` for each plugin with an error (`message` = its error).
3. No trailing separator; the app appends its fixed items.

- [ ] **Step 1: Write the failing tests**

```swift
func testStateRoundTripsThroughDisk()
func testCorruptStateFileLoadsEmpty()               // "not json" -> AppState()
func testPruneDropsIdsWhoseFolderIsGone()           // pruneEnabled(["a","b"], presentIds: ["a"]) == ["a"]
func testSingleActionPluginIsTopLevel()             // [.action(key: "bt#0", title: "Restart Bluetooth", enabled: true, hint: nil)]
func testMultiActionPluginIsSubmenu()
func testUnenabledPluginOnlyAppearsAsReview()       // no .action for it; [.separator, .review(pluginId: "x", name: "X")]
func testBrokenPluginAppearsAfterReviews()
func testMissingCommandDisablesActionsWithHint()    // hint == "Needs blueutil on PATH"
func testEmptyInputGivesEmptyMenu()
```

- [ ] **Step 2: Run `swift test --filter 'AppStateTests|MenuModelTests'`** — expected: compile failure.
- [ ] **Step 3: Implement** the types and functions.
- [ ] **Step 4: Run the same filter** — expected: pass.
- [ ] **Step 5: Commit** `feat: app state, trust list and menu model`.

### Task 4: The runner, outcomes and the log

**Files:**
- Create: `Sources/UtilityTrayCore/Runner.swift`, `Sources/UtilityTrayCore/Outcome.swift`, `Sources/UtilityTrayCore/RunLog.swift`
- Test: `Tests/UtilityTrayCoreTests/RunnerTests.swift`, `Tests/UtilityTrayCoreTests/OutcomeTests.swift`, `Tests/UtilityTrayCoreTests/RunLogTests.swift`

**Interfaces:**
- Consumes: `Paths` (Task 1).
- Produces:
  - `public struct RunRequest { public var key: String; public var command: String; public var directory: URL; public var environment: [String: String]; public var timeout: TimeInterval }`
  - `public struct RunOutcome: Equatable { public var exitCode: Int32 /* 128+signal when signalled */; public var timedOut: Bool; public var stdout: String; public var stderr: String; public var duration: TimeInterval }`
  - `public final class Runner { public init(shell: String = "/bin/zsh", killGrace: TimeInterval = 5, outputLimit: Int = 65_536); @discardableResult public func start(_ r: RunRequest, completion: @escaping (RunOutcome) -> Void) -> Bool /* false: key already running */; public func isRunning(_ key: String) -> Bool; public func stopAll() }` — completion is called on the main queue.
  - `public func runEnvironment(base: [String: String], pluginDir: URL, dataDir: URL, reason: String) -> [String: String]`
  - `public enum OutcomeKind: String { case ok, skipped, failed, timedOut }`; `public func classify(_ o: RunOutcome, okExitCodes: [Int32] = [0], skipExitCodes: [Int32] = []) -> OutcomeKind` (timedOut wins over exit codes).
  - `public func statusText(fromStdout s: String) -> String?` — last line with prefix `UTILITY_TRAY_STATUS:`, the rest trimmed; nil if none or empty.
  - `public final class RunLog { public init(url: URL, maxBytes: Int = 5_000_000); public func record(pluginId: String, title: String, reason: String, outcome: RunOutcome, kind: OutcomeKind) }` — appends one block; when the file exceeds `maxBytes` before a write, it is renamed to `utility-tray.log.1` (replacing an older one).

Runner approach: start the child with `posix_spawn` and `POSIX_SPAWN_SETPGROUP` (pgroup 0), so a signal to `-pid` reaches everything it started. Read stdout and stderr with `DispatchSourceRead` into buffers that keep the first `outputLimit` bytes and drain (discard) the rest. Wait for the main process with a `DispatchSourceProcess` exit event plus `waitpid`; after exit, give the pipes 200 ms to drain, then close them and complete, even if a background child still holds them open. Timeout: SIGTERM to the group, SIGKILL to the group `killGrace` later. Decode output with `String(decoding:as: UTF8.self)`.

Log block format (local time, ISO-8601 with offset):

```
2026-12-18T10:45:03-08:00 start bluetooth-restart "Restart Bluetooth" (click)
  | <each stdout line>
  ! <each stderr line>
2026-12-18T10:45:05-08:00 end bluetooth-restart ok exit 0 in 1.2s
```

- [ ] **Step 1: Write the failing tests** (Runner tests use `expectation` with a 10 s timeout unless noted):

```swift
func testCapturesStdoutStderrAndExitCode()          // "echo out; echo err >&2; exit 3" -> stdout "out\n", stderr "err\n", exitCode 3, timedOut false
func testRunsInRequestedDirectoryAndEnvironment()   // "pwd; echo $FOO" with FOO=bar -> stdout == "<dir>\nbar\n" (resolve /private symlink)
func testRunsInDirectoryWithSpaces()                // directory "a dir 'q'" -> pwd matches
func testTimeoutKillsTheWholeGroup()                // timeout 1, killGrace 1, "sleep 30 & sleep 30; wait" -> timedOut, exitCode >= 128, done in < 4 s; the background sleep's pid (echoed to a file first) is gone afterwards
func testTermIgnoringCommandIsKilledAfterGrace()    // "trap '' TERM; sleep 30" timeout 1 killGrace 1 -> completes in < 4 s, exitCode 137
func testSameKeyCannotOverlap()                     // second start with same key returns false while first runs; true for another key
func testBackgroundChildDoesNotBlockCompletion()   // "sleep 100 & echo hi" -> completes in < 2 s, stdout "hi\n"
func testLargeOutputIsCappedWithoutDeadlock()       // "head -c 5000000 /dev/zero | tr '\\0' a" -> stdout.utf8.count == 65_536, exitCode 0
func testInvalidUTF8IsDecodedLossily()              // "printf '\\377ok'" -> stdout hasSuffix "ok"
func testMissingCommandIs127()                      // "no-such-cmd-xyz" -> exitCode 127
func testRunEnvironmentAddsUtilityTrayVariables()   // UTILITY_TRAY == "1", REASON == "click", PLUGIN_DIR/DATA_DIR are the paths; base PATH kept
func testClassify()                                 // exit 0 ok; 2 with skip [2] skipped; 1 failed; timedOut beats okExitCodes
func testStatusTextTakesLastMarker()                // "a\nUTILITY_TRAY_STATUS: one\nUTILITY_TRAY_STATUS:  5 of 5 OK \n" -> "5 of 5 OK"; no marker -> nil
func testLogWritesBlock()                           // contains `start x "T" (click)`, "  | out", "  ! err", "end x failed exit 3 in"
func testLogRotatesPastMaxBytes()                   // maxBytes 200; three records -> utility-tray.log.1 exists, current file < 200 + one block
```

- [ ] **Step 2: Run `swift test --filter 'RunnerTests|OutcomeTests|RunLogTests'`** — expected: compile failure.
- [ ] **Step 3: Implement** `Outcome.swift` and `RunLog.swift`; run their tests; expected pass.
- [ ] **Step 4: Implement** `Runner.swift` as described above.
- [ ] **Step 5: Run `swift test`** — expected: every Core test passes; run it three times to catch flaky timing.
- [ ] **Step 6: Commit** `feat: process runner with timeouts, output caps and a run log`.

### Task 5: The menu bar app

**Files:**
- Create: `Sources/UtilityTray/AppDelegate.swift`, `MenuController.swift`, `ReviewPrompt.swift`, `TrayIcon.swift`, `Notifier.swift`
- Modify: `Sources/UtilityTray/main.swift`

**Interfaces:**
- Consumes: everything in Core (Tasks 1–4).
- Produces: the app's behavior, checked by hand in Step 3 (AppKit is not unit-tested; all decisions it makes live in Core).

Behavior to implement:
- Launch: `NSApp.setActivationPolicy(.accessory)`; create the status item with `TrayIcon.image()` (an 18×18 template image drawn with `NSBezierPath`: a tray with a small plus, as in the mockup's menu bar). Create `Paths(home: FileManager.default.homeDirectoryForCurrentUser)` dirs if missing. Compute `searchPath = loginShellPath()` once. Load state, load plugins, prune enabled ids (save if changed), build the menu.
- Watch: a 2 s repeating timer compares `folderSignature(paths.plugins)`; on change, reload plugins, prune, rebuild.
- Menu (`MenuController.build(entries:) -> NSMenu`): `.action` -> item (disabled with the hint as a second, disabled, indented item `hint`); last result as the item's tooltip (`"Last: <time> <kind> <status>"`); `.submenu` -> item with submenu; `.review` -> `"New plugin: \(name) — review…"`; `.broken` -> disabled `"⚠︎ \(pluginId): \(message)"`. Then a separator and the fixed items: `Open plugins folder`, `Show log`, `Quit Utility Tray` (⌘Q). Rebuild the menu in `menuNeedsUpdate` so tooltips are fresh.
- Click on an action: if `confirm == true`, `NSAlert` "Run \(title)?" with Run / Cancel. If `terminal == true`, write `<data dir>/run.command` containing `cd <folder quoted>; <run>` (mode 0755) and `open -a Terminal` it; no outcome is recorded. Otherwise create `paths.dataDir(for: id)` and `runner.start` with `runEnvironment(base: ProcessInfo.processInfo.environment.merging(["PATH": searchPath]) { $1 }, ..., reason: "click")`. If it returns false, notify "\(title) is still running". On completion: classify with the action's codes, record in `RunLog`, store `RunSummary` under `actionKey` and save, and on `failed` or `timedOut` notify "\(title) failed: <first stderr line, else 'exit N', or 'timed out'>".
- Review (`ReviewPrompt.show(plugin:) -> Choice` with `enum Choice { case enable, notNow, openFolder }`): `NSAlert`, message `"New plugin: \(name)"`, informative text listing description, author, permissions, and each action as `title — run`. Enable -> insert id, save, rebuild. Open folder -> `NSWorkspace.shared.open(folder)`.
- `Show log` opens the log file with `NSWorkspace` (Console). `Quit` calls `runner.stopAll()` then terminates; `applicationWillTerminate` does the same.
- `Notifier.post(_ body: String)`: on first call `requestAuthorization([.alert, .sound])`, then post. Never at launch.
- SIGTERM from launchd: `DispatchSourceSignal` -> `NSApp.terminate(nil)` (as MacConfigSyncer's `App.swift` does).

- [ ] **Step 1: Implement the files above.**
- [ ] **Step 2: Run `swift build`** — expected: builds with no warnings in `Sources/UtilityTray`.
- [ ] **Step 3: Manual check with `swift run UtilityTray` and a temp plugin** `~/.config/utility-tray/plugins/hello/plugin.json` (`{"id":"hello","name":"Hello","actions":[{"title":"Say hello","run":"echo UTILITY_TRAY_STATUS: hi"},{"title":"Fail","run":"echo boom >&2; exit 1"}]}`). Expected, in order: the menu shows "New plugin: Hello — review…"; Enable turns it into a "Hello" submenu; "Say hello" logs an `end hello ok` block; "Fail" posts a notification "Fail failed: boom"; editing the JSON's name to "Hello 2" renames the submenu within 2 s; deleting the folder removes it and its id from `state.json`. Remove the temp plugin afterwards.
- [ ] **Step 4: Commit** `feat: menu bar app with plugin menu, review prompt and notifications`.

### Task 6: Signing, bundle, install

**Files:**
- Create: `scripts/make-signing-cert.sh`, `scripts/bundle.sh`, `scripts/install.sh`, `scripts/uninstall.sh`
- Test: `tests/test_bundle.sh`

**Interfaces:**
- Consumes: the `UtilityTray` product (Task 5).
- Produces: `build/UtilityTray.app`; `~/Applications/UtilityTray.app`; LaunchAgent `me.agate.UtilityTray`.

Details:
- `make-signing-cert.sh`: if `security find-identity -v -p codesigning` already lists `Utility Tray Local Signing`, say so and exit 0. Else make a key and a self-signed certificate with `openssl req -x509 -newkey rsa:2048 -days 3650 -nodes -subj "/CN=Utility Tray Local Signing" -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning"`, pack it with `openssl pkcs12 -export -legacy`, `security import` it into the login keychain with `-T /usr/bin/codesign`, then `security add-trusted-cert -r trustRoot -p codeSign -k ~/Library/Keychains/login.keychain-db`. Print that macOS will ask for the login password once. Temp files in `mktemp -d`, removed on exit.
- `bundle.sh`: `swift build -c release --arch arm64`; find the binary in `.build/out/Products/Release` or `.build/apple/Products/Release` or `.build/arm64-apple-macosx/release` (fail if none); assemble `build/UtilityTray.app` in a temp dir, then move into place. `Info.plist`: `CFBundleIdentifier`, `CFBundleName` `Utility Tray`, `CFBundleExecutable`, `CFBundlePackageType` `APPL`, `CFBundleShortVersionString` `0.1.0`, `CFBundleVersion` `1`, `LSMinimumSystemVersion` `13.0`, `LSUIElement` true, and every key below with the text `"A plugin you enabled in Utility Tray uses <thing>."`:
  `NSBluetoothAlwaysUsageDescription, NSAppleEventsUsageDescription, NSCalendarsUsageDescription, NSCalendarsFullAccessUsageDescription, NSRemindersUsageDescription, NSRemindersFullAccessUsageDescription, NSContactsUsageDescription, NSCameraUsageDescription, NSMicrophoneUsageDescription, NSLocationUsageDescription, NSLocationWhenInUseUsageDescription, NSPhotoLibraryUsageDescription, NSSpeechRecognitionUsageDescription, NSAppleMusicUsageDescription, NSDesktopFolderUsageDescription, NSDocumentsFolderUsageDescription, NSDownloadsFolderUsageDescription, NSRemovableVolumesUsageDescription, NSNetworkVolumesUsageDescription, NSFileProviderDomainUsageDescription, NSLocalNetworkUsageDescription, NSSystemAdministrationUsageDescription`.
  Check the list against Apple's current "Protected resources" docs and add any macOS key missing here. `plutil -lint`. Sign with `codesign --force --sign "Utility Tray Local Signing"` if the identity exists, else `--sign -` and print `warning: ad-hoc signature: every rebuild asks for permissions again (run scripts/make-signing-cert.sh)`.
- `install.sh`: require `build/UtilityTray.app`; stop the agent; replace `~/Applications/UtilityTray.app`; for each folder in `plugins/` with no same-named folder in `~/.config/utility-tray/plugins/`, copy it there (never overwrite); write and bootstrap the LaunchAgent (same keys as MacConfigSyncer's `install.sh`: `RunAtLoad`, `KeepAlive` `SuccessfulExit=false`, `LimitLoadToSessionType` `Aqua`, `ProcessType` `Interactive`), `ProgramArguments` = the installed binary. Print: "Click the tray icon, review and enable each new plugin."
- `uninstall.sh`: bootout and delete the agent plist, delete `~/Applications/UtilityTray.app`; keep plugins, state and log, and say where they are.

- [ ] **Step 1: Write `tests/test_bundle.sh`**: runs `scripts/bundle.sh`; asserts with `plutil -extract <key> raw build/UtilityTray.app/Contents/Info.plist` that `CFBundleIdentifier` is `me.agate.UtilityTray`, `LSUIElement` is `true`, and each usage key above exists and is non-empty; asserts `codesign --verify --strict build/UtilityTray.app` succeeds. Prints `PASS` or the first failure, exit code to match.
- [ ] **Step 2: Run `sh tests/test_bundle.sh`** — expected: FAIL (no bundle script).
- [ ] **Step 3: Write the four scripts.**
- [ ] **Step 4: Run `sh tests/test_bundle.sh`** — expected: `PASS` (with the ad-hoc warning if no certificate yet). Run `shellcheck scripts/*.sh tests/*.sh` — expected: clean.
- [ ] **Step 5: Commit** `feat: bundle, local signing identity and install scripts`.

### Task 7: The bluetooth-restart plugin, README, first install

**Files:**
- Create: `plugins/bluetooth-restart/plugin.json`, `plugins/bluetooth-restart/restart.sh`, `README.md`
- Test: `tests/test_bluetooth_restart.sh`, `Tests/UtilityTrayCoreTests/RepoPluginsTests.swift`

**Interfaces:**
- Consumes: the manifest format (Task 1), the status line convention (Task 4), the scripts (Task 6).

`plugin.json`: id `bluetooth-restart`, name `Restart Bluetooth`, description `Turn Bluetooth off and on, for when the keyboard will not connect.`, author `agate`, version `1.0.0`, icon `keyboard`, permissions `["bluetooth"]`, requires `["blueutil"]`, one action `{ "title": "Restart Bluetooth", "run": "./restart.sh", "timeout": "30s" }`.

`restart.sh` (exact behavior the spec fixes): `blueutil -p 0; sleep 1; blueutil -p 1`, joined with `;`; a `trap` on TERM and INT runs `blueutil -p 1` then exits 143; at the end it reads `blueutil -p`, prints `UTILITY_TRAY_STATUS: Bluetooth is on` (or `off`) and exits 0 only if it is on.

- [ ] **Step 1: Write `tests/test_bluetooth_restart.sh`**: puts a fake `blueutil` first on PATH (a script that appends its arguments to `$CALLS` and keeps power in `$STATE`, printing it for `-p`). Case 1: run `restart.sh` -> calls file is exactly `-p 0`, `-p 1`, `-p`; stdout contains `UTILITY_TRAY_STATUS: Bluetooth is on`; exit 0. Case 2: start it in the background, after 0.3 s `kill -TERM` it -> within 3 s it exits 143 and the last call is `-p 1`. Case 3: a fake whose `-p 1` leaves power off -> exit non-zero and `Bluetooth is off`.
  Also add `Tests/UtilityTrayCoreTests/RepoPluginsTests.swift` with `testEveryRepoPluginParses`: for each folder in `<repo>/plugins/` (found from `#filePath`), `parseManifest` succeeds with that folder name.
- [ ] **Step 2: Run `sh tests/test_bluetooth_restart.sh`** — expected: FAIL (no plugin).
- [ ] **Step 3: Write the plugin files** (`restart.sh` mode 0755).
- [ ] **Step 4: Run `sh tests/test_bluetooth_restart.sh`** — expected: `PASS`. `shellcheck plugins/*/*.sh` clean.
- [ ] **Step 5: Write `README.md`**: what Utility Tray is (two sentences from the spec's Why), install (`scripts/make-signing-cert.sh` once, `scripts/bundle.sh`, `scripts/install.sh`), the trust gate, the plugin folder, the phase-1 manifest fields and the status line, where the log and state live, and that rebuilding with an ad-hoc signature re-asks every permission.
- [ ] **Step 6: Full check**: `swift test` all pass; `sh tests/test_bundle.sh` PASS; `sh tests/test_bluetooth_restart.sh` PASS.
- [ ] **Step 7: Commit** `feat: bluetooth-restart plugin and README`.
- [ ] **Step 8: Install on this Mac (needs the user at the keyboard, so ask first)**: `sh scripts/make-signing-cert.sh` (the user types the login password once), `sh scripts/bundle.sh`, `sh scripts/install.sh`. The user clicks the tray icon, reviews and enables Restart Bluetooth, clicks it, and allows Bluetooth when macOS asks. Expected: the keyboard reconnects, the log shows `end bluetooth-restart ok`, and the item's tooltip says `Bluetooth is on`.
