import SwiftUI
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

// MARK: - Localisation (English / German)

let isGerman: Bool = Locale.preferredLanguages.first?.lowercased().hasPrefix("de") ?? false
func L(_ en: String, _ de: String) -> String { isGerman ? de : en }

// MARK: - Paths

enum Paths {
    static let support: URL = make(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    static let caches: URL = make(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0])
    static let covers: URL = make(support.appendingPathComponent("Covers", isDirectory: true), sub: false)
    static let books: URL = make(caches.appendingPathComponent("Books", isDirectory: true), sub: false)
    static let metadataFile = support.appendingPathComponent("library-cache.json")

    private static func make(_ base: URL, sub: Bool = true) -> URL {
        let url = sub ? base.appendingPathComponent("Lesezeit", isDirectory: true) : base
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

func stableHash(_ s: String) -> String {
    let digest = SHA256.hash(data: Data(s.precomposedStringWithCanonicalMapping.utf8))
    return digest.prefix(10).map { String(format: "%02x", $0) }.joined()
}

func stableNumber(_ s: String) -> Int {
    s.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF }
}

// MARK: - Images

func loadPlatformImage(_ url: URL) -> PlatformImage? {
    #if os(macOS)
    return NSImage(contentsOf: url)
    #else
    return UIImage(contentsOfFile: url.path)
    #endif
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

/// Writes a downscaled JPEG thumbnail of the given image data.
func writeThumbnail(_ data: Data, to url: URL, maxPixel: Int = 640) -> Bool {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        kCGImageSourceCreateThumbnailWithTransform: true,
    ]
    guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
          let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
    return CGImageDestinationFinalize(dst)
}

@MainActor
final class CoverCache {
    static let shared = CoverCache()
    private let cache = NSCache<NSURL, PlatformImage>()

    func image(for url: URL) async -> PlatformImage? {
        if let img = cache.object(forKey: url as NSURL) { return img }
        let img = await Task.detached(priority: .userInitiated) { loadPlatformImage(url) }.value
        if let img { cache.setObject(img, forKey: url as NSURL) }
        return img
    }

    func forget(_ url: URL) { cache.removeObject(forKey: url as NSURL) }
}

// MARK: - Colours

extension Color {
    init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

// MARK: - Opening links / keeping the screen awake

func openExternally(_ url: URL) {
    #if os(macOS)
    NSWorkspace.shared.open(url)
    #else
    UIApplication.shared.open(url)
    #endif
}

@MainActor
enum ScreenAwake {
    #if os(macOS)
    private static var activity: NSObjectProtocol?
    #endif

    static func set(_ on: Bool) {
        #if os(macOS)
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated],
                                                             reason: "Reading aloud")
        } else if !on, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
        #else
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }
}
