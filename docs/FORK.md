# Fork notes — 1.2.0

See the [README](../README.md) for user setup and [upstream notes](DEVELOPMENT.md) for protocol details.

## Changes since 1.1.0

AC70P voltage probing retries after errors; residual readings below 2 V normalize to zero. The voltage chart remains mounted and the popover's AppKit host height is reconciled with its SwiftUI content. The station glyph shows four charge segments independent of charge direction. Estimated duration appears in the dashboard and menu without signs. Build metadata includes Git commit count, revision and UTC date.

## Notifications

AppModel feeds readings and interruptions into TelegramNotifications. GridEventDetector confirms transitions after at least two consecutive samples spanning the configured delay (15 seconds default). Missing readings and gaps reset candidates, never count as zero. Initial baseline is silent. Duration is unknown if monitoring began during the outage or was interrupted.

TelegramMessageFormatter escapes dynamic HTML text. TelegramAPI uses an ephemeral HTTPS session and rejects redirects. The token is in Keychain; config, confirmed state and bounded FIFO (100 events) persist under telegramNotificationState.v1 in UserDefaults. Transient errors retry with backoff; permanent errors need correction. Ambiguous network failures may duplicate delivery. No inbound command polling is required.

Saved connection metadata is separate from edits. Test a new destination before saving. Cancel preserves the active connection. Switching destination discards its old queue and resets the baseline.

## Release checks

Run swift test and UNIVERSAL=1 ./scripts/build-app.sh on macOS. Verify About and both binary architectures. Check history, Keychain access, AC input loss/restoration, BLE gaps, popover resizing, chart recovery and destination editing/cancellation. Publish the ZIP against the tested main commit.

AC70P restoration and formatted Telegram delivery have been exercised on the user's Mac. Final connection editing, reverse transition and Intel execution still require verification.
