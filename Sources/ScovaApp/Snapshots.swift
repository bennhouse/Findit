#if DEBUG
import AppKit
import QuartzCore
import ScovaCore
import SwiftUI

/// Development aid: with SCOVA_SNAPSHOT=<folder> in the environment, Scova writes a PNG of each
/// visible window every second: `<name>.png` (drawn by the views) and `<name>-screen.png` (the real
/// composited pixels). The history lives in `<folder>/history`, so the user's searches are untouched.
///
/// With it:
///   SCOVA_RESULTS=<file.json>   a tab showing those results (JSON from `scova search --json`)
///   SCOVA_DEMO=1                a few history entries made from SCOVA_RESULTS
///   SCOVA_TABS=<n>              n extra start tabs
///   SCOVA_SELECT=<i>            selects tab i
///   SCOVA_SEARCH=<query>        searches it in the first tab (real network)
///   SCOVA_SEARCH2=<query>       and this one in a second tab at the same time
///   SCOVA_VERIFY=1              Vinted reports a human check (the sheet opens)
///   SCOVA_ANIM=add|close|select a tab motion slowed down 8x, a frame saved every 0.1 s (anim-NN.png)
///   SCOVA_OPEN_GROUPS=1         opens the collapsed result groups
///   SCOVA_APPEARANCE=light|dark forces that appearance (otherwise the system one)
///   SCOVA_TASTE=<i,j,...>       saves those results first, to try the order by taste
///   SCOVA_POPUP=<i>             opens the description popup of result i (with SCOVA_RESULTS)
///   SCOVA_SAVED=<n>             puts the first n results in the tab's list
///   SCOVA_OPEN=1                the results arrive 2 s in; main-thread gaps in open.txt
///   SCOVA_RESIZE=1              narrows and widens the window for 4 s; gaps in resize.txt
///   SCOVA_SCROLL=1              scrolls the results down and up for 8 s, frame gaps in scroll.txt
@MainActor
enum Snapshots {
    private static var timer: Timer?
    static let env: [String: String] = ProcessInfo.processInfo.environment
    static let dir: String? = env["SCOVA_SNAPSHOT"]
    static var historyDirectory: URL? {
        dir.map { URL(fileURLWithPath: $0).appendingPathComponent("history", isDirectory: true) }
    }
    static var openGroups: Bool { dir != nil && env["SCOVA_OPEN_GROUPS"] != nil }

    static func startIfRequested() {
        guard let dir else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        switch env["SCOVA_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        // Full-window captures would starve a slowed animation being recorded.
        guard env["SCOVA_ANIM"] == nil, env["SCOVA_SCROLL"] == nil, env["SCOVA_OPEN"] == nil, env["SCOVA_RESIZE"] == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { capture(suffix: "") }
        }
    }

    static func capture(suffix: String) {
        guard let dir else { return }
        for (i, w) in NSApp.windows.enumerated() where w.isVisible && w.frame.width > 100 {
            let name = (w.title.isEmpty ? "window\(i)" : w.title.replacingOccurrences(of: " ", with: "-")) + suffix
            if let frameView = w.contentView?.superview {
                let b = frameView.bounds
                if let rep = frameView.bitmapImageRepForCachingDisplay(in: b) {
                    frameView.cacheDisplay(in: b, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
                }
            }
            if let img = WindowCapture.image(w.windowNumber) {
                try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: "\(dir)/\(name)-screen.png"))
            }
        }
    }

    /// Debug lines with a time, in notes.txt (snapshot runs only).
    static func note(_ line: String) {
        guard let dir else { return }
        let l = String(format: "%.3f ", CACurrentMediaTime()) + line + "\n"
        if let h = FileHandle(forWritingAtPath: dir + "/notes.txt") { h.seekToEndOfFile(); h.write(l.data(using: .utf8)!); h.closeFile() }
        else { try? l.write(toFile: dir + "/notes.txt", atomically: true, encoding: .utf8) }
    }

    /// Called by the main view once it is on screen.
    private static var attached = false

    static func attach(_ model: AppModel) {
        // Once: a window opened again after closing must not replay the hooks.
        guard let dir, !attached else { return }
        attached = true
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var results: [Listing]?
        if let path = env["SCOVA_RESULTS"], let data = FileManager.default.contents(atPath: path) {
            results = (try? decoder.decode([Listing].self, from: data))
                ?? (try? decoder.decode(CLIResults.self, from: data))?.listings
            if results == nil { try? "SCOVA_RESULTS non leggibile\n".write(toFile: dir + "/errors.txt", atomically: true, encoding: .utf8) }
        }
        if env["SCOVA_DEMO"] != nil, let results {
            let queries = ["BenQ W1070", "Sony A7 III", "Canon EOS 80D", "iPhone 13 Pro"]
            for (i, q) in queries.enumerated().reversed() {
                let saved = SavedSearch(listings: results, medianPrice: nil, failures: [:],
                                        date: Date().addingTimeInterval(-Double(i) * 30_000), cappedSites: [])
                model.history.record(query: q, saved: saved, newCount: i == 1 ? 3 : 0)
            }
        }
        if let results, env["SCOVA_DEMO"] == nil, let tab = model.tabs.first {
            var flags: [Listing] = results
            let median = Analyzer(plan: QueryPlan(env["SCOVA_QUERY"] ?? "")).medianPrice(flags)
            flags.sort { $0.rank > $1.rank }
            tab.query = env["SCOVA_QUERY"] ?? "risultati"
            tab.page = .results
            tab.status = .done
            let newIDs = Set(flags.prefix(3).filter { $0.match >= .variant && !$0.likelyAccessory }.map(\.id))
            if env["SCOVA_OPEN"] != nil {
                // The list arrives 2 s in, through the same path as a finished search;
                // main-thread gaps for 3 s from then.
                tab.status = .running
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    var log = ""
                    GapProbe.run(dir: dir, name: "open", seconds: 3) {
                        guard let root = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })?.contentView else { return }
                        @MainActor func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
                        let line = all(root).map { "\($0.scrollerStyle.rawValue):\(Int($0.contentView.bounds.width))" }.joined(separator: " ")
                        if !log.hasSuffix(line + "\n") { log += String(format: "%.2f ", CACurrentMediaTime()) + line + "\n" }
                        try? log.write(toFile: dir + "/scrollers.txt", atomically: true, encoding: .utf8)
                    }
                    model.finishForTest(tab, listings: flags, median: median)
                    if env["SCOVA_FILM"] != nil { film(dir) }
                }
            } else {
                tab.outcome = SearchOutcome(listings: flags, medianPrice: median, failures: [:], needsVerification: [],
                                            date: Date(), seconds: 31, newIDs: env["SCOVA_NEW"] != nil ? newIDs : [])
            }
            if let n = env["SCOVA_SAVED"].flatMap(Int.init) { tab.saved = Array(flags.prefix(n)) }
            // SCOVA_TASTE=3,17,40: those listings saved before the list is made (taste order).
            for i in (env["SCOVA_TASTE"] ?? "").split(separator: ",").compactMap({ Int($0) }) where flags.indices.contains(i) {
                model.taste.record(flags[i], weight: 3, in: tab)
            }
            if let i = env["SCOVA_POPUP"].flatMap(Int.init), flags.indices.contains(i) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { tab.popup = flags[i] }
            }
        }
        if let n = env["SCOVA_TABS"].flatMap(Int.init) {
            for _ in 0..<n { model.newTab(select: false) }
        }
        if env["SCOVA_VERIFY"] != nil { model.vinted.simulateVerification = true }
        if let q = env["SCOVA_SEARCH"], let tab = model.tabs.first {
            model.search(q, in: tab)
            if env["SCOVA_FILM"] != nil {
                // A real search: the film starts when its list arrives, and every change of the
                // scroll views' style or width is logged.
                NSApp.activate(ignoringOtherApps: true)
                var filmed = false
                var log = ""
                let t = Timer(timeInterval: 1.0 / 60, repeats: true) { timer in
                    nonisolated(unsafe) let timer = timer
                    MainActor.assumeIsolated {
                        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }), let root = w.contentView else { return }
                        @MainActor func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
                        let line = "\(tab.status) \(tab.outcome != nil) " + all(root).map { "\($0.scrollerStyle.rawValue):\(Int($0.contentView.bounds.width)):\(Int($0.documentView?.frame.height ?? 0))" }.joined(separator: " ")
                        if !log.hasSuffix(line + "\n") { log += String(format: "%.3f ", CACurrentMediaTime()) + line + "\n" }
                        try? log.write(toFile: dir + "/scrollers.txt", atomically: true, encoding: .utf8)
                        if !filmed, tab.outcome != nil, tab.status == .done { filmed = true; film(dir) }
                        if filmed, CACurrentMediaTime() > 0, log.count > 200_000 { timer.invalidate() }
                    }
                }
                RunLoop.main.add(t, forMode: .common)
            }
        }
        if let q = env["SCOVA_SEARCH2"] {
            let tab = model.newTab(select: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { model.search(q, in: tab) }
        }
        if let i = env["SCOVA_SELECT"].flatMap(Int.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.selectIndex(i) }
        }
        if let anim = env["SCOVA_ANIM"] { animate(anim, model) }
        if env["SCOVA_RESIZE"] != nil {
            // The window narrows and widens by 6 pt a tick for 4 s, as a drag would.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) else { return }
                let start = w.frame
                var dx: CGFloat = -6
                // Back to its size afterwards: the frame is saved in the user's defaults.
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.3) { w.setFrame(start, display: true) }
                GapProbe.run(dir: dir, name: "resize", seconds: 4) {
                    var f = w.frame
                    if f.width < start.width - 420 || f.width > start.width { dx = -dx }
                    f.size.width += dx
                    w.setFrame(f, display: true)
                }
            }
        }
        if env["SCOVA_SCROLL"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { ScrollProbe.shared.start(dir: dir) }
        }
    }

    /// SCOVA_FILM: the window every 40 ms for 1.6 s, as film-NN.png.
    private static func film(_ dir: String) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) else { return }
        var shots: [CGImage] = []
        let t = Timer(timeInterval: 0.04, repeats: true) { timer in
            nonisolated(unsafe) let timer = timer
            MainActor.assumeIsolated {
                if let img = WindowCapture.image(w.windowNumber) { shots.append(img) }
                guard shots.count >= 40 else { return }
                timer.invalidate()
                for (i, img) in shots.enumerated() {
                    try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: String(format: "%@/film-%02d.png", dir, i)))
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if let img = WindowCapture.image(w.windowNumber) {
                try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: dir + "/film-late.png"))
            }
            if let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/film-late-view.png"))
            }
        }
    }

    /// Slows the tab motion down 8x and saves the strip (real window pixels, cropped, so each
    /// frame is cheap and the motion is not starved) every 0.1 s; times.txt has when each was taken.
    private static func animate(_ kind: String, _ model: AppModel) {
        Motion.slow = 8
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            switch kind {
            case "add": model.newTab()
            case "close": if model.tabs.count > 1 { model.close(model.tabs[1].id) }
            case "select": model.selectIndex(model.tabs.count - 1)
            default: break
            }
            let start = CFAbsoluteTimeGetCurrent()
            var k = 0
            var times = ""
            Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { t in
                nonisolated(unsafe) let t = t
                MainActor.assumeIsolated {
                    guard let dir, let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }),
                          let img = WindowCapture.image(w.windowNumber) else { return }
                    let scale = CGFloat(img.height) / w.frame.height
                    let strip = img.cropping(to: CGRect(x: 0, y: 0, width: CGFloat(img.width), height: 44 * scale))
                    if let strip {
                        try? NSBitmapImageRep(cgImage: strip).representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: String(format: "%@/strip-%02d.png", dir, k)))
                    }
                    times += String(format: "%02d %.2f\n", k, CFAbsoluteTimeGetCurrent() - start)
                    k += 1
                    if k > 26 {
                        t.invalidate()
                        try? times.write(toFile: dir + "/times.txt", atomically: true, encoding: .utf8)
                    }
                }
            }
        }
    }

    private struct CLIResults: Decodable { let listings: [Listing] }
}

/// CGWindowListCreateImage is marked unavailable in the macOS 15 SDK but still works for an app's
/// own windows; loaded by name.
enum WindowCapture {
    private typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let fn: Fn? = {
        guard let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let sym = dlsym(h, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(sym, to: Fn.self)
    }()

    static func image(_ windowNumber: Int) -> CGImage? {
        fn?(.null, 1 << 3, UInt32(windowNumber), 1 | 1 << 3)?.takeRetainedValue()
    }
}

/// Scrolls the tallest scroll view of the main window on every display frame (down, then up)
/// and writes how long each frame took: the list's smoothness as numbers.
@MainActor
final class ScrollProbe: NSObject {
    static let shared = ScrollProbe()
    private var link: Timer?
    private var scroll: NSScrollView?
    private var last: CFTimeInterval = 0
    private var gaps: [Double] = []
    private var started: CFTimeInterval = 0
    private var dir = ""
    private var step: CGFloat = 40

    func start(dir: String) {
        self.dir = dir
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }), let root = w.contentView else { return }
        scroll = Self.scrollViews(in: root).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
        guard scroll != nil else { try? "nessuna scroll view\n".write(toFile: dir + "/scroll.txt", atomically: true, encoding: .utf8); return }
        started = CACurrentMediaTime()
        // A timer, not a display link: a window behind others gets no display callbacks, and a
        // late timer is exactly a main thread that was busy.
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { self.tick() } }
        RunLoop.main.add(t, forMode: .common)
        link = t
    }

    private static func scrollViews(in v: NSView) -> [NSScrollView] {
        (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrollViews)
    }

    private func tick() {
        let now = CACurrentMediaTime()
        if last > 0 { gaps.append((now - last) * 1000) }
        last = now
        guard let scroll, let doc = scroll.documentView else { return }
        let clip = scroll.contentView
        let maxY = max(0, doc.frame.height - clip.bounds.height)
        var y = clip.bounds.origin.y + step
        if y >= maxY || y <= 0 { step = -step; y = min(max(y, 0), maxY) }
        clip.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(clip)
        if now - started > 8 { finish(height: doc.frame.height) }
    }

    private func finish(height: CGFloat) {
        link?.invalidate()
        link = nil
        let sorted = gaps.sorted()
        func pct(_ p: Double) -> Double { sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        let mean = gaps.reduce(0, +) / Double(max(1, gaps.count))
        let out = String(format: "frames %d  height %.0f\nmean %.1f ms  p50 %.1f  p95 %.1f  p99 %.1f  max %.1f\nover 25 ms: %d  over 50 ms: %d\n",
                         gaps.count, height, mean, pct(0.5), pct(0.95), pct(0.99), sorted.last ?? 0,
                         gaps.filter { $0 > 25 }.count, gaps.filter { $0 > 50 }.count)
        try? out.write(toFile: dir + "/scroll.txt", atomically: true, encoding: .utf8)
    }
}

/// Main-thread gaps on a 60 Hz timer for a while (a late tick is a busy main thread), written
/// to <name>.txt; `tick` runs on each one.
@MainActor
enum GapProbe {
    static func run(dir: String, name: String, seconds: Double, tick: (@MainActor @Sendable () -> Void)? = nil) {
        var last: CFTimeInterval = 0
        var gaps: [Double] = []
        let started = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { timer in
            nonisolated(unsafe) let timer = timer
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime()
                if last > 0 { gaps.append((now - last) * 1000) }
                last = now
                tick?()
                guard now - started > seconds else { return }
                timer.invalidate()
                let sorted = gaps.sorted()
                func pct(_ p: Double) -> Double { sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
                let out = String(format: "frames %d  p50 %.1f  p95 %.1f  p99 %.1f  max %.1f  over 50 ms: %d  total over 17: %.0f ms\n",
                                 gaps.count, pct(0.5), pct(0.95), pct(0.99), sorted.last ?? 0,
                                 gaps.filter { $0 > 50 }.count, gaps.filter { $0 > 17 }.map { $0 - 16.7 }.reduce(0, +))
                try? out.write(toFile: dir + "/\(name).txt", atomically: true, encoding: .utf8)
            }
        }
        RunLoop.main.add(t, forMode: .common)
    }
}
#else
import Foundation

@MainActor
enum Snapshots {
    static let historyDirectory: URL? = nil
    static let openGroups = false
    static func startIfRequested() {}
    static func attach(_ model: AppModel) {}
    static func note(_ line: String) {}
}
#endif
