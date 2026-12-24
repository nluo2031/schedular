import AppKit
import SwiftUI
import Observation
import PetCore

/// Owns the floating desktop-pet window and remembers whether it's shown and where it sits.
/// (UI prefs, not app data, so they live in UserDefaults rather than data.json.)
@Observable
@MainActor
final class DesktopPetController: NSObject, NSWindowDelegate {
    private enum Keys {
        static let shown = "desktopPet.shown"
        static let originX = "desktopPet.originX"
        static let originY = "desktopPet.originY"
        /// true once the origin was saved for the bigger, bubble-sized window.
        static let bubbleLayout = "desktopPet.bubbleLayout"
    }
    /// Whole window: speech bubble on top, the 120×120 face area below it.
    static let size = CGSize(width: 240, height: 190)
    static let faceSize = CGSize(width: 120, height: 120)

    private(set) var isShown: Bool
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private let store: Store
    @ObservationIgnored private let ticker: Ticker

    init(store: Store, ticker: Ticker) {
        self.store = store
        self.ticker = ticker
        // object(forKey:) distinguishes "never set" (nil -> default true) from "set to false".
        isShown = UserDefaults.standard.object(forKey: Keys.shown) as? Bool ?? true
        super.init()
    }

    /// Called once at launch.
    func restore() {
        if isShown { show() }
    }

    func setShown(_ shown: Bool) {
        isShown = shown
        UserDefaults.standard.set(shown, forKey: Keys.shown)
        shown ? show() : panel?.orderOut(nil)
    }

    private func show() {
        let p = panel ?? makePanel()
        panel = p
        // orderFrontRegardless shows the window without activating our app, so it doesn't
        // steal focus from whatever you're typing in.
        p.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(
            contentRect: NSRect(origin: initialOrigin(), size: Self.size),
            // .borderless: no title bar or frame. .nonactivatingPanel: clicking it doesn't make
            // our app active (only valid on NSPanel, which is why this isn't a plain NSWindow).
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        // Transparent window: only the SwiftUI content's pixels are visible.
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        // Widget-style: sit on the desktop, just above the desktop icons and BELOW every
        // normal window. You see it when you look at your desktop, like a macOS widget,
        // but unlike a real WidgetKit widget it can still animate.
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        p.collectionBehavior = [
            .canJoinAllSpaces,                    // visible on every Space/desktop
            .stationary,                          // stays put during Mission Control / Exposé
            .ignoresCycle,                        // skipped by Cmd-` window cycling
        ]
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false               // panels hide when app deactivates by default
        p.isReleasedWhenClosed = false
        p.delegate = self

        let host = PetHostingView(rootView: DesktopPetView(store: store, ticker: ticker))
        // By default NSHostingView resizes its window to fit the SwiftUI content; we want a
        // fixed-size window instead (the bubble's text length shouldn't move the pet).
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: Self.size)
        // NSView.menu is AppKit's built-in right-click menu.
        let menu = NSMenu()
        let hide = NSMenuItem(title: "Hide pet", action: #selector(hideFromMenu), keyEquivalent: "")
        hide.target = self
        // "Change pet ▸ Pip the cat / Dabble the duck / Squeak the mouse"
        let pets = NSMenu()
        for s in PetSpecies.allCases {
            let item = NSMenuItem(title: "\(s.name) the \(s.rawValue)", action: #selector(choosePet(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = s.rawValue
            pets.addItem(item)
        }
        let change = NSMenuItem(title: "Change pet", action: nil, keyEquivalent: "")
        change.submenu = pets
        menu.addItem(change)
        menu.addItem(.separator())
        menu.addItem(hide)
        host.menu = menu
        p.contentView = host
        return p
    }

    @objc private func hideFromMenu() { setShown(false) }

    @objc private func choosePet(_ sender: NSMenuItem) {
        // The views read this key with @AppStorage, so they redraw on their own.
        if let raw = sender.representedObject as? String {
            UserDefaults.standard.set(raw, forKey: PetSpecies.storageKey)
        }
    }

    /// Saved position if it's still on some screen, else bottom-right of the main screen.
    private func initialOrigin() -> NSPoint {
        let d = UserDefaults.standard
        if d.object(forKey: Keys.originX) != nil {
            var saved = NSPoint(x: d.double(forKey: Keys.originX), y: d.double(forKey: Keys.originY))
            // Positions saved before the bubble existed belong to a 120-wide window. The face is
            // now centered in a wider one, so shift left to keep the face where you left it.
            // (Origin is the bottom-left corner and the face sits at the bottom, so y is fine.)
            if !d.bool(forKey: Keys.bubbleLayout) {
                saved.x -= (Self.size.width - Self.faceSize.width) / 2
                // Save right away so the shift happens only once, even if it's never dragged.
                d.set(Double(saved.x), forKey: Keys.originX)
                d.set(true, forKey: Keys.bubbleLayout)
            }
            let rect = NSRect(origin: saved, size: Self.size)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) {
                return saved
            }
        }
        // AppKit coordinates: origin is bottom-left, y grows upward.
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: vf.maxX - Self.size.width - 24, y: vf.minY + 24)
    }

    // MARK: NSWindowDelegate

    func windowDidMove(_ notification: Notification) {
        guard let origin = panel?.frame.origin else { return }
        UserDefaults.standard.set(Double(origin.x), forKey: Keys.originX)
        UserDefaults.standard.set(Double(origin.y), forKey: Keys.originY)
        UserDefaults.standard.set(true, forKey: Keys.bubbleLayout)
    }
}

/// NSHostingView normally swallows mouse-downs for SwiftUI gesture handling, which defeats
/// isMovableByWindowBackground. Handing the event to performDrag makes the whole pet a drag
/// handle, and also means a plain click does nothing.
private final class PetHostingView<Content: View>: NSHostingView<Content> {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
    // Respond to the first click even though our app isn't active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - The pet itself

struct DesktopPetView: View {
    let store: Store
    let ticker: Ticker

    @State private var bob = false
    @AppStorage(PetSpecies.storageKey) private var speciesRaw = PetSpecies.cat.rawValue

    var body: some View {
        let now = max(ticker.now, Date())
        let mood = store.petMood(now: now)
        let line = store.petLine(mood: mood, now: now)

        VStack(spacing: 0) {
            // Bubble area: fills the space above the face, bubble sits at its bottom so the
            // tail points at the pet whatever the text length.
            SpeechBubble(text: line)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.horizontal, 8)
                .animation(.easeInOut(duration: 0.3), value: line)

            ZStack {
                PixelPetView(species: PetSpecies(rawValue: speciesRaw) ?? .cat, mood: mood, pixel: 6)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                    .offset(y: bob ? -4 : 4)

                if mood == .tired || mood == .exhausted {
                    SleepyZs()
                        .offset(x: 34, y: -36)
                }
                if mood == .hungry {
                    ThoughtBubble(content: "🍔")
                        .offset(x: 34, y: -38)
                }
            }
            .frame(width: DesktopPetController.faceSize.width, height: DesktopPetController.faceSize.height)
        }
        .frame(width: DesktopPetController.size.width, height: DesktopPetController.size.height)
        .onAppear {
            // An implicit repeating animation: flipping `bob` once starts an endless
            // ease-in-out back-and-forth between the two offsets.
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                bob = true
            }
        }
    }
}

/// A rounded speech bubble with a little tail pointing down at the pet. Light background and
/// dark text regardless of system appearance, so it reads on any wallpaper.
private struct SpeechBubble: View {
    let text: String

    var body: some View {
        VStack(spacing: 0) {
            Text(text)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Color.black.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.93)))
                // Re-creating the Text when the line changes lets the animation cross-fade it.
                .id(text)
                .transition(.opacity)
            BubbleTail()
                .fill(.white.opacity(0.93))
                .frame(width: 14, height: 8)
        }
        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
    }
}

private struct BubbleTail: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Three z's that drift up and fade, staggered.
private struct SleepyZs: View {
    @State private var floating = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Text("z")
                    .font(.system(size: 12 + CGFloat(i) * 3, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .offset(x: floating ? 10 : 0, y: floating ? -22 : 0)
                    .opacity(floating ? 0 : 1)
                    .animation(.easeOut(duration: 2.4)
                                .repeatForever(autoreverses: false)
                                .delay(Double(i) * 0.8),
                               value: floating)
            }
        }
        .onAppear { floating = true }
    }
}

private struct ThoughtBubble: View {
    let content: String
    @State private var pulse = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Text(content)
                .font(.system(size: 18))
                .padding(6)
                .background(Circle().fill(.white.opacity(0.9)))
            // The little trailing circles of a thought bubble.
            Circle().fill(.white.opacity(0.9)).frame(width: 7, height: 7).offset(x: -4, y: 6)
            Circle().fill(.white.opacity(0.9)).frame(width: 4, height: 4).offset(x: -9, y: 12)
        }
        .scaleEffect(pulse ? 1.05 : 0.95)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}
