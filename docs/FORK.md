# Fork notes — 1.3.0

See the [README](../README.md) for user setup, [1.3.0 release notes](releases/1.3.0.md) for changes, and [upstream notes](DEVELOPMENT.md) for inherited protocol details.

## Charging control (AC70P)

The encrypted AC70P profile supports reading and writing register 2020 (Standard = 0, Silent = 1, Turbo = 2). Other encrypted writes remain disabled. The dedicated write checks the Modbus acknowledgement and reads the station back before confirming a change. Manual and automatic operations use the existing serial monitor queue.

Adaptive is an application-level policy, not a fourth register value. It switches between Standard and Turbo using configurable SOC thresholds (30% and 80% by default), a minimum voltage (190 V), and a qualification period (30 s). Turbo is allowed after consecutive fresh readings at or above the threshold, with polling no slower than 10 s; a reading below the threshold or reaching the upper SOC threshold returns to Standard immediately. Missing data interrupts qualification. Temporary BLE loss resets the qualification window without disabling automation. Unconfirmed automatic writes trigger fresh reads and bounded retry backoff (2–30 s); a failed Turbo write never delays a Standard request. Adaptive opt-in persists in UserDefaults as the selected station UUID (adaptiveChargingStationID). App launch and monitor restarts for polling/connection behavior restore it only for the same AC70P. Changing or forgetting the station and manual mode selection clear the opt-in. A new monitor starts with a fresh qualification window; no cached reading is used for control. Numeric settings also persist. Mac sleep, quitting or Bluetooth loss can leave the station in its last hardware mode. The voltage setting is a user preference, not an electrical safety limit.

All three manual modes and the simplified Adaptive policy have been exercised on the fork author's AC70P. The popover separates three hardware mode tiles from a purple Adaptive switch. The switch remains enabled during BLE interruptions; a status message explains unavailable telemetry. Charging settings share the same Boolean policy state. The dashboard displays hardware mode and Adaptive separately.

## Notifications

AppModel feeds readings and interruptions into TelegramNotifications. GridEventDetector confirms transitions after at least two consecutive samples spanning the configured delay (15 s default). Missing readings and gaps reset candidates, never count as zero. Initial baseline is silent. A confirmed outage start is persisted across gaps and restarts; when there are monitoring gaps the duration is labeled approximate. Duration is unknown when the start was not observed. These are station AC input events, not independently verified utility outages.

BatteryAlertDetector tracks warning and critical levels (defaults 30% and 10%) only during estimated discharge, independently per channel. Each level rearms five percentage points above its threshold. When both warning and critical are enabled on a channel, a first reading below critical triggers only the critical alert. Full charge is determined by SOC reaching 100%, independently of net power or connected loads; an initial reading at 100% is silent. It rearms after SOC reaches 95% or below. Latches persist across app restarts and reconnects for the monitored station.

The Events matrix selects each event independently for Telegram and macOS. Channel switches remain independent. NativeNotifications uses UserNotifications and requests permission on enable; local delivery needs no network or Telegram credentials. macOS settings and Focus may suppress presentation. Each channel has a test button.

TelegramMessageFormatter escapes dynamic HTML; NativeMessageFormatter generates compact plain-text notifications independently. Telegram adds the original observation time when delivery is delayed by at least 60 seconds. TelegramAPI uses an ephemeral HTTPS session and rejects redirects. Starting with 1.3.1, TelegramSecretStore stores the bot token in an owner-only (0600), unencrypted secrets.json under BluettiMonitorPersonal. Writes replace the file atomically. A missing file triggers a one-time read-only migration for an existing connection; an empty record prevents reimport. The legacy Keychain item is left intact for rollback. Failed migration is reported without overwriting the old credential. Config, confirmed state, battery snapshots and bounded FIFO (100 events) still persist under telegramNotificationState.v1 in UserDefaults. Transient errors retry with backoff; permanent errors need correction. Ambiguous network failures may duplicate delivery. With Telegram enabled, the app also long-polls for the read-only `/status` command, restricted to the saved private chat. Incoming polling pauses during chat discovery; responses use the latest in-memory reading and mark stale data explicitly.

Saved connection metadata is separate from edits. Test a new destination before saving. Cancel preserves the active connection. Switching destination discards its old Telegram queue. Removing credentials does not disable macOS notifications.

## History and presentation

AC70P voltage probing retries after errors; residual readings below 2 V normalize to zero. Both power and voltage charts preserve gaps; the voltage chart fills the area under each continuous run while retaining limit markers and min/max readings. The station glyph shows four charge segments independent of charge direction. Estimated duration appears in the dashboard and menu without signs. Build metadata includes Git commit count, revision and UTC date.

## Release checks

Run `swift test` and `UNIVERSAL=1 ./scripts/build-app.sh` on macOS. Verify About, the bundle version and both binary architectures. Check manual mode readback, Adaptive thresholds, persistence through app relaunch and polling changes, clearing opt-in on manual selection and station changes, history, local token migration and file permissions, AC input loss/restoration, BLE gaps, popover resizing, charts, both notification channels, routing, battery warning/critical/full-charge transitions and destination editing/cancellation. Publish the ZIP against the tested main commit. The build is ad-hoc signed, not notarized.

The author verified manual charging modes, Adaptive behavior and earlier Telegram delivery on an AC70P. Final 1.3.0 notification behavior (including full-charge delivery with DC load and outage duration across BLE gaps), the exact release build, and Intel execution have not yet been confirmed.
