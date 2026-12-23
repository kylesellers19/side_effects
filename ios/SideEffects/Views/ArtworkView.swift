import ImageIO
import SwiftUI

/// Album artwork, or a quiet colored tile when there is none.
struct ArtworkView: View {
    let artwork: String?
    /// Decides the tile's color, so that an album or song always looks the same.
    let seed: String
    var cornerRadius = 6.0
    var pixels = 200

    @Environment(LibraryStore.self) private var store
    @State private var image: UIImage?

    var body: some View {
        // The square comes first so that a wide picture is cropped instead of stretching the layout.
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    tile
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius))
            .overlay { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.primary.opacity(0.08)) }
            .accessibilityHidden(true)
            .task(id: artwork) {
                guard let artwork else { return image = nil }
                image = await ArtworkCache.shared.image(store.storage.artworkFile(artwork), pixels: pixels)
            }
    }

    private var tile: some View {
        let hue = Double(seed.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value } % 360) / 360
        return GeometryReader { space in
            LinearGradient(
                colors: [Color(hue: hue, saturation: 0.35, brightness: 0.62), Color(hue: hue, saturation: 0.5, brightness: 0.38)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note")
                .font(.system(size: space.size.width * 0.38, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Loads reduced pictures away from the main thread and keeps recent ones.
private final class ArtworkCache: Sendable {
    static let shared = ArtworkCache()
    private nonisolated(unsafe) let images = NSCache<NSString, UIImage>()

    private init() { images.countLimit = 300 }

    func image(_ file: URL, pixels: Int) async -> UIImage? {
        let key = "\(file.lastPathComponent)-\(pixels)" as NSString
        if let image = images.object(forKey: key) { return image }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { return nil }
        let image = UIImage(cgImage: picture)
        images.setObject(image, forKey: key)
        return image
    }
}
