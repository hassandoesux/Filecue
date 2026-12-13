import AppKit
import FileCueCore
import QuickLookThumbnailing
import SwiftUI

/// The back of a folder: a body with a tab on the top left.
struct FolderBackShape: Shape {
    func path(in rect: CGRect) -> Path {
        let tabHeight = rect.height * 0.12
        let tabWidth = rect.width * 0.42
        let radius = rect.width * 0.06
        var path = Path()
        path.addRoundedRect(
            in: CGRect(x: rect.minX, y: rect.minY + tabHeight, width: rect.width, height: rect.height - tabHeight),
            cornerSize: CGSize(width: radius, height: radius))
        path.addRoundedRect(
            in: CGRect(x: rect.minX, y: rect.minY, width: tabWidth, height: tabHeight * 2.2),
            cornerSize: CGSize(width: radius * 0.8, height: radius * 0.8))
        return path
    }
}

private struct AnimatesFoldersKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Off when the person turns off folder animations in Settings.
    var animatesFolders: Bool {
        get { self[AnimatesFoldersKey.self] }
        set { self[AnimatesFoldersKey.self] = newValue }
    }
}

/// A folder drawn in the Paper & Sky style. When open, the front tips forward
/// and the papers inside rise, like the hover state in the design.
struct FolderArt: View {
    var color: FolderColor
    var isOpen = false
    var showsPapers = true

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animatesFolders) private var animatesFolders
    private var reduceMotion: Bool { systemReduceMotion || !animatesFolders }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let open = isOpen && !reduceMotion
            ZStack(alignment: .bottom) {
                FolderBackShape().fill(color.back)
                if showsPapers {
                    RoundedRectangle(cornerRadius: w * 0.03)
                        .fill(Color(white: 0.96))
                        .frame(width: w * 0.8, height: h * 0.66)
                        .rotationEffect(.degrees(open ? -5 : -1.5))
                        .offset(x: open ? -w * 0.03 : 0, y: open ? -h * 0.2 : -h * 0.1)
                    RoundedRectangle(cornerRadius: w * 0.03)
                        .fill(Color.white)
                        .frame(width: w * 0.78, height: h * 0.62)
                        .rotationEffect(.degrees(open ? 4 : 1))
                        .offset(x: open ? w * 0.03 : 0, y: open ? -h * 0.14 : -h * 0.08)
                }
                RoundedRectangle(cornerRadius: w * 0.06)
                    .fill(color.front)
                    .frame(width: w, height: h * 0.74)
                    .rotation3DEffect(
                        .degrees(open ? -26 : 0), axis: (x: 1, y: 0, z: 0),
                        anchor: .bottom, perspective: 0.5)
                    .shadow(color: .black.opacity(open ? 0.08 : 0), radius: 3, y: -1)
            }
            .frame(width: w, height: h)
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.62), value: open)
        }
        .aspectRatio(1.25, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Small folder for sidebar rows and cards.
struct MiniFolder: View {
    var color: FolderColor
    var size: CGFloat = 16

    var body: some View {
        FolderArt(color: color, showsPapers: false)
            .frame(width: size, height: size * 0.8)
    }
}

// MARK: - Thumbnails

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    init() {
        cache.countLimit = 600
    }

    func image(for url: URL, side: CGFloat) async -> NSImage? {
        let key = "\(url.path)#\(Int(side))" as NSString
        if let image = cache.object(forKey: key) { return image }
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: side, height: side),
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else {
            return nil
        }
        let image = representation.nsImage
        cache.setObject(image, forKey: key)
        return image
    }
}

/// A Quick Look thumbnail, or the Finder icon while it loads or if there isn't one.
/// With `fill`, the picture covers the frame (cropped), as on Home's cards.
struct FileThumbnail: View {
    let url: URL
    var side: CGFloat
    var height: CGFloat?
    var framed = true
    var fill = false
    var cornerRadius: CGFloat = 4

    @State private var image: NSImage?

    var body: some View {
        let h = height ?? side
        Group {
            if let image {
                if fill {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: side, height: h)
                        .clipped()
                } else {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: framed ? cornerRadius : 0))
                        .shadow(color: .black.opacity(framed ? 0.12 : 0), radius: 2, y: 1)
                }
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(min(side, h) * 0.12)
            }
        }
        .frame(width: side, height: h)
        .clipShape(RoundedRectangle(cornerRadius: fill ? cornerRadius : 0, style: .continuous))
        .task(id: url) {
            image = await ThumbnailCache.shared.image(for: url, side: max(side, h) * (fill ? 1.4 : 1))
        }
    }
}

/// An open folder with real pictures fanned out of it, for the preview card.
struct FolderPeek: View {
    let color: FolderColor
    let images: [URL]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let angles: [Double] = [-11, 0, 11]
            let shifts: [CGFloat] = [-0.24, 0, 0.24]
            ZStack(alignment: .bottom) {
                FolderBackShape().fill(color.back)
                    .frame(width: w * 0.86, height: h * 0.62)
                    .offset(y: -h * 0.06)
                ForEach(Array(images.prefix(3).enumerated()), id: \.offset) { index, url in
                    let slot = images.count == 1 ? 1 : images.count == 2 ? [0, 2][index] : index
                    FileThumbnail(url: url, side: w * 0.34, height: h * 0.62, fill: true, cornerRadius: 8)
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                        .rotationEffect(.degrees(angles[slot]), anchor: .bottom)
                        .offset(x: w * shifts[slot], y: -h * 0.22)
                }
                RoundedRectangle(cornerRadius: w * 0.05, style: .continuous)
                    .fill(color.front)
                    .frame(width: w * 0.9, height: h * 0.4)
                    .rotation3DEffect(.degrees(-14), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
                    .shadow(color: .black.opacity(0.06), radius: 4, y: -2)
            }
            .frame(width: w, height: h, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// The Finder icon for a file, at list-row size.
struct FileIcon: View {
    let url: URL
    var isFolder: Bool
    var color: FolderColor = .mist
    var size: CGFloat = 16

    var body: some View {
        if isFolder {
            MiniFolder(color: color, size: size)
                .frame(width: size, height: size)
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: size, height: size)
        }
    }
}
