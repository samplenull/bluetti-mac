## What's new

- Optional Telegram alerts for AC input loss and restoration with voltage, battery, power, estimated runtime and observed outage duration when known.
- Guided bot setup, chat discovery, status test, Keychain storage and explicit bot/chat replacement.
- Local notification queue with retry after temporary network failures.
- Larger four-segment station icon, unsigned time estimates and dashboard ETA.
- Git-based build numbers and build identity in About.

## Fixes

- Recover AC70P voltage polling after failed reads.
- Normalize residual voltage below 2 V to zero.
- Keep voltage history visible during missing telemetry.
- Reconcile popover host height with content.
- Avoid unsupported output controls on read-only stations.

## Installation

Quit the previous app, download and extract BluettiMonitor-1.2.0.zip, then move the app to Applications. Ad-hoc signed, not notarized; macOS 14+. Universal Apple silicon / Intel build (Intel execution not verified). Existing history and preferences are retained. Telegram is opt-in.

AC input voltage monitoring currently targets AC70P. Notifications indicate voltage at the station, not guaranteed utility availability. Immediate delivery requires the Mac to be running, connected to the station and online.
