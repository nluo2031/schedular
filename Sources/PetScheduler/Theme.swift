import SwiftUI

/// App-wide color themes (cozy pixel family + plain macOS). Picked in Appearance, stored in
/// UserDefaults, read with @AppStorage so every view updates at once.
enum AppTheme: String, CaseIterable, Identifiable {
    case cozy, meadow, sakura, night, plain

    static let storageKey = "app.theme"
    var id: String { rawValue }

    var name: String {
        switch self {
        case .cozy: "Cozy"
        case .meadow: "Meadow"
        case .sakura: "Sakura"
        case .night: "Night"
        case .plain: "Plain"
        }
    }

    /// nil = follow the system (Plain).
    var colorScheme: ColorScheme? {
        switch self {
        case .night: .dark
        case .plain: nil
        default: .light
        }
    }

    /// Window background (plain: none, the system draws it).
    var background: Color? {
        switch self {
        case .cozy: Color(hex: 0xEBD9BC)
        case .meadow: Color(hex: 0xDCE8C8)
        case .sakura: Color(hex: 0xF6DDE3)
        case .night: Color(hex: 0x2A2438)
        case .plain: nil
        }
    }

    /// Cards and tiles sitting on the background.
    var card: Color {
        switch self {
        case .cozy: Color(hex: 0xFFF6E6)
        case .meadow: Color(hex: 0xF5F9EC)
        case .sakura: Color(hex: 0xFFF3F5)
        case .night: Color(hex: 0x3A3350)
        case .plain: Color(nsColor: .controlBackgroundColor)
        }
    }

    /// Main text and outlines.
    var ink: Color {
        switch self {
        case .cozy: Color(hex: 0x4A3426)
        case .meadow: Color(hex: 0x2F4A2A)
        case .sakura: Color(hex: 0x5A2E3B)
        case .night: Color(hex: 0xF1E6D2)
        case .plain: Color.primary
        }
    }

    var accent: Color {
        switch self {
        case .cozy: Color(hex: 0x6E9B5A)
        case .meadow: Color(hex: 0x4F8A3C)
        case .sakura: Color(hex: 0xC2557A)
        case .night: Color(hex: 0xE9C46A)
        case .plain: Color.accentColor
        }
    }

    /// The pet room's wall and floor.
    var wall: Color {
        switch self {
        case .cozy, .plain: Color(hex: 0xF6E3C4)
        case .meadow: Color(hex: 0xE9F1DA)
        case .sakura: Color(hex: 0xFBE8EC)
        case .night: Color(hex: 0x4A4163)
        }
    }
    var floor: Color {
        switch self {
        case .cozy, .plain: Color(hex: 0xC99A6B)
        case .meadow: Color(hex: 0xA9B784)
        case .sakura: Color(hex: 0xD9A9A0)
        case .night: Color(hex: 0x6B5642)
        }
    }

    /// Night theme keeps the room's window dark all day.
    var alwaysNightRoom: Bool { self == .night }
}

extension View {
    /// Applies the theme to a whole panel/window: background with a faint pixel-dot texture,
    /// text color, accent, and light/dark mode so stock controls stay readable on it.
    func themed(_ theme: AppTheme) -> some View {
        self
            .foregroundStyle(theme.ink)
            .tint(theme.accent)
            .background {
                if let bg = theme.background {
                    ZStack {
                        bg
                        Canvas { ctx, size in
                            // A 2pt dot every 10pt: reads as paper/cloth texture, not as a pattern.
                            let dot = theme.ink.opacity(0.06)
                            var y: CGFloat = 4
                            var row = 0
                            while y < size.height {
                                var x: CGFloat = row.isMultiple(of: 2) ? 4 : 9
                                while x < size.width {
                                    ctx.fill(Path(CGRect(x: x, y: y, width: 2, height: 2)), with: .color(dot))
                                    x += 10
                                }
                                y += 10; row += 1
                            }
                        }
                    }
                    .ignoresSafeArea()
                }
            }
            .preferredColorScheme(theme.colorScheme)
    }
}

/// Settings: theme, whether to show the pet, which pet.
struct AppearanceSection: View {
    @Environment(DesktopPetController.self) private var pet
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.cozy.rawValue
    @AppStorage(PetPrefs.showInApp) private var showPetInApp = true

    var body: some View {
        let current = AppTheme(rawValue: themeRaw) ?? .cozy
        DisclosureGroup("Appearance") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Theme").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(AppTheme.allCases) { t in
                        Button { themeRaw = t.rawValue } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 5).fill(t.background ?? Color(nsColor: .windowBackgroundColor))
                                    RoundedRectangle(cornerRadius: 3).fill(t.card).padding(6)
                                    Circle().fill(t.accent).frame(width: 8, height: 8)
                                }
                                .frame(height: 34)
                                .overlay(RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(t == current ? current.ink : Color.secondary.opacity(0.35),
                                                  lineWidth: t == current ? 2 : 1))
                                Text(t.name).font(.caption2.weight(t == current ? .semibold : .regular))
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(t.name) theme")
                        .accessibilityAddTraits(t == current ? .isSelected : [])
                    }
                }

                Toggle("Show pet in the app", isOn: $showPetInApp)
                Toggle("Show pet on the desktop", isOn: Binding(get: { pet.isShown }, set: { pet.setShown($0) }))

                if showPetInApp || pet.isShown {
                    PetPickerSection()
                }
            }
            .padding(.top, 4)
        }
        .font(.callout)
    }
}

enum PetPrefs {
    /// false = no pet room / name / speech bubble in the panel and window.
    static let showInApp = "pet.showInApp"
}
