# Sweep

A native macOS cleaner for the junk that piles up on a developer's Mac. Written in Swift and SwiftUI, no dependencies, about 3 MB.

## What it cleans

- **Smart Care**: scans system, developer and project junk in one go.
- **System Junk**: app caches, logs, installers in Downloads, Trash.
- **Developer Junk**: Xcode DerivedData, archives and device support, simulator caches, npm / Yarn / pnpm, Gradle, CocoaPods, Homebrew, pip, uv, Bun, Cargo, Go, Dart pub cache, FVM Flutter SDKs, simulators whose iOS version is gone, Android emulators and system images, Docker build cache and unused images (never volumes).
- **Project Cleanup**: `node_modules`, Flutter `build` and `.dart_tool`, `Pods`, Android `build` / `.gradle`, Rust `target`, `.next`, `.nuxt`, `.turbo`. Projects you haven't touched for 30+ days are preselected.
- **Large Files**: files over 500 MB in your home folder. These always go to the Trash.
- **Uninstaller**: removes an app together with its preferences, caches and containers. Everything goes to the Trash.
- **Automation**: clean on a schedule (daily, weekly or monthly) and/or when free space drops below a limit.
- **Menu bar panel**: click ✨ for live Mac health (disk, memory pressure, battery, CPU load and temperature), Wi‑Fi with a speed test, connected Bluetooth devices and their battery, and a timer. The timer keeps running when the panel closes, shows its countdown in the menu bar, and ends with a soft "Bubble" sound played five times.
- **Open at login**: turn it on in Settings › General › Startup. Sweep then starts quietly in the menu bar, without opening its window.

## Careful by design

- **Trash by default**: cleaned files go to the Trash, so you can change your mind. Choose permanent deletion in Settings. Cleaning because space is low always deletes for good, since the Trash frees nothing; so do simulators and Docker, which their own tools remove.
- **Exclusions**: list files and folders in Settings › Exclusions, or click *Never touch* on any result. Sweep never scans, cleans or uninstalls them, even in automatic cleans.
- Every scan ends on a review screen. Open any row to see its full path and what's inside, and pick individual files.
- **Usage check**: Sweep reads each project's `gradle-wrapper.properties` and `.fvmrc`, and marks every Gradle version and Flutter SDK as *Used by …* or *Not used by any project*. Only unused ones are preselected, Sweep warns you before deleting a used one, and automatic cleaning never removes them.
- Xcode archives show the app ID, version and whether the build was uploaded.
- Photos, Music, TV, iMovie and Final Cut libraries are never offered.

## Install

Download `Sweep.dmg` from [Releases](../../releases), open it and drag Sweep to Applications. Requires macOS 15 or later (Intel or Apple Silicon).

Sweep isn't notarized by Apple yet, so the first launch is blocked. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Sweep. Or run:

```bash
xattr -dr com.apple.quarantine /Applications/Sweep.app
```

To let Sweep measure and empty the Trash, give it Full Disk Access in the same settings pane. The first time you open the menu bar panel, macOS asks whether Sweep may use Bluetooth: allow it to see your devices' battery levels. It also asks once for Location: macOS shares the Wi‑Fi network's name only with apps allowed to use Location, and Sweep never reads where you are.

Sweep checks GitHub for a newer release at launch and once a day. The request is anonymous and sends nothing about your Mac. When a new version is out, a blue dot appears on the menu bar icon and a notice shows in Smart Care and the menu bar panel. **Update now** downloads it, checks it against the SHA-256 published by GitHub, replaces Sweep and reopens it.

Sweep speaks English and French. It follows your Mac's language; change it in Settings › General › Language.

If Sweep crashes, it sends an anonymous report to [Sentry](https://sentry.io) so the bug can be fixed: the stack trace and the versions of Sweep and macOS. It never sends your files, folder names, your Mac's name or anything about you. Turn it off in Settings › General › Privacy.

## Build from source

Needs the Xcode command line tools.

```bash
./scripts/build-app.sh            # builds dist/Sweep.app (Intel + Apple Silicon)
./scripts/build-app.sh --install  # also copies it to /Applications
./scripts/build-app.sh --dmg      # also makes dist/Sweep.dmg and sends its debug symbols to Sentry
```

## Translations

English texts live in the code and are the keys of `Resources/fr.lproj/Localizable.strings`. `./scripts/check-translations.sh` lists anything missing.

## How automation works

Turning automation on installs a LaunchAgent (`~/Library/LaunchAgents/com.sweep.app.agent.plist`) that runs `Sweep --auto` every 15 minutes. Each run checks whether a scheduled clean is due or free space is below the limit (at most one low-space clean every 6 hours), cleans what you ticked in Automation, and sends a notification. Turning both switches off removes the agent. Only a copy of Sweep in an Applications folder can install the agent.

Settings and history live in `~/Library/Application Support/Sweep/`, with the agent log in `agent.log`.

## License

MIT
