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
enum PetClock {
    static func blink(_ t: Date) -> Bool {
        t.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4.2) < 0.18
    }
    static func bobUp(_ t: Date) -> Bool {
        Int(t.timeIntervalSinceReferenceDate / 0.8) % 2 == 0
    }
}

/// Just the pet, sized to `pixel` points per sprite pixel. Blinks; bobbing is the caller's.
struct PixelPetView: View {
    let species: PetSpecies
    let mood: PetMood
    var pixel: CGFloat = 4
    var animated = true

    var body: some View {
        let sprite = PixelSprite.of(species)
        TimelineView(.periodic(from: .now, by: animated ? 0.15 : 3600)) { tl in
            Canvas { ctx, _ in
                sprite.draw(in: ctx, origin: .zero, pixel: pixel, mood: mood,
                            blink: animated && PetClock.blink(tl.date))
            }
        }
        .frame(width: CGFloat(sprite.width) * pixel, height: CGFloat(sprite.height) * pixel)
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
        TimelineView(.periodic(from: .now, by: 0.15)) { tl in
            Canvas { ctx, size in
                draw(ctx, size: size, now: tl.date)
            }
        }
        .frame(height: height)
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

        // The pet, standing on the floor in the middle, bobbing a pixel.
        let sprite = PixelSprite.of(species)
        let bob = (mood == .exhausted || !PetClock.bobUp(now)) ? 0 : 1
        let px = (cols - sprite.width) / 2 + 2
        let py = floorY + 1 - sprite.height - bob
        sprite.draw(in: ctx, origin: CGPoint(x: x0 + CGFloat(px) * p, y: CGFloat(py) * p),
                    pixel: p, mood: mood, blink: PetClock.blink(now))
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
