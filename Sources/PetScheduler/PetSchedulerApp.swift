import AppKit
import SwiftUI
import Observation
import PetCore

@main
struct PetSchedulerApp: App {
    // SwiftUI's `App` has no hook for "before launch" AppKit setup, so we bridge to a classic
    // NSApplicationDelegate. SwiftUI instantiates AppDelegate once, when the App struct is
    // created, and keeps it alive for the app's lifetime.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The normal app window: shown when you open the app from Launchpad/Spotlight/Dock.
        // Listed first so it's the scene SwiftUI opens at launch.
        Window("Pet Scheduler", id: MainWindow.id) {
            MainWindow()
                .environment(appDelegate.store)
                .environment(appDelegate.ticker)
                .environment(appDelegate.pet)
                .environment(appDelegate.calendar)
                .environment(appDelegate.notion)
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuPanel()
                // @Observable objects are passed down with .environment(obj) and read with
                // @Environment(Type.self). Views re-render only when properties they read change.
                .environment(appDelegate.store)
                .environment(appDelegate.ticker)
                .environment(appDelegate.pet)
                .environment(appDelegate.calendar)
                .environment(appDelegate.notion)
        } label: {
            MenuBarLabel(store: appDelegate.store, ticker: appDelegate.ticker,
                         appDelegate: appDelegate)
        }
        // .window = a real popover-like panel that can host arbitrary SwiftUI (text fields,
        // toggles…). The default .menu style would flatten everything into NSMenu items.
        .menuBarExtraStyle(.window)
    }
}

/// Owns the long-lived objects. Everything here runs on the main thread.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    let ticker = Ticker()
    lazy var pet = DesktopPetController(store: store, ticker: ticker)
    lazy var calendar = CalendarService(store: store)
    lazy var notion = NotionService(store: store)
    lazy var idle = IdleMonitor(store: store)

    func applicationWillFinishLaunching(_ notification: Notification) {
        // We're a bare SwiftPM executable with no Info.plist, so there's no LSUIElement key.
        // .accessory = no Dock icon and no app menu bar, but we can still show windows.
        // Doing it in *will*FinishLaunching avoids a brief Dock icon flash.
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        pet.restore()
        // Only starts reading/writing if access was granted earlier; never shows a prompt.
        calendar.start()
        notion.start()   // only if a Notion database was connected before
        idle.start()
    }

    /// SwiftUI's `openWindow` action only exists inside views, so the always-alive menu bar
    /// label hands it to us here. That lets AppKit callbacks (like reopen) open the window.
    var openMainWindow: (() -> Void)?

    /// Called when you open the app again while it's already running (Launchpad, Spotlight,
    /// Dock click). Bring the window back instead of doing nothing.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMainWindow?()
        return true
    }

    /// Closing the window shouldn't quit: the pet keeps living in the menu bar and on the desktop.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The app window: the menu bar sections in a wider two-column layout, plus Dock-icon handling.
/// While this window is open we're a regular app (Dock icon, Cmd-Tab); when it closes we go
/// back to .accessory so the menu bar pet doesn't clutter the Dock.
struct MainWindow: View {
    static let id = "main"

    var body: some View {
        MainWindowContent()
            .onAppear {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate()
            }
            .onDisappear {
                NSApp.setActivationPolicy(.accessory)
            }
    }
}

/// Publishes the current time periodically. Stats depend on time (hunger drops while you
/// sit there), but SwiftUI only re-renders on state changes — so we make time a piece of state.
@Observable
@MainActor
final class Ticker {
    private(set) var now = Date()
    @ObservationIgnored private var timer: Timer?

    init(interval: TimeInterval = 15) {
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            // Timer callbacks are typed as nonisolated; we know we scheduled it on the main
            // run loop, so assert that instead of hopping through a Task.
            MainActor.assumeIsolated { self?.now = Date() }
        }
        // .common mode keeps firing while a menu/panel is tracking the mouse
        // (the default mode pauses during event tracking).
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Call after a user action so time-dependent text updates immediately.
    func refresh() { now = Date() }
}

/// The menu bar title: pet face, plus elapsed time while a session runs.
struct MenuBarLabel: View {
    let store: Store
    let ticker: Ticker
    let appDelegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let now = max(ticker.now, Date())
        let face = Fmt.face(store.stats(now: now).mood)
        Group {
            if let s = store.activeSession {
                Text("\(face) \(Fmt.elapsed(s.minutes(now: now)))")
            } else {
                Text(face)
            }
        }
        .onAppear {
            appDelegate.openMainWindow = { openWindow(id: MainWindow.id) }
        }
    }
}
