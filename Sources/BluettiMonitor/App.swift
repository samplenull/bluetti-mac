// Bluetti Monitor: menu bar app for a Bluetti power station, read directly
// over Bluetooth LE. No cloud, no account.

import AppKit
import SwiftUI

@main
struct BluettiMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            MenuBarLabel().environmentObject(model)
        }
        .menuBarExtraStyle(.window)

        Window("Bluetti Dashboard", id: "dashboard") {
            DashboardView().environmentObject(model)
        }
        .defaultSize(width: 860, height: 720)

        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

// Capture metadata at launch, not when the About page is opened: a later
// rebuild may replace the bundle on disk while this process is still alive.
enum BuildInfo {
    static let current = BuildInfoSnapshot()
}

struct BuildInfoSnapshot {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    let revision = Bundle.main.object(forInfoDictionaryKey: "BluettiBuildRevision") as? String ?? "unknown"
    let date = Bundle.main.object(forInfoDictionaryKey: "BluettiBuildDate") as? String ?? "unknown"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let info = BuildInfo.current
        NSLog("[BUILD] version=%@ build=%@ revision=%@ date=%@ pid=%d path=%@",
              info.version, info.build, info.revision, info.date,
              ProcessInfo.processInfo.processIdentifier, Bundle.main.bundlePath)
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.saveHistoryNow()
        }
    }
}
