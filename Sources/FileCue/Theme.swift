import AppKit
import FileCueCore
import SwiftUI

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(nsColor: NSColor(hex: hex))
    }

    /// A colour that follows the window's light or dark appearance.
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
    }
}

/// Paper & Sky tokens. Each colour has one job (see DESIGN.md).
enum Palette {
    static let paper = Color.adaptive(0xF5F3EF, 0x1C1B19)
    static let surface = Color.adaptive(0xFFFFFF, 0x252421)
    static let surface2 = Color.adaptive(0xEEEBE5, 0x2F2D2A)
    /// Selected rows and tiles.
    static let mist = Color.adaptive(0xDDE2F8, 0x2C3456)
    static let ink = Color.adaptive(0x1E1C1A, 0xEDEAE5)
    static let inkMuted = Color.adaptive(0x66615B, 0xA6A098)
    /// The one action colour: links, selection, focus.
    static let link = Color.adaptive(0x3D4FC2, 0x9DA9F2)
    static let line = Color.adaptive(0xE3DFD8, 0x35322E)
    static let lineStrong = Color.adaptive(0x8E877E, 0x6F695F)
    /// "This stayed on your Mac", and nothing else.
    static let privateInk = Color.adaptive(0x2C6B4A, 0x8FD1A6)
    static let privateSoft = Color.adaptive(0xDCEEDF, 0x1E3828)
    /// A problem the person must act on. Always with words and an icon.
    static let problem = Color.adaptive(0xB04A12, 0xF2925C)

    /// The Ask Cue gradient.
    static let cue = LinearGradient(
        colors: [Color(hex: 0x4B55D9), Color(hex: 0x6252D3), Color(hex: 0x5A4FC9)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension FolderColor {
    var back: Color {
        switch self {
        case .mist: return .adaptive(0xC3CBEF, 0x47528A)
        case .butter: return .adaptive(0xE5D38F, 0x8C7B3B)
        case .blush: return .adaptive(0xE5BFCD, 0x8C5D6E)
        case .mint: return .adaptive(0xB7D8BD, 0x4F7D59)
        case .stone: return .adaptive(0xD6D2CB, 0x6C675F)
        }
    }

    var front: Color {
        switch self {
        case .mist: return .adaptive(0xDDE2F8, 0x5E6AA6)
        case .butter: return .adaptive(0xF3E7B3, 0xA89657)
        case .blush: return .adaptive(0xF2D8E1, 0xA87A8B)
        case .mint: return .adaptive(0xD5EAD8, 0x6A9C74)
        case .stone: return .adaptive(0xE7E3DC, 0x88827A)
        }
    }
}

/// The Ask Cue button's fill: the blue-violet gradient with a soft glow in the middle.
struct CueGradientFill: View {
    var body: some View {
        ZStack {
            Palette.cue
            RadialGradient(
                colors: [Color(red: 196 / 255, green: 107 / 255, blue: 214 / 255).opacity(0.35), .clear],
                center: UnitPoint(x: 0.5, y: 0.6), startRadius: 0, endRadius: 46)
            LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .top, endPoint: .center)
        }
    }
}
