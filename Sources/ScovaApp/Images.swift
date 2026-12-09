import AppKit
import ImageIO
import ScovaCore
import SwiftUI

/// Transfers an immutable, already-decoded NSImage across concurrency domains.
struct SendableImage: @unchecked Sendable {
    let image: NSImage
}

/// Photos for the cards: downloaded once (disk cache), decoded off the main thread straight to
/// the size a card shows, and kept decoded in memory. A card that scrolls back into view finds
/// its photo at once instead of loading and fading it again.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    /// Pixels on the long side: a card is at most 280 pt wide, on a 2x screen.
    static let maxPixels = 600

    private let memory = NSCache<NSURL, NSImage>()
    private let session: URLSession
    private let lock = NSLock()
    private var inFlight: [URL: Task<SendableImage?, Never>] = [:]

    private init() {
        memory.countLimit = 600
        // About 400 photos of 600 px: kept small, the Mac has 8 GB.
        memory.totalCostLimit = 160 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.scova.Scova/photos", isDirectory: true)
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 300 * 1024 * 1024, directory: caches)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)
    }

    func cached(_ url: URL) -> NSImage? { memory.object(forKey: url as NSURL) }

    func clearCache() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    /// The photo's file, through the same disk cache as the cards (no decoding, no memory cache):
    /// for reading photos (prints, text) without filling the cards' memory.
    func data(_ url: URL) async -> Data? {
        guard url.isSafeWebURL else { return nil }
        guard let (data, response) = try? await session.data(from: url),
              Self.isOK(response) else { return nil }
        return data
    }

    func image(_ url: URL) async -> SendableImage? {
        guard url.isSafeWebURL else { return nil }
        if let hit = cached(url) { return SendableImage(image: hit) }
        let task: Task<SendableImage?, Never> = lock.withLock {
            if let t = inFlight[url] { return t }
            let t = Task(priority: .userInitiated) { [self] () -> SendableImage? in
                defer { self.lock.withLock { self.inFlight[url] = nil } }
                guard let (data, response) = try? await self.session.data(from: url),
                      Self.isOK(response),
                      let img = Self.decode(data) else { return nil }
                let cost = Int(img.size.width * img.size.height * 4)
                self.memory.setObject(img, forKey: url as NSURL, cost: cost)
                return SendableImage(image: img)
            }
            inFlight[url] = t
            return t
        }
        return await task.value
    }

    private static func isOK(_ response: URLResponse) -> Bool {
        guard let http = response as? HTTPURLResponse else { return true }
        return (200..<300).contains(http.statusCode)
    }

    private static func decode(_ data: Data) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// One photo, filled into its square. Shown at once when it is already in memory.
struct ListingImage: View {
    let url: URL?
    @State private var image: NSImage?
    @State private var failed = false

    init(url: URL?) {
        self.url = url
        _image = State(initialValue: url.flatMap { ThumbnailCache.shared.cached($0) })
    }

    var body: some View {
        Color.primary.opacity(0.04)
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .transition(.opacity)
                } else if failed || url == nil {
                    Image(systemName: "photo").font(.system(size: 20)).foregroundStyle(Color.quiet)
                }
            }
            .clipped()
            .task(id: url) {
                // A new photo in the same card: what is in memory at once, otherwise the old one
                // gives way to the empty square while the new one loads.
                let hit = url.flatMap { ThumbnailCache.shared.cached($0) }
                if hit !== image { image = hit }
                failed = false
                guard let url, hit == nil else { return }
                let img = await ThumbnailCache.shared.image(url)?.image
                guard !Task.isCancelled else { return }
                withAnimation(Motion.standard) {
                    image = img
                    failed = img == nil
                }
            }
    }
}

/// Vinted's search results carry one photo and no description: the item page has the rest. It
/// is read only when the user asks (an arrow on the photo, the description popup), once per
/// listing, through the same hidden browser as the searches (so it waits for a running one).
@MainActor
final class DetailsStore {
    static let shared = DetailsStore()

    private static let maxEntries = 120
    private var done: [String: VintedBrowser.ItemDetails] = [:]
    private var order: [String] = []
    private var running: [String: Task<VintedBrowser.ItemDetails, Error>] = [:]

    func cached(_ listing: Listing) -> VintedBrowser.ItemDetails? { done[listing.id] }

    func clearCache() {
        done.removeAll()
        order.removeAll()
    }

    func details(_ listing: Listing, browser: VintedBrowser) async throws -> VintedBrowser.ItemDetails {
        if let d = done[listing.id] { return d }
        let task = running[listing.id] ?? Task { try await browser.itemDetails(listing.url) }
        running[listing.id] = task
        defer { running[listing.id] = nil }
        let d = try await task.value
        if done[listing.id] == nil {
            order.append(listing.id)
            if order.count > Self.maxEntries {
                let oldest = order.removeFirst()
                done.removeValue(forKey: oldest)
            }
        }
        done[listing.id] = d
        return d
    }

    /// Every photo of a listing: Subito gives them all in the results, Vinted after a page load.
    func photos(_ listing: Listing, browser: VintedBrowser) async throws -> [URL] {
        guard listing.site == .vinted else { return listing.imageURLs }
        let d = try await details(listing, browser: browser)
        return d.photos.isEmpty ? listing.imageURLs : d.photos
    }

    func fullDescription(_ listing: Listing, browser: VintedBrowser) async throws -> String? {
        guard listing.site == .vinted else { return listing.description }
        return try await details(listing, browser: browser).description ?? listing.description
    }
}
