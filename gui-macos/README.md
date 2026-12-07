# EmLoad for macOS (SwiftUI)

A native SwiftUI shell for the existing EmLoad Python engine. It speaks the
same newline-delimited JSON-RPC protocol as the WinUI app (`emload rpc`), so
there is exactly one implementation of Apple ID auth, provisioning, signing,
installation and refresh.

```
EmLoad.app (SwiftUI)
      │  JSON lines over stdin/stdout
      ▼
python -m emload rpc
      │
      ├── gsa / anisette      Apple ID + 2FA
      ├── provision           certificates, App IDs, profiles
      ├── signing / zsign     IPA re-signing
      ├── device / usbmuxd    USB + Wi-Fi device I/O
      ├── sideload / registry install + 7-day refresh
      └── jit                 debugserver attach/detach for JIT
```

## Requirements

- Apple silicon or Intel Mac
- macOS 26 Tahoe or newer
- Xcode 16 or newer
- Python 3.10+ with the engine installed from this repository:
  ```bash
  git clone https://github.com/EmTechFlagship/EmLoad.git
  cd EmLoad
  python3 -m venv .venv
  .venv/bin/python -m pip install -e .
  .venv/bin/python -m emload setup
  .venv/bin/python -m emload doctor
  ```
  The Python package is `emload/` at the root of this checkout. Build the app
  from that same directory.
- An iPhone/iPad with Developer Mode enabled and a trusted pairing
- `zsign` (the build script compiles it for this Mac and bundles it; Settings
  can also download the official Apple silicon release or compile from source)

The macOS app is not sandboxed: it needs to spawn Python, talk to `usbmuxd`,
and read/write the user's Application Support folder.

## Build

```bash
./scripts/build-app.sh          # -> dist/EmLoad.app
RUN=1 ./scripts/build-app.sh    # build, sign and launch
```

`EmLoad.xcodeproj` builds the same app directly from Xcode (or `xcodebuild`),
including the bundled Python engine and `zsign`:

```bash
xcodebuild -project EmLoad.xcodeproj -scheme EmLoad -configuration Release \
  -derivedDataPath build/XcodeDerivedData ONLY_ACTIVE_ARCH=YES build
```

Settings live in their own window now. Open them from **EmLoad → Settings…**
(⌘,) in the menu bar.

**Refresh expiring apps on launch** (Settings → General, on by default) re-signs
and reinstalls apps with 0 days left when the app opens. The Apple ID that
signed the app and its device must be available; progress is written to the
activity log. Turn it off with `auto_refresh: false` in `config.json` or the
toggle.

### Beta release builds

Pushing a versioned beta tag (for example, `v0.1.0-beta1`) runs the
`Release` GitHub Actions workflow. You can also run that workflow manually
with a beta channel such as `Beta 1`. It builds
`EmLoad-0.1.0-beta1-macos.dmg` and
`EmLoad-0.1.0-beta1-macos.zip` for Apple silicon and Intel, attaching both to
the same prerelease as the Windows installers. A single-architecture build is
named `macos-arm64` or `macos-x86_64` instead. Open the DMG and drag
`EmLoad.app` onto the Applications shortcut to install. The ZIP contains the
app bundle directly. The app is ad-hoc signed, not notarized. Use only on
macOS 26 or newer, and follow the setup instructions above for the Python
engine requirements.

Each time the packaged app opens, it asks GitHub for a newer release. The
channel comes from EmLoader's `install-receipt.json` (`tier`, or the
`EmLoadRelease` stamp on older receipts): a Stable install is only offered
Stable releases, a Beta install only Beta tags, and a Canary install only
Canary tags. Canary updates also require the $3.99 monthly subscription
(Settings → General). Set `EMLOAD_RECEIPT` to override the receipt path.

When a newer build exists in that channel, EmLoad presents an OTA Update
splash. **Update Now** downloads the macOS archive and installs it without
further clicks; the splash shows download progress and the installing state.
EmLoad then quits and a detached replacer swaps in the new `EmLoad.app` and
reopens it. The new launch reads the handoff written before the restart and
opens the "What's New" sheet for the installed version. If the app bundle is
not writable, the archive is saved to Downloads instead. The release build
stamps `EmLoadRelease` in the bundle (for example `27.3.0-canarybeta2`) so a
later pre-release compares as newer. Updates start with RC 1; older betas are
not offered. Set `EMLOAD_SKIP_UPDATES=1` to skip the automatic check. Check for
Updates in the application menu runs the same check on demand.

### macOS PKG installer

Releases ship as a root-level installer package. It bundles the app,
Python 3.12 and a ready-made venv, so the engine works on a clean Mac without
a checkout or `pip install`:

```bash
./scripts/build-pkg.sh                          # -> dist/EmLoad-27.3.0-canarybeta2-macos.pkg
VERSION=1.2.3 CHANNEL='RC 2' ./scripts/build-pkg.sh
```

The package installs to:

```
/Applications/EmLoad.app
/Library/Frameworks/Python.framework/Versions/3.12
/Library/Application Support/EmLoad/venv
```

`PythonLocator` falls back to that venv when no checkout is present. The venv
is created with `--copies` and its embedded paths are rebased to the absolute
locations above, so it is not relocatable — rebuild the package to change its
contents.

| Input | Default | Purpose |
| --- | --- | --- |
| `VERSION` | `27.3.0` | Package and bundle version |
| `CHANNEL` | `Canary Beta 2` (empty = Stable) | Adds a `-slug` to the file name and `EmLoadRelease` |
| `BUILD_NUMBER` | `10` | `CFBundleVersion` |
| `SKIP_APP_BUILD=1` | off | Reuse `dist/EmLoad.app`, only restamp and package |
| `PYTHON_FRAMEWORK_SOURCE` | local framework | Extracted `Versions/3.12` directory to bundle |
| `VENV_SOURCE` | created with pip | Ready-made venv to copy |

The `.pkg` is ad-hoc signed at the app level and not notarized, so Gatekeeper
may ask you to open it with a right-click on a fresh Mac. To uninstall, delete
`/Applications/EmLoad.app` and `/Library/Application Support/EmLoad`; leave
the shared Python framework in place.

`.github/workflows/build-macos-installer.yml` builds the same package on
`macos-latest`. **Actions → Build macOS installer (PKG) → Run workflow** takes
a version, an optional channel and a build number; *publish* attaches the PKG
to the matching GitHub release.

The build script produces a universal app when both slices compile, and
otherwise keeps the host architecture. It also compiles `zsign` (from
`ZSIGN_SRC`, `~/zsign`, or a clone of zhlynn/zsign) and copies it into the
bundle. The script:

1. runs `swift build -c release` for x86_64 and arm64;
2. assembles `EmLoad.app/Contents/{MacOS,Resources}`;
3. copies the `emload/` package and `pyproject.toml` into
   `Contents/Resources/engine/`;
4. writes the checkout path to `Contents/Resources/engine-root.txt`;
5. compiles `zsign` and installs it in the bundle and in Application Support;
6. ad-hoc signs the bundle (`codesign --force --deep --sign -`).

You can also open `Package.swift` in Xcode and run the `EmLoadMac` scheme. The
app bundle is only produced by the script; Xcode's debug build will look for
the checkout using the same `PythonLocator` rules.

### If `swift build` fails with the Xcode license

```
You have not agreed to the Xcode license agreements.
```

Run `sudo xcodebuild -license` once in Terminal, then retry. This is an Xcode
installation issue, not an EmLoad one.

## Liquid Glass

The app requires macOS 26 (Tahoe) or newer and uses native Liquid Glass APIs.
The main content stays flat, with glass reserved for the navigation sidebar
and the Library inspector:

| Surface | macOS 26+ |
| --- | --- | --- |
| Main content | Flat charcoal surface |
| Sidebar and Library inspector | `NSGlassEffectView` with Liquid Glass selection |

The title bar is hidden and transparent, with a full-size content view. If
**Reduce Transparency** is enabled, both sidebars use a solid background.

## Python discovery

`PythonLocator` checks, in order:

1. `EMLOAD_PYTHON` (full path to an interpreter)
2. `EMLOAD_ROOT` + `.venv/bin/python3` / `python`
3. The checkout recorded in `Contents/Resources/engine-root.txt`
4. `Contents/Resources/engine` (bundled source)
5. Common checkout folders (`~/EmLoad`, `~/EmLoadEngine`, `~/Developer/EmLoad`, …)
6. `/opt/homebrew/bin/python3`, `/usr/local/bin/python3`, `/usr/bin/python3`,
   then `python3` on `PATH`

To point a build at a different engine:

```bash
EMLOAD_PYTHON=/path/to/python3 open gui-macos/dist/EmLoad.app
# or
EMLOAD_ROOT=/path/to/EmLoadServer open gui-macos/dist/EmLoad.app
```

Note that Finder-launched apps get a minimal `PATH`. If the engine starts but
reports missing packages, run `EmLoadEngine doctor` with the same interpreter the app
would pick, or set `EMLOAD_PYTHON` to the venv's `bin/python3`.

## Layout

```
gui-macos/
├── EmLoad.xcodeproj        Xcode project (builds EmLoad.app directly)
├── Package.swift
├── Resources/
│   ├── Info.plist
│   └── E.png                   sidebar brand mark
├── scripts/build-app.sh
├── scripts/build-pkg.sh        root-level .pkg installer (app + Python + venv)
└── Sources/EmLoadMac/
    ├── AppState.swift            engine lifecycle, events, settings
    ├── Services/
    │   ├── RPCClient.swift       NDJSON client + reader threads
    │   ├── PythonLocator.swift   interpreter / checkout discovery
    │   └── Models.swift          JSON → Swift models
    ├── UI/
    │   ├── RootView.swift        @main app entry, shell, header/status bar
    │   ├── Glass.swift           Liquid Glass backdrop, cards, buttons
    │   ├── BrandMark.swift       E.png logo with an SF Symbol fallback
    │   ├── Components.swift      shared layout pieces
    │   ├── SidebarView.swift
    │   ├── SettingsWindow.swift  settings window chrome
    │   ├── LoginSheet.swift      2FA sign-in
    │   └── LogSheet.swift
    └── Pages/
        ├── DevicesView.swift
        ├── SideloadView.swift
        ├── LibraryView.swift
        ├── AccountView.swift
        ├── SettingsView.swift
        └── DiagnosticsView.swift
```

## Hidden pages and developer switches

EmSideStore is disabled in the macOS UI until further notice: it is no longer
shown on the Devices page or in Settings. The views, models, status calls and
RPC methods remain in the source, so re-enabling it is a one-line change.

## Troubleshooting

**"The EmLoad engine could not start"**
Run the command shown in the error with the same interpreter:

```bash
/Users/you/EmLoad/.venv/bin/python -m emload doctor
```

**`ModuleNotFoundError: requests` / `pymobiledevice3`**
The app found a system Python without the engine's dependencies. Create a venv
in the checkout, `pip install -e .`, and relaunch (or set `EMLOAD_PYTHON`).

**No devices**
Unlock the phone and tap Trust. Check `emload devices` in Terminal. On macOS,
`pymobiledevice3` uses `usbmuxd` from the system; no Apple Devices app is
needed.

**Using EmLoad on an Intel Mac**
Build with `./scripts/build-app.sh` on that Mac, or install a universal
`macos` release. `zsign` is compiled from source during the build because
upstream only publishes an Apple silicon macOS binary. The app passes that
binary to the engine as `EMLOAD_ZSIGN`.

**The app opens but the window is invisible**
Make sure you launched the assembled `.app` (not the raw SwiftPM executable)
and that **Reduce Transparency** is off. The window backdrop intentionally
shows the desktop on macOS 26.
