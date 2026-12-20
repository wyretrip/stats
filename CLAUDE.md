# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**Stats** — a macOS menu bar system monitor (CPU/GPU/RAM/Disk/Net/Battery/Sensors/Bluetooth/Clock). Pure Swift + AppKit, no package managers (no CocoaPods/Carthage/SPM manifest). Everything is wired through `Stats.xcodeproj`. Bundle id `eu.exelban.Stats`.

## Build / test / lint

Open `Stats.xcodeproj` in Xcode for day-to-day work. The three shared schemes are **Stats** (main app + tests), **SMC** (CLI tool), **WidgetsExtension** (Home Screen widgets).

- Build like CI does (no signing): `xcodebuild -scheme Stats -destination 'platform=macOS' -configuration Release archive CODE_SIGNING_ALLOWED=NO`
- Run tests: `xcodebuild test -scheme Stats -destination 'platform=macOS'`. Test target lives in `Tests/` (e.g. `Tests/RAM.swift`).
- Run a single test: add `-only-testing:StatsTests/RAM/testProcessReader_parseProcess` to the `xcodebuild test` command (target is `StatsTests`; class is the XCTestCase name).
- Lint: SwiftLint (CI uses `norio-nomura/action-swiftlint@3.2.1`). Rules in `.swiftlint.yml` — notable: `line_length: 200`, `file_length: 1400/1800`, `type_body_length: 700/1000`. Several rules are disabled project-wide (`force_cast`, `type_name`, `cyclomatic_complexity`, `trailing_whitespace`, `opening_brace`, `function_body_length`, etc.) — don't re-introduce them.
- Release pipeline: `make build` runs `clean → next-version → archive → notarize → sign → prepare-dmg → prepare-dSYM → open`. Requires an `AC_PASSWORD` keychain profile for `xcrun notarytool`. Individual phases are their own targets (`make archive`, `make notarize`, `make sign`, `make prepare-dmg`, `make prepare-dSYM`, `make check`, `make history`). `make next-version` bumps `CFBundleVersion` in `Stats/Supporting Files/Info.plist`.
- `make smc` — builds the standalone `smc` CLI (delegates to `SMC/Makefile`).
- `make leveldb` — rebuilds the bundled `Kit/lldb/libleveldb.a` (universal x86_64+arm64) from `google/leveldb`. Only needed if the static archive has to change.

## Architecture

Everything sits on a **module plugin system** defined in the `Kit` framework. The app shell (`Stats/AppDelegate.swift`) is a thin loader — it imports each module framework, constructs one instance of each `Module` subclass, and calls `mount()` on all of them.

### Modules (`Modules/<Name>/`)
One folder per sensor domain: `CPU`, `GPU`, `RAM`, `Disk`, `Net`, `Battery`, `Sensors`, `Bluetooth`, `Clock`. Each is its own framework target. A module always contains:
- `config.plist` — the module's contract. Declares `Name`, `Symbol`/`AlternativeSymbol` (SF Symbols), `State` (default-on), `Widgets` (which widget types are available + which is default + per-widget `Preview`/`Unsupported colors`/`Order`), `Settings`, `Preview`. Read by `module_c.init(in:)` in `Kit/module/module.swift`.
- `main.swift` — subclasses `Kit.Module`, instantiates the module's `Reader` objects, and wires callbacks that push values into the popup / portal / widgets.
- `readers.swift` — one or more `Reader<T: Codable>` subclasses; each reader produces a typed snapshot on an interval managed by `Repeater` (`Kit/plugins/Repeater.swift`). Readers are started by `Module.mount()` and stopped by `terminate()`.
- `popup.swift`, `portal.swift`, `settings.swift`, `widget.swift`, `preview.swift`, `notifications.swift` — UI surfaces. Not every module has all of them.

**To add a module**: create `Modules/<Name>/` with at least `config.plist` + `main.swift`, add a framework target in the Xcode project, then import it and append an instance to the `modules: [Module]` array in `Stats/AppDelegate.swift`.

### Kit framework (`Kit/`)
Shared infrastructure all modules link against.
- `Kit/module/` — base classes: `Module`, `Reader`, `Popup`, `Portal`, `Widget`, `Window`, notifications. `Module` owns a `MenuBar` (one `NSStatusItem` slot), a popup window, a settings view, and its readers.
- `Kit/Widgets/` — reusable menu-bar widget renderers (`Mini`, `BarChart`, `LineChart`, `PieChart`, `NetworkChart`, `Speed`, `Tachometer`, `Memory`, `Battery`, `Dot`, `Stack`, `Label`, `Text`). These are referenced by name from a module's `config.plist` under the `Widgets` key.
- `Kit/plugins/` — cross-cutting services:
  - `Store` — `UserDefaults`-backed key/value, singleton `Store.shared`. Module preferences use the convention `"\(config.name)_<key>"` (e.g. `"CPU_state"`, `"RAM_splitValue"`).
  - `Updater` — checks `https://api.mac-stats.com/release/latest` with `api.github.com` fallback (constructed in `AppDelegate.swift`).
  - `Remote`, `Reachability`, `Repeater`, `Logger` (`NextLog`), `DB`, `SystemKit`, `Charts`.
- `Kit/lldb/` — bundled leveldb static lib + Obj-C bridge (`lldb.h`, `lldb.m`). Used by `DB`.

Inter-component communication is almost entirely **`NotificationCenter`** with typed names (`.pause`, `.toggleModule`, `.togglePopup`, `.toggleWidget`, `.openWindow`, `.clickInSettings`). When adding features that cross module boundaries, prefer extending these notifications over direct coupling.

### SMC subsystem (`SMC/`)
- `SMC/smc.swift` — the SMC reader/writer wrapper used by modules (via `SMC.shared`).
- `SMC/main.swift` — a standalone `smc` CLI (commands: `list`, `set`, `fan`, `fans`, `reset`, `help`). Built by the `SMC` scheme / `make smc`.
- `SMC/Helper/` — a privileged XPC helper (`eu.exelban.Stats.SMC.Helper`) used for fan control. Interface in `SMC/Helper/protocol.swift` (`HelperProtocol`). The helper validates the caller's code signature before accepting connections. Install/update is driven by `SMCHelper.shared.checkForUpdate()` in `AppDelegate`.

Fan control is **legacy / unmaintained** (per README) — don't build new features against it; fixes are welcome but it's explicitly out-of-scope for support.

### App shell (`Stats/`)
- `AppDelegate.swift` — startup order: `parseArguments()` → `parseVersion()` → `SMCHelper.shared.checkForUpdate()` → `setup { modules.reversed().forEach { $0.mount() } }` → `defaultValues()` → `icon()`. Registers global + local key-event monitors and listens for `.pause`.
- `Views/` — app-level windows: `Settings`, `Dashboard`, `Setup`, `Update`, `Support`, `AppSettings`, `CombinedView` (the optional single-icon combined menubar mode).
- `Supporting Files/` — `Info.plist`, `Stats.entitlements`, assets, and the 40+ `*.lproj/` localizations. i18n PRs only touch `Localizable.strings` inside a single `.lproj`.

### Widgets extension (`Widgets/`)
WidgetKit Home Screen widgets — CPU, GPU, RAM, Disk, Network, and a `UnitedWidget`. The extension imports the same module frameworks as the main app. Data crosses the process boundary via a shared App Group `UserDefaults` suite (`\(TeamId).eu.exelban.Stats.widgets`) — see `userDefaults` on `Module`.

### LaunchAtLogin (`LaunchAtLogin/`)
Bundled launch-at-login helper with its own entitlements.

## Conventions worth knowing

- **Preferences keys are namespaced by module name**: `Store.shared.bool(key: "\(config.name)_usagePerCore", ...)`. Keep this pattern when adding settings.
- **`Reader<T>` values must be `Codable`** — they're persisted/serialized (e.g. `CPU_Load`, `CPU_AverageLoad`). Some also conform to `RemoteType` to emit a compact CSV-ish line for the Remote plugin.
- **Availability check first**: `Module.available` is set from each module's `isAvailable()`; disabled modules never mount readers. Hardware-gated features (Apple Silicon, certain Mac models) go through this flag.
- **Deployment target**: macOS 11+ per README; keep APIs compatible. `#if arch(arm64)` is used where behavior genuinely diverges (e.g. `SMC.resetFanControl()`).
- **External HTTP endpoints** are `api.mac-stats.com` and `api.github.com` only — documented in README under "External API".

## GitHub Actions

- `.github/workflows/build.yaml` — runs on every push/PR to `master`, `macos-15`, release archive without signing.
- `.github/workflows/linter.yaml` — SwiftLint on every Swift file change (`ubuntu-latest`).
- `.github/workflows/i18n.yaml` — i18n automation for translation PRs.
