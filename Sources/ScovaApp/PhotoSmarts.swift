import CryptoKit
import Foundation
import ImageIO
import ScovaCore
@preconcurrency import Vision

/// What the Mac's own Vision framework sees in the photos: no model to download, nothing leaves
/// the Mac.
enum PhotoSmarts {
    // MARK: Odd photos

    /// The listings whose first photo looks unlike the others of the search. Every photo gets a
    /// "print" (Vision's image feature print); a photo far from its nearest neighbours, much
    /// farther than most, is odd. Tried on real searches: cases, cages, straps, key rings, cables,
    /// books, screenshots and whole kits come out on top.
    static func oddOnes(_ listings: [Listing]) async -> Set<String> {
        let candidates = listings
            .filter { $0.match >= .variant && !$0.likelyAccessory && !$0.imageURLs.isEmpty }
            .prefix(600)
        let prints = await withTaskGroup(of: (String, VNFeaturePrintObservation?).self) { group in
            var out: [(String, VNFeaturePrintObservation)] = []
            var iterator = candidates.makeIterator()
            func next() -> Bool {
                guard !Task.isCancelled, let l = iterator.next() else { return false }
                group.addTask {
                    guard !Task.isCancelled else { return (l.id, nil) }
                    return (l.id, await PrintCache.shared.print(l.imageURLs[0]))
                }
                return true
            }
            for _ in 0..<6 { _ = next() }
            for await (id, p) in group {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if let p { out.append((id, p)) }
                _ = next()
            }
            return out
        }
        guard !Task.isCancelled, prints.count >= 12 else { return [] }
        let n = prints.count
        var d = [Float](repeating: 0, count: n * n)
        for i in 0..<n {
            if Task.isCancelled { return [] }
            for j in (i + 1)..<n {
                var v: Float = 0
                try? prints[i].1.computeDistance(&v, to: prints[j].1)
                d[i * n + j] = v
                d[j * n + i] = v
            }
        }
        let k = min(8, n - 1)
        let scores: [Float] = (0..<n).map { i in
            let rowStart = i * n
            var row: [Float] = []
            row.reserveCapacity(n - 1)
            for j in 0..<n where j != i { row.append(d[rowStart + j]) }
            row.sort()
            return row.prefix(k).reduce(0, +) / Float(k)
        }
        let sorted = scores.sorted()
        let median = sorted[n / 2], q90 = sorted[min(n - 1, n * 9 / 10)]
        // Tuned on Sony A7 III (514 photos) and Canon EOS 80D (227): about the top 2-3 %.
        let threshold = max(0.8, q90 + 0.7 * (q90 - median))
        return Set((0..<n).filter { scores[$0] > threshold }.map { prints[$0].0 })
    }

    static func image(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// Feature prints by photo URL, in memory (bounded NSCache) and on disk (pruned to a cap so
/// a search refreshed or reopened does not read its photos again without unbounded disk growth).
final class PrintCache: @unchecked Sendable {
    static let shared = PrintCache()
    private static let maxDiskFiles = 1500
    private let memory = NSCache<NSURL, VNFeaturePrintObservation>()
    private let dir: URL

    private init() {
        memory.countLimit = 800
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.scova.Scova/prints", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let directory = dir
        Task.detached(priority: .background) { Self.pruneDiskCache(in: directory) }
    }

    private func file(_ url: URL) -> URL {
        let h = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(h)
    }

    func clearCache() {
        memory.removeAllObjects()
        let directory = dir
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            if let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                for f in files { try? fm.removeItem(at: f) }
            }
        }
    }

    func print(_ url: URL) async -> VNFeaturePrintObservation? {
        guard !Task.isCancelled else { return nil }
        if let p = memory.object(forKey: url as NSURL) { return p }
        let f = file(url)
        if let data = try? Data(contentsOf: f),
           let p = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: data) {
            memory.setObject(p, forKey: url as NSURL)
            return p
        }
        guard !Task.isCancelled,
              let data = await ThumbnailCache.shared.data(url),
              !Task.isCancelled,
              let cg = PhotoSmarts.image(data, maxPixels: 360) else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        guard let p = request.results?.first as? VNFeaturePrintObservation else { return nil }
        memory.setObject(p, forKey: url as NSURL)
        if let archived = try? NSKeyedArchiver.archivedData(withRootObject: p, requiringSecureCoding: true) {
            try? archived.write(to: f, options: .atomic)
        }
        return p
    }

    private static func pruneDiskCache(in dir: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > maxDiskFiles else { return }
        let sorted = files.sorted {
            let d0 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let d1 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d0 < d1
        }
        for f in sorted.prefix(files.count - maxDiskFiles) {
            try? fm.removeItem(at: f)
        }
    }
}
