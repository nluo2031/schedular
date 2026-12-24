import AppKit
import SwiftUI
import PetCore

// Pixel-art pets (cozy pixel look). Each pet is a 16×14 grid of palette letters; the face
// (eyes, mouth, cheeks) is drawn on top per mood, so every species gets every mood for free.

enum PetSpecies: String, CaseIterable, Identifiable {
    case cat, duck, mouse

    /// UserDefaults key, read with @AppStorage so every view updates when it changes.
    static let storageKey = "pet.species"

    var id: String { rawValue }
    var name: String {
        switch self {
        case .cat: "Pip"
        case .duck: "Dabble"
        case .mouse: "Squeak"
        }
    }
    var kind: String { rawValue.capitalized }
}

/// The cozy palette shared by the pets and the room.
enum Cozy {
    static let ink = Color(hex: 0x4A3426)
    static let eye = Color(hex: 0x2B1E15)
    static let cheek = Color(hex: 0xE57B6A)
    static let drool = Color(hex: 0x8FC3D9)
    static let paper = Color(hex: 0xFFF6E6)
    static let wall = Color(hex: 0xF6E3C4)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

struct PixelSprite {
    let rows: [String]
    let palette: [Character: Color]
    /// Top pixel of the left and right eye (eyes are 1×2).
    let eyes: [(x: Int, y: Int)]
    let cheeks: [(x: Int, y: Int)]
    /// Left pixel of the mouth; drawn only when `alwaysMouth` or the mood needs it.
    let mouth: (x: Int, y: Int, width: Int)
    let alwaysMouth: Bool

    var width: Int { rows.first?.count ?? 0 }
    var height: Int { rows.count }

    static func of(_ species: PetSpecies) -> PixelSprite {
        switch species {
        case .cat: cat
        case .duck: duck
        case .mouse: mouse
        }
    }

    // o outline · b body · l light (muzzle/belly) · p pink · s stripe · y beak/feet
    static let cat = PixelSprite(rows: [
        "..oo........oo..",
        ".obpo......opbo.",
        ".obbbooooooobbbo",
        "obbbbbbssbbbbbbo",
        "obbbbbbbbbbbbbbo",
        "obbbbbbbbbbbbbbo",
        "osbbbbbbbbbbbbso",
        "obbbbblpplbbbbbo",
        "obbbbllllllbbbbo",
        ".obbbllllllbbbo.",
        ".oobbbbbbbbbboo.",
        "..obbbbbbbbbbo..",
        "..oooooooooooo..",
    ], palette: ["o": Cozy.ink, "b": Color(hex: 0xF2A65A), "l": Color(hex: 0xFBE3C4),
                 "p": Color(hex: 0xE88C7D), "s": Color(hex: 0xD98A3E)],
       eyes: [(4, 5), (11, 5)], cheeks: [(2, 7), (13, 7)], mouth: (7, 9, 2), alwaysMouth: true)

    static let duck = PixelSprite(rows: [
        "......oooo......",
        ".....obbbbo.....",
        "....obbbbbbo....",
        "...obbbbbbbbo...",
        "...obbbbbbbbo...",
        "...obbbbbbbbo...",
        "...obyyyyyybo...",
        "...oyyyyyyyyo...",
        "..obbbyyyybbbo..",
        ".obbbbbbbbbbbbo.",
        "obbbllllllllbbbo",
        "obbllllllllllbbo",
        ".obbbbbbbbbbbbo.",
        "...oyyo..oyyo...",
    ], palette: ["o": Cozy.ink, "b": Color(hex: 0xFFD45C), "l": Color(hex: 0xFFF0B3),
                 "y": Color(hex: 0xF28C38)],
       eyes: [(5, 4), (10, 4)], cheeks: [(4, 6), (11, 6)], mouth: (6, 7, 4), alwaysMouth: false)

    static let mouse = PixelSprite(rows: [
        ".oooo......oooo.",
        "obppbo....obppbo",
        "obppbbbbbbbbppbo",
        ".obbbbbbbbbbbbo.",
        ".obbbbbbbbbbbbo.",
        ".obbbbbbbbbbbbo.",
        ".obbbbbbbbbbbbo.",
        ".obbbbbppbbbbbo.",
        "..obbbllllbbbo..",
        "...obbbbbbbbo...",
        "..obbbbbbbbbbo..",
        "..obllllllllbo..",
        "..obbbbbbbbbbooo",
        "...oooooooooo..o",
    ], palette: ["o": Cozy.ink, "b": Color(hex: 0xB8B2AC), "l": Color(hex: 0xEDE6DC),
                 "p": Color(hex: 0xF2A0A8)],
       eyes: [(5, 5), (10, 5)], cheeks: [(3, 7), (12, 7)], mouth: (7, 8, 2), alwaysMouth: true)

    /// Draws the pet with its top-left at `origin`, `pixel` points per sprite pixel.
    func draw(in ctx: GraphicsContext, origin: CGPoint, pixel p: CGFloat, mood: PetMood, blink: Bool) {
        func dot(_ x: Int, _ y: Int, _ c: Color, w: Int = 1, h: Int = 1) {
            ctx.fill(Path(CGRect(x: origin.x + CGFloat(x) * p, y: origin.y + CGFloat(y) * p,
                                 width: CGFloat(w) * p, height: CGFloat(h) * p)), with: .color(c))
        }
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                if let c = palette[ch] { dot(x, y, c) }
            }
        }

        let sleepy = mood == .tired || mood == .exhausted
        for (i, e) in eyes.enumerated() {
            if sleepy {
                // A droopy line, stretched outward so the two eyes stay symmetric.
                dot(i == 0 ? e.x - 1 : e.x, e.y + 1, Cozy.eye, w: 2)
            } else if blink {
                dot(e.x, e.y + 1, Cozy.eye)
            } else {
                dot(e.x, e.y, Cozy.eye, h: 2)
            }
        }
        if mood == .fine {
            for c in cheeks { dot(c.x, c.y, Cozy.cheek) }
        }
        switch mood {
        case .hungry:
            dot(mouth.x, mouth.y, Cozy.eye, w: mouth.width, h: 1)
            dot(mouth.x + mouth.width - 1, mouth.y + 1, Cozy.drool)
        case .exhausted:
            if alwaysMouth { dot(mouth.x, mouth.y, Cozy.eye.opacity(0.5), w: mouth.width) }
        default:
            if alwaysMouth { dot(mouth.x, mouth.y, Cozy.eye, w: mouth.width) }
        }
    }
}

/// When to blink and bob, from the clock, so every view showing the pet stays in step.
/// Everything moves on one slow 0.4s tick (pixel art moves in steps anyway): a smooth
/// SwiftUI animation would redraw at 60fps forever, which cost ~10% CPU at idle.
enum PetClock {
    static let tick: TimeInterval = 0.4
    private static func n(_ t: Date) -> Int { Int(t.timeIntervalSinceReferenceDate / tick) }
    /// One tick with eyes shut every 11 ticks (~4.4s).
    static func blink(_ t: Date) -> Bool { n(t) % 11 == 0 }
    /// Up for two ticks, down for two.
    static func bobUp(_ t: Date) -> Bool { (n(t) / 2) % 2 == 0 }
}

/// Just the pet, sized to `pixel` points per sprite pixel. Blinks; bobbing is the caller's.
struct PixelPetView: View {
    let species: PetSpecies
    let mood: PetMood
    var pixel: CGFloat = 4
    var animated = true
    /// Hop one sprite pixel up and down (desktop pet).
    var bobs = false

    var body: some View {
        let sprite = PixelSprite.of(species)
        TimelineView(.periodic(from: .now, by: animated ? PetClock.tick : 3600)) { tl in
            Canvas { ctx, _ in
                let up = bobs && animated && mood != .exhausted && PetClock.bobUp(tl.date)
                sprite.draw(in: ctx, origin: CGPoint(x: 0, y: up ? 0 : pixel), pixel: pixel, mood: mood,
                            blink: animated && PetClock.blink(tl.date))
            }
        }
        .frame(width: CGFloat(sprite.width) * pixel, height: CGFloat(sprite.height + (bobs ? 1 : 0)) * pixel)
        .accessibilityElement()
        .accessibilityLabel("\(species.name) the \(species.rawValue), \(Fmt.moodName(mood).lowercased())")
    }
}

/// The pet's little room: window (day or night), plant, desk, floor, with the pet in the middle.
struct PetRoomView: View {
    let species: PetSpecies
    let mood: PetMood
    var height: CGFloat = 120
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.cozy.rawValue

    private let p: CGFloat = 4

    var body: some View {
        // The room only changes at day/night, so it redraws once a minute; the pet on top
        // blinks on its own and bobs via Core Animation.
        TimelineView(.periodic(from: .now, by: 60)) { tl in
            Canvas { ctx, size in
                draw(ctx, size: size, now: tl.date)
            }
        }
        .frame(height: height)
        .overlay(alignment: .topLeading) {
            GeometryReader { geo in
                let spot = petSpot(in: geo.size)
                Bobbing(amplitude: 3, active: mood != .exhausted) {
                    PixelPetView(species: species, mood: mood, pixel: p)
                }
                .frame(width: spot.width, height: spot.height)
                .offset(x: spot.minX, y: spot.minY)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(species.name) the \(species.rawValue) in its room, \(Fmt.moodName(mood).lowercased())")
    }

    private func draw(_ ctx: GraphicsContext, size: CGSize, now: Date) {
        let cols = Int(size.width / p), rows = Int(size.height / p)
        let x0 = (size.width - CGFloat(cols) * p) / 2
        func r(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Color) {
            ctx.fill(Path(CGRect(x: x0 + CGFloat(x) * p, y: CGFloat(y) * p,
                                 width: CGFloat(w) * p, height: CGFloat(h) * p)), with: .color(c))
        }
        let hour = Calendar.current.component(.hour, from: now)
        let theme = AppTheme(rawValue: themeRaw) ?? .cozy
        let night = theme.alwaysNightRoom || hour >= 19 || hour < 7
        let floorY = rows - 6

        // Wall and floor.
        r(0, 0, cols, rows, theme.wall)
        if night && !theme.alwaysNightRoom { r(0, 0, cols, rows, Color.black.opacity(0.08)) }
        r(0, floorY, cols, rows - floorY, theme.floor)
        r(0, floorY, cols, 1, Color(hex: 0xA97B50))
        r(0, floorY + 3, cols, 1, Color(hex: 0xB88A5C))

        // Window.
        r(4, 3, 18, 15, Cozy.ink)
        if night {
            r(5, 4, 16, 13, Color(hex: 0x2E3557))
            r(16, 6, 3, 3, Color(hex: 0xF5E6A8))
            r(7, 6, 1, 1, Color(hex: 0xF5E6A8)); r(10, 12, 1, 1, Color(hex: 0xF5E6A8)); r(18, 13, 1, 1, .white)
        } else {
            r(5, 4, 16, 13, Color(hex: 0x8FC3D9))
            r(5, 12, 16, 5, Color(hex: 0xB4D8A6))
            r(16, 5, 3, 3, Color(hex: 0xFFE08A))
            r(7, 7, 5, 1, .white); r(8, 6, 3, 1, .white)
        }
        r(12, 4, 1, 13, Cozy.ink)
        r(5, 10, 16, 1, Cozy.ink)

        // Plant.
        r(24, floorY - 7, 7, 1, Color(hex: 0x9C4A2E))
        r(25, floorY - 6, 5, 6, Color(hex: 0xB55D3C))
        r(27, floorY - 13, 1, 6, Color(hex: 0x5E8C4A))
        r(24, floorY - 12, 3, 2, Color(hex: 0x6E9B5A))
        r(28, floorY - 14, 3, 2, Color(hex: 0x6E9B5A))
        r(25, floorY - 16, 3, 2, Color(hex: 0x7FAE68))

        // Desk with a book and a mug, or a lamp at night.
        let dx = cols - 21
        r(dx, floorY - 9, 18, 2, Color(hex: 0x7A5236))
        r(dx + 1, floorY - 7, 2, 7, Color(hex: 0x7A5236))
        r(dx + 15, floorY - 7, 2, 7, Color(hex: 0x7A5236))
        r(dx + 2, floorY - 14, 6, 5, Color(hex: 0xE9C46A))
        r(dx + 3, floorY - 13, 4, 1, Cozy.ink)
        if night {
            ctx.fill(Path(ellipseIn: CGRect(x: x0 + CGFloat(dx + 6) * p, y: CGFloat(floorY - 22) * p,
                                            width: 14 * p, height: 12 * p)),
                     with: .color(Color(hex: 0xFFE08A, opacity: 0.35)))
            r(dx + 12, floorY - 15, 1, 6, Cozy.ink)
            r(dx + 10, floorY - 18, 5, 3, Color(hex: 0xE9A23B))
        } else {
            r(dx + 11, floorY - 13, 4, 4, Color(hex: 0xC8553D))
            r(dx + 15, floorY - 12, 1, 2, Color(hex: 0xC8553D))
            r(dx + 12, floorY - 15, 1, 1, Cozy.paper); r(dx + 13, floorY - 16, 1, 2, Cozy.paper)
        }

    }

    /// Where the pet stands: on the floor, a little right of center (same grid as `draw`).
    private func petSpot(in size: CGSize) -> CGRect {
        let cols = Int(size.width / p), rows = Int(size.height / p)
        let x0 = (size.width - CGFloat(cols) * p) / 2
        let sprite = PixelSprite.of(species)
        let px = (cols - sprite.width) / 2 + 2
        let py = rows - 6 + 1 - sprite.height
        return CGRect(x: x0 + CGFloat(px) * p, y: CGFloat(py) * p,
                      width: CGFloat(sprite.width) * p, height: CGFloat(sprite.height) * p)
    }
}

/// Pick one of the pets (settings).
struct PetPickerSection: View {
    @AppStorage(PetSpecies.storageKey) private var speciesRaw = PetSpecies.cat.rawValue
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.cozy.rawValue

    var body: some View {
        let theme = AppTheme(rawValue: themeRaw) ?? .cozy
        VStack(alignment: .leading, spacing: 6) {
            Text("Pet").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(PetSpecies.allCases) { s in
                    let selected = s.rawValue == speciesRaw
                    Button { speciesRaw = s.rawValue } label: {
                        VStack(spacing: 4) {
                            PixelPetView(species: s, mood: .fine, pixel: 2.5, animated: false)
                            Text(s.name).font(.caption.weight(selected ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(selected ? theme.card : Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(selected ? theme.ink : Color.secondary.opacity(0.3),
                                          lineWidth: selected ? 2 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(s.name) the \(s.rawValue)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - Smooth bob, rendered by Core Animation

/// Wraps SwiftUI content in a layer that floats up and down with a Core Animation loop. The
/// animation runs in the system's window compositor, not in our process, so it's smooth (eased,
/// 60/120fps) at ~0 CPU, unlike a SwiftUI repeatForever, which redraws the view every frame.
struct Bobbing<Content: View>: NSViewRepresentable {
    var amplitude: CGFloat = 4
    var period: Double = 1.6
    var active = true
    @ViewBuilder var content: Content

    func makeNSView(context: Context) -> BobView {
        let v = BobView(rootView: AnyView(content))
        v.configure(amplitude: amplitude, period: period, active: active)
        return v
    }

    func updateNSView(_ v: BobView, context: Context) {
        v.host.rootView = AnyView(content)
        v.configure(amplitude: amplitude, period: period, active: active)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BobView, context: Context) -> CGSize? {
        nsView.host.fittingSize
    }
}

final class BobView: NSView {
    let host: NSHostingView<AnyView>
    private var settings: (amplitude: CGFloat, period: Double, active: Bool) = (4, 1.6, true)
    private static let key = "bob"

    init(rootView: AnyView) {
        host = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func configure(amplitude: CGFloat, period: Double, active: Bool) {
        let changed = settings.amplitude != amplitude || settings.period != period || settings.active != active
        settings = (amplitude, period, active)
        if changed || layer?.animation(forKey: Self.key) == nil { restart() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restart()
    }

    private func restart() {
        guard let layer else { return }
        layer.removeAnimation(forKey: Self.key)
        guard settings.active, window != nil else { return }
        // sublayerTransform moves the hosted content without AppKit fighting us over the
        // layer's own frame/transform. Unflipped view: positive y = up, so it rises from rest.
        let a = CABasicAnimation(keyPath: "sublayerTransform.translation.y")
        a.fromValue = 0
        a.toValue = settings.amplitude
        a.duration = settings.period / 2
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(a, forKey: Self.key)
    }
}
