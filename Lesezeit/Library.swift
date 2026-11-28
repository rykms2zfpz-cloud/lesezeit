import SwiftUI

struct Book: Identifiable, Hashable {
    let id: String          // path relative to the books folder
    var title: String
    var author: String
    var language: String?
    var collection: String  // folder path, with a leading "_Refined/" removed
    var url: URL
    var modified: Date
    var downloaded: Bool
    var coverURL: URL?
    var isRefined: Bool { id.hasPrefix("_Refined/") }
}

struct ReadingPosition: Codable {
    var spine: Int
    var fraction: Double
    var percent: Double
    var lastOpened: Date
}

struct CollectionGroup: Identifiable {
    let name: String
    let children: [(name: String, path: String)]
    var id: String { name }
}

private struct CachedMeta: Codable {
    var title: String
    var author: String
    var language: String?
    var mtime: Double
    var hasCover: Bool
    var parsed: Bool
}

private struct FoundFile: Sendable {
    let rel: String
    let url: URL
    let mtime: Double
    let downloaded: Bool
    let isDirectory: Bool
}

@MainActor
final class LibraryStore: ObservableObject {
    enum State { case starting, needsFolder, ready }

    @Published var state: State = .starting
    @Published var books: [Book] = []
    @Published var isScanning = false
    @Published private(set) var hasScanned = false
    @Published var scanDone = 0
    @Published var scanTotal = 0
    @Published var folderURL: URL?
    @Published private(set) var positions: [String: ReadingPosition] = [:]

    private var settings: AppSettings?
    private var cache: [String: CachedMeta] = [:]

    func start(settings: AppSettings) {
        guard self.settings == nil else { return }
        self.settings = settings
        if let d = UserDefaults.standard.data(forKey: "positions"),
           let p = try? JSONDecoder().decode([String: ReadingPosition].self, from: d) { positions = p }
        if let d = try? Data(contentsOf: Paths.metadataFile),
           let c = try? JSONDecoder().decode([String: CachedMeta].self, from: d) { cache = c }
        folderURL = resolveFolder()
        if folderURL == nil { state = .needsFolder } else { state = .ready; Task { await rescan() } }
    }

    private func resolveFolder() -> URL? {
        if let data = settings?.folderBookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                _ = url.startAccessingSecurityScopedResource()
                if stale, let fresh = try? url.bookmarkData() { settings?.folderBookmark = fresh }
                return url
            }
        }
        #if os(iOS)
        // Books copied into "On My iPad › Lesezeit" in the Files app.
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if let items = try? FileManager.default.contentsOfDirectory(atPath: docs.path),
           items.contains(where: { $0.lowercased().hasSuffix(".epub") }) { return docs }
        #endif
        #if os(macOS)
        let def = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Bücher", isDirectory: true)
        if FileManager.default.fileExists(atPath: def.path) { return def }
        #endif
        return nil
    }

    func setFolder(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        if let data = try? url.bookmarkData() { settings?.folderBookmark = data }
        if !ok { _ = url.startAccessingSecurityScopedResource() }
        folderURL = url
        books = []
        state = .ready
        Task { await rescan() }
    }

    // MARK: Scanning

    func rescan() async {
        guard let root = folderURL, !isScanning else { return }
        isScanning = true
        scanDone = 0
        let cacheSnapshot = cache
        let result = await Task.detached(priority: .userInitiated) { () -> ([Book], [String: CachedMeta]) in
            let found = Self.enumerate(root)
            await MainActor.run { self.scanTotal = found.count }
            var books: [Book] = []
            var newCache: [String: CachedMeta] = [:]
            await withTaskGroup(of: (Book, CachedMeta).self) { group in
                var next = 0
                while next < min(6, found.count) {
                    let f = found[next]; let c = cacheSnapshot[f.rel]
                    group.addTask { Self.process(f, cached: c) }
                    next += 1
                }
                var done = 0
                while let (book, meta) = await group.next() {
                    books.append(book)
                    newCache[book.id] = meta
                    done += 1
                    if done % 15 == 0 || done == found.count {
                        let d = done
                        await MainActor.run { self.scanDone = d }
                    }
                    if next < found.count {
                        let f = found[next]; let c = cacheSnapshot[f.rel]
                        group.addTask { Self.process(f, cached: c) }
                        next += 1
                    }
                }
            }
            return (Self.preferRefined(books, root: root), newCache)
        }.value
        books = result.0.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        cache = result.1
        isScanning = false
        hasScanned = true
        if let d = try? JSONEncoder().encode(cache) { try? d.write(to: Paths.metadataFile) }
    }

    nonisolated private static func enumerate(_ root: URL) -> [FoundFile] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                      options: [.skipsPackageDescendants]) else { return [] }
        let rootComps = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        var out: [FoundFile] = []
        for case let url as URL in en {
            var name = url.lastPathComponent
            var real = url
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDir = values?.isDirectory ?? false
            var downloaded = values?.ubiquitousItemDownloadingStatus.map { $0 != .notDownloaded } ?? true
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                name = String(name.dropFirst().dropLast(7))
                real = url.deletingLastPathComponent().appendingPathComponent(name)
                downloaded = false
            } else if name.hasPrefix(".") {
                if isDir { en.skipDescendants() }
                continue
            }
            guard name.lowercased().hasSuffix(".epub") else { continue }
            if isDir { en.skipDescendants() }
            let comps = real.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            let rel = comps.starts(with: rootComps) ? comps.dropFirst(rootComps.count).joined(separator: "/") : name
            out.append(FoundFile(rel: rel, url: real,
                                 mtime: values?.contentModificationDate?.timeIntervalSince1970 ?? 0,
                                 downloaded: downloaded, isDirectory: isDir))
        }
        return out
    }

    nonisolated private static func process(_ f: FoundFile, cached: CachedMeta?) -> (Book, CachedMeta) {
        let coverFile = Paths.covers.appendingPathComponent(stableHash(f.rel) + ".jpg")
        var meta: CachedMeta
        if let c = cached, abs(c.mtime - f.mtime) < 1, c.parsed || !f.downloaded {
            meta = c
        } else if f.downloaded, let parsed = parseMeta(f, coverFile: coverFile) {
            meta = parsed
        } else {
            meta = CachedMeta(title: f.url.deletingPathExtension().lastPathComponent, author: "", language: nil,
                              mtime: f.mtime, hasCover: false, parsed: false)
        }
        var collection = (f.rel as NSString).deletingLastPathComponent
        if collection == "_Refined" { collection = "" }
        if collection.hasPrefix("_Refined/") { collection = String(collection.dropFirst("_Refined/".count)) }
        let book = Book(id: f.rel, title: meta.title, author: meta.author, language: meta.language,
                        collection: collection, url: f.url, modified: Date(timeIntervalSince1970: f.mtime),
                        downloaded: f.downloaded, coverURL: meta.hasCover ? coverFile : nil)
        return (book, meta)
    }

    nonisolated private static func parseMeta(_ f: FoundFile, coverFile: URL) -> CachedMeta? {
        let src: BookSource
        if f.isDirectory { src = DirectorySource(root: f.url) }
        else { guard let z = try? ZipArchive(url: f.url) else { return nil }; src = z }
        guard let pkg = try? EPUBPackage.load(src) else { return nil }
        var hasCover = false
        if let cp = pkg.coverPath, let data = src.data(cp) { hasCover = writeThumbnail(data, to: coverFile) }
        let title = pkg.title.isEmpty ? f.url.deletingPathExtension().lastPathComponent : pkg.title
        return CachedMeta(title: title, author: pkg.author, language: pkg.language, mtime: f.mtime,
                          hasCover: hasCover, parsed: true)
    }

    /// The "_Refined" copies are the better versions: hide any raw original that has one.
    nonisolated private static func preferRefined(_ books: [Book], root: URL) -> [Book] {
        func norm(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }
        let ids = Set(books.map { norm($0.id) })
        var hidden = Set<String>()

        // 1. The refiner's report maps each original to its refined output.
        let rootName = "/" + norm(root.lastPathComponent) + "/"
        if let text = try? String(contentsOf: root.appendingPathComponent("_Refined/forge-report.csv"), encoding: .utf8) {
            for line in text.components(separatedBy: .newlines).dropFirst() where !line.isEmpty {
                let f = csvFields(line)
                guard f.count >= 4, f[1] == "ok" else { continue }
                let src = norm(f[0]), out = norm(f[3])
                guard let s = src.range(of: rootName), let o = out.range(of: "/_refined/") else { continue }
                let srcRel = String(src[s.upperBound...])
                let outRel = "_refined/" + String(out[o.upperBound...])
                if ids.contains(outRel) { hidden.insert(srcRel) }
            }
        }
        var list = books.filter { !hidden.contains(norm($0.id)) }

        // 2. Anything else with the same title and author: keep the refined (then newest) copy.
        func key(_ b: Book) -> String {
            let t = b.title.lowercased().filter { $0.isLetter || $0.isNumber }
            let a = b.author.lowercased().filter { $0.isLetter || $0.isNumber }
            return t + "|" + a
        }
        var best: [String: Book] = [:]
        var order: [String] = []
        var unique: [Book] = []
        for b in list {
            let k = key(b)
            guard b.title.count > 2 else { unique.append(b); continue }
            if let cur = best[k] {
                let better = (b.isRefined && !cur.isRefined) || (b.isRefined == cur.isRefined && b.modified > cur.modified)
                if better { best[k] = b }
            } else { best[k] = b; order.append(k) }
        }
        list = unique + order.compactMap { best[$0] }
        return list
    }

    nonisolated private static func csvFields(_ line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quoted = false
        var chars = Array(line)[...]
        while let c = chars.popFirst() {
            if quoted {
                if c == "\"" {
                    if chars.first == "\"" { cur.append("\""); chars = chars.dropFirst() } else { quoted = false }
                } else { cur.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { out.append(cur); cur = "" }
            else { cur.append(c) }
        }
        out.append(cur)
        return out
    }

    /// Re-reads one book's metadata (used after an iCloud book was downloaded on opening).
    func refresh(_ book: Book) {
        guard !(cache[book.id]?.parsed ?? false) else { return }
        Task {
            let isDir = (try? book.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let mtime = (try? book.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            let f = FoundFile(rel: book.id, url: book.url, mtime: mtime, downloaded: true, isDirectory: isDir)
            let (updated, meta) = await Task.detached { Self.process(f, cached: nil) }.value
            cache[book.id] = meta
            if let i = books.firstIndex(where: { $0.id == book.id }) { books[i] = updated }
            if let d = try? JSONEncoder().encode(cache) { try? d.write(to: Paths.metadataFile) }
        }
    }

    // MARK: Reading positions

    func savePosition(_ id: String, spine: Int, fraction: Double, spineCount: Int) {
        let percent = spineCount > 0 ? min(1, (Double(spine) + fraction) / Double(spineCount)) : 0
        positions[id] = ReadingPosition(spine: spine, fraction: fraction, percent: percent, lastOpened: Date())
        if let d = try? JSONEncoder().encode(positions) { UserDefaults.standard.set(d, forKey: "positions") }
    }

    func forgetPosition(_ id: String) {
        positions[id] = nil
        if let d = try? JSONEncoder().encode(positions) { UserDefaults.standard.set(d, forKey: "positions") }
    }

    // MARK: Views of the library

    var continueReading: [Book] {
        let byID = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return positions.sorted { $0.value.lastOpened > $1.value.lastOpened }
            .filter { $0.value.percent < 0.995 }
            .compactMap { byID[$0.key] }
    }

    var recentlyAdded: [Book] {
        Array(books.sorted { $0.modified > $1.modified }.prefix(30))
    }

    var collectionGroups: [CollectionGroup] {
        let names = Set(books.map(\.collection)).filter { !$0.isEmpty }
        var groups: [String: [(String, String)]] = [:]
        for path in names {
            let parts = path.split(separator: "/", maxSplits: 1).map(String.init)
            let top = parts[0]
            groups[top, default: []].append((parts.count > 1 ? parts[1] : top, path))
        }
        return groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { k in
            CollectionGroup(name: k, children: groups[k]!.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
                .map { (name: $0.0, path: $0.1) })
        }
    }

    func books(in collection: String) -> [Book] {
        books.filter { $0.collection == collection || $0.collection.hasPrefix(collection + "/") }
    }
}
