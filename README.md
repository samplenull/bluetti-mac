# Bluetti Monitor for macOS

A lightweight macOS menu bar monitor for BLUETTI portable power stations, with live power readings, AC input voltage history and a customizable compact status indicator.

This is an independent personal fork of [boglab33/bluetti-mac](https://github.com/boglab33/bluetti-mac), originally developed as the macOS companion to [bluetti-gnome](https://github.com/boglab33/bluetti-gnome). It builds on the original project's local Bluetooth monitoring and extends it for everyday power and grid-voltage monitoring.

**Version 1.3.2** · macOS 14+ · Swift / SwiftUI · GPL-2.0-or-later

**[Download latest release](https://github.com/samplenull/bluetti-mac/releases/latest)** · Universal build (Apple silicon / Intel)

See [release notes](docs/releases/1.3.2.md) for the changes in 1.3.2.

[Features](#features) · [Screenshots](#screenshots) · [Charging](#ac70p-charging-control) · [Notifications](#notifications) · [Build and install](#build-and-install) · [Compatibility](#compatibility) · [Credits](#credits)

<p align="center">
  <img src="docs/screenshots/fork/dashboard.webp" width="900" alt="Bluetti Dashboard showing battery charge, estimated time left, charging mode, Adaptive status and power and voltage history">
</p>

## Features

- **Compact menu bar indicator:** battery percentage and power in two lines or a single line, with configurable font sizes, input/output colors, a four-segment station icon, optional time estimate and direction markers.
- **Live power flow:** battery charge, grid and solar/DC input, AC and DC/USB output, and estimated time to full or time left when available.
- **AC input voltage:** real voltage readings from the AC70P, with configurable warning limits and a red lightning indicator in the menu bar when nonzero voltage falls outside them.
- **Independent charts:** power/battery and voltage histories, each with its own range selector, hover details and larger views in the dashboard.
- **Local history:** raw readings for one hour and minute summaries for seven days, including voltage minimum, maximum and sample-weighted mean.
- **Settings:** station discovery, polling interval, connection behavior, menu bar appearance, optional product photo and launch at login.
- **Encrypted BLE support:** telemetry for supported encrypted stations, including the AC70P tested with this fork. Manual charging-mode control and opt-in Adaptive charging are available for AC70P; encrypted output switching remains disabled.
- **Optional Telegram and macOS notifications:** confirmed AC input loss/restoration, configurable low/critical battery alerts while discharging, full-charge alerts, independent per-event channel selection, test messages, private local token storage, queued Telegram delivery and on-demand `/status` replies.

No cloud account or background service is required for local monitoring. Optional Telegram notifications send station status to the configured chat via Telegram's Bot API. The optional official product photo is downloaded from BLUETTI's website and cached locally; photo downloads, Telegram delivery and macOS notifications are disabled by default.

## Screenshots

Real screenshots of Bluetti Monitor running with a BLUETTI AC70P. The popover, dashboard and notification settings are shown in version 1.3.2 during an AC input outage.

<p align="center">
  <img src="docs/screenshots/fork/menu-bar.webp" width="232" alt="Compact menu bar indicator with station icon, 90% charge, 96 W discharge and 8 h 6 min remaining"><br>
  <em>Compact two-line status indicator</em>
</p>

<p align="center">
  <img src="docs/screenshots/fork/popover.webp" width="400" alt="Menu bar popover with live power flow, history charts and AC70P charging controls">
</p>

<p align="center">
  <em>Popover: live readings, independent history charts and Adaptive charging controls</em>
</p>

<p align="center">
  <img src="docs/screenshots/fork/settings.webp" width="680" alt="Notification settings with Telegram and macOS event routing and battery thresholds"><br>
  <em>Notification settings: event routing and configurable thresholds</em>
</p>

The dashboard (shown at the top) opens from the chart icon in the popover and uses the same live connection and history.

## Menu bar customization

The default layout is a compact two-line display: battery percentage above power. **Input first** shows total input power whenever it is positive, otherwise total output power. Colors distinguish the two directions without requiring extra text.

| Setting | Options |
| --- | --- |
| Layout | Two lines / one line |
| Font size | Top or inline: 9–14 pt; power: 7–12 pt |
| Power display | Input first / adaptive / input and output / load only / net power |
| Battery icon | When active / always / never |
| Battery percentage | Show / hide |
| Direction marker | None / signs / arrows (Input first mode) |
| Colors | Custom input and output colors, or monochrome |
| Estimated time | Show / hide |
| Voltage | Warning icon only / always / outside limits / never |
| Voltage limits | Configurable; default 207–253 V |

Adaptive and net power modes use the difference between reported input and output; this is not a direct measurement of battery current. Font sizes may be scaled down together to fit the available menu bar height.

## Voltage monitoring and history

The AC70P input-voltage register is read over BLE (register `1314`, resolution 0.1 V). The filled voltage graph automatically adjusts its voltage scale, preserves gaps in telemetry, includes a 230 V reference and highlights readings outside the configured limits. The dashboard provides a larger view of the same data.

For AC70P, battery-only runtime estimates automatically learn a two-coefficient discharge model from up to seven days of local history. The app refits on startup and every 15 minutes of fresh telemetry, accepting a model only when there are enough independent discharge runs and it improves held-out prediction error. Otherwise the nominal-capacity estimate is used. Charging estimates are unchanged. Low-charge runtime remains approximate because the reported state of charge need not be linear.

During battery-only discharge on AC70P, the expanded Dashboard ETA diagnostics also show the station's own remaining-time estimate (BLE register `104`, tenths of an hour) and its difference from the app estimate. The menu bar, popover and notifications retain the app estimate. The optional diagnostic read is isolated from core telemetry; failures trigger a cooldown and do not discard the power reading. Both estimates, when available, are stored together in raw history and in the last sample of each minute bucket. Older history remains readable. Charging and bypass interpretation of this register has not been validated; a reported zero is not proof of physical battery depletion.

Both charts offer `15m`, `1h`, `3h`, `12h`, `24h`, `3d`, and `7d` ranges. Each chart remembers its range independently; the popover and dashboard share the selected range for each chart type.

| Retention | Detail |
| --- | --- |
| Last hour | Individual readings |
| Last seven days | One-minute summaries |

Voltage summaries preserve positive minimum, maximum and sample-weighted mean, plus the number of measured zero-voltage samples. Zero means the station reports no AC input; missing telemetry (for example, during Mac sleep or BLE disconnection) is not a measured zero. Historical aggregates may obscure short transitions, so the app does not claim exact outage duration or utility-grid availability. A relay upstream of the station can also disconnect its input.

This is a monitoring tool, not a calibrated voltage meter, electrical protection device or safety alarm.

## AC70P charging control

The popover presents three hardware charging choices: Silent (blue), Standard (green) and Turbo (orange), with a separate purple Adaptive switch. The confirmed hardware mode remains selected while Adaptive is enabled. The dashboard displays hardware mode and Adaptive independently. Adaptive is an app-level policy that switches between Standard and Turbo. Enable or disable Adaptive in the popover or Settings → Charging. The settings also provide two battery thresholds, one minimum voltage, and a waiting period. Defaults: enable Turbo at or below 30% after 30 seconds of consecutive fresh readings at or above 190 V; return to Standard at 80% or immediately below the configured voltage. Silent remains manual. Automatic Turbo requires an update interval of at most 10 seconds. Missing data pauses decisions and interrupts the waiting period. Manual selection disables Adaptive. Both the policy settings and opt-in persist across app launches and polling or connection-behavior changes. The opt-in is bound to the selected station's identifier; switching or forgetting the station clears it. Startup and reconnect decisions require fresh station telemetry. Temporary BLE loss and unconfirmed automatic writes do not disable Adaptive. Decisions resume from fresh telemetry; repeated unconfirmed writes are rate-limited (2–30 s backoff), and a failed Turbo write does not delay a downshift to Standard. The station can retain its last mode when the Mac sleeps, quits or loses Bluetooth. The voltage threshold is a user preference, not a verified safe voltage for every installation; this feature does not replace electrical protection.

## Notifications

Settings → Notifications also offers optional native macOS notifications with a separate test button. The Events matrix lets you select Telegram, macOS, both, or neither for each event independently. Both channels share the battery thresholds, but delivery and battery-alert latches are independent. Local delivery works without Telegram or internet access. Low battery warning defaults to 30%, critical alert to 10%. Both are configurable and trigger only during estimated battery discharge. Each level rearms after charge recovers five percentage points above its threshold. A first observation at critical charge sends only the critical alert on a channel where both battery warnings are enabled. The full-charge event fires when the battery reports 100% regardless of input/output power or connected loads; the first reading at 100% is silent, and after a full charge it rearms at 95% or below. The latches persist across app restarts and reconnects for the monitored station. Native notifications require macOS permission and are subject to system notification and Focus settings. Use the separate channel switches and test buttons to enable and verify delivery, and save the event matrix and thresholds with **Save Settings**.

Settings → Notifications includes a step-by-step setup guide. Telegram notifications are optional and require your own bot; no separate server is needed.

1. Open [@BotFather](https://t.me/BotFather), send `/newbot`, choose a display name and a unique username ending in `bot`, and copy the API token.
2. In Settings → Notifications, choose **Set Up Bot**, paste the token and click **Check Bot**. Open the displayed bot link.
3. Press **Start** in the bot's private chat and send any message. Back in the app, click **Detect Chat** and select your own chat with **Use**. Chat ID can also be entered manually.
4. Click **Send Test** to receive the current station status, then **Save Connection**. Enable Telegram notifications, select your events and click **Save Settings**.

### Request current status

With Telegram notifications enabled, send `/status` in the configured private chat (also available in the bot command menu). The app replies with the latest station reading: AC input state and voltage, battery, input/output power, estimated time left or time to full, and charging mode when available. Stale readings are clearly labeled as last known data with the observation timestamp. No new Bluetooth connection is needed.

<p align="center">
  <img src="docs/screenshots/fork/telegram-status.png" width="320" alt="Telegram bot reply to /status during a power outage, showing charge, load, time left and Adaptive charging mode"><br>
  <em>Request the station status from Telegram during a power outage</em>
</p>

Only the saved private chat is authorized. The Mac must be awake, running Bluetti Monitor and connected to the internet. Replies are not queued for offline delivery; requests older than two minutes are ignored. Use a dedicated bot with no other polling client or webhook. Incoming polling pauses while editing the bot/chat connection and does not affect outgoing event notifications.

The Telegram section shows the saved bot, local token status and Chat ID. **Change Bot** replaces the token; **Change Chat** keeps the bot and changes the recipient. Test the new destination before saving. Cancel preserves the saved connection. Changing destinations clears the old Telegram queue. **Remove credentials** disables Telegram and removes its token and queue without disabling macOS notifications.

Keep the bot token private. Starting with 1.3.1, it is stored in `~/Library/Application Support/BluettiMonitorPersonal/secrets.json` (owner-only permissions `0600`, plaintext). The app creates this file automatically when credentials are first accessed or saved. Existing connections import the Keychain token once, with permission if requested; a fresh installation does not access Keychain. You may also set up the bot again if migration fails. The old Keychain entry remains untouched for downgrade compatibility; removing credentials empties the local record and prevents reimport. Do not share this file or include it in public backups or source control. Other processes running as your account can read it. Restart the app after manual changes. To invalidate a compromised token, revoke it with BotFather.

The detector uses normalized AC input voltage, not input watts. It confirms changes over 15 seconds by default (at least two readings), establishes the initial state silently, and never interprets missing BLE data as an outage. State and up to 100 queued events persist locally. Messages include the observed event time; a confirmed outage start is retained across monitoring gaps and restarts; the elapsed observation window is then marked approximate, not a verified continuous outage. Duration remains unknown if the start was never observed. Network and rate-limit errors are retried; permanent API errors require correction and Retry. Telegram cannot guarantee exactly-once delivery after an ambiguous network failure. The Mac and internet connection must be available for immediate delivery. AC input loss can also mean an upstream relay disconnected the station, rather than a utility outage.

## Build and install

### Install a release

1. Download the application ZIP from the [latest release](https://github.com/samplenull/bluetti-mac/releases/latest), rather than the automatically generated source-code archives.
2. Extract the ZIP and move `Bluetti Monitor.app` to `/Applications`.
3. Open the app and allow Bluetooth access when prompted.

The release is ad-hoc signed, not notarized by Apple. macOS may block the first launch. If you trust the downloaded application, review the alert in **System Settings → Privacy & Security** and use **Open Anyway** if offered. You can also build from source instead. The universal binary targets Apple silicon and Intel; testing on an Intel Mac has not yet been confirmed.

### Build from source

Requirements: macOS 14 or later, Xcode or the Command Line Tools, and a supported Bluetooth-enabled station.

```bash
git clone https://github.com/samplenull/bluetti-mac.git
cd bluetti-mac
swift test
./scripts/build-app.sh
open "build/Bluetti Monitor.app"
```

The build produces `build/Bluetti Monitor.app` and `build/BluettiMonitor-<version>.zip`. Local builds are ad-hoc signed by default; configure a [persistent local signing identity](docs/LOCAL_SIGNING.md) to reduce repeated Bluetooth and other system authorization prompts during development. Developer ID signing and notarization are not configured for this fork's published release.

On first launch, allow Bluetooth access. Close the official BLUETTI phone app if the station is already connected to it. Select a station in **Settings → Station** if automatic discovery does not find the desired device.

To install permanently, quit the app, move it to `/Applications`, then enable **Launch at login** in **Settings → General** if desired.

For a universal Apple silicon / Intel distribution build, use `UNIVERSAL=1 ./scripts/build-app.sh`. It ignores the optional local signing identity; locally signed archives have a separate `-local.zip` suffix.

The release version is set in `Resources/Info.plist`. The build script derives the bundle build number from `git rev-list --count HEAD` and records the Git revision and UTC build time. These appear in Settings → About. Rebuilding the same commit keeps its build number; different branches may share a number, so use the revision to identify the exact source. Shallow clones count only available commits. Source archives without Git metadata retain the build number from the source plist. The script does not modify tracked files.

## Compatibility

This fork's encrypted BLE connection, live power and AC input voltage have been exercised on an AC70P. The inherited register maps cover other BLUETTI models, including AC180, AC200PL, AC200M, AC300, AC500, EB3A and EP500. Not every model or firmware version has been verified with this fork.

- AC input voltage polling is currently implemented specifically for AC70P.
- Encrypted stations are read-only except for AC70P charging-mode control (register 2020). Standard, Silent and Turbo manual changes have been verified on the fork author's AC70P. The simplified Adaptive policy has also been exercised on the fork author's AC70P; the final notification changes have not yet been fully validated through a real outage and recharge cycle. Unencrypted output controls are available only on models with supported control registers.
- The station may allow only one Bluetooth connection at a time. Disable **Stay connected** or quit the app to allow the phone app to connect.
- Polling defaults to three seconds and can be changed in Station settings. Readings are sampled, not continuous.

## Local data and implementation

The fork uses its own bundle identifier (`io.github.samplenull.bluetti-monitor`) and application support directory to keep its preferences and history separate from upstream.

History is stored in `~/Library/Application Support/BluettiMonitorPersonal/history.json`. No database or external service is needed.

| Component | Responsibility |
| --- | --- |
| `Sources/BluettiCore` | Modbus framing, device profiles, encryption, history aggregation, adaptive charging, notification detection and menu bar presentation |
| `Sources/BluettiMonitor` | CoreBluetooth polling, app state, SwiftUI popover, dashboard, charts, settings and notification delivery |
| `Tests/BluettiCoreTests` | Protocol, encryption, history, indicator, charging and notification logic tests |
| `scripts/build-app.sh` | Build, app bundle and archive |

See [current fork notes](docs/FORK.md) and the [original development notes](docs/DEVELOPMENT.md) for inherited protocol details and architecture. Some of their status and release information predates the changes in this fork.

## Credits

- [boglab33/bluetti-mac](https://github.com/boglab33/bluetti-mac) — original macOS application and upstream project.
- [boglab33/bluetti-gnome](https://github.com/boglab33/bluetti-gnome) — original GNOME Shell implementation.
- [wildcatzita's upstream PR #1](https://github.com/boglab33/bluetti-mac/pull/1) — encrypted BLE implementation used as the basis for this fork's connection support.
- [bluetti-bt-lib](https://github.com/Patrick762/bluetti-bt-lib) and [bluetti-registers](https://github.com/bluetti-community/bluetti-registers) — community protocol and register definitions.

## License

GPL-2.0-or-later, inherited from upstream. Register maps and encryption components retain their original MIT notices (see `Devices.swift` and `Encryption.swift`). This project is unofficial and is not affiliated with BLUETTI.
