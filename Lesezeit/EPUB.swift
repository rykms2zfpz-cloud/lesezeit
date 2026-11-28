import Foundation

// MARK: - Tiny XML tree

final class XNode {
    let name: String            // local name, without namespace prefix
    let attrs: [String: String] // raw keys ("epub:type") plus local keys ("type")
    var children: [XNode] = []
    var text: String?           // set only for "#text" nodes

    init(name: String, attrs: [String: String] = [:], text: String? = nil) {
        self.name = name; self.attrs = attrs; self.text = text
    }

    func all(_ n: String) -> [XNode] {
        var out: [XNode] = []
        for c in children {
            if c.name == n { out.append(c) }
            out.append(contentsOf: c.all(n))
        }
        return out
    }

    func first(_ n: String) -> XNode? {
        for c in children {
            if c.name == n { return c }
            if let f = c.first(n) { return f }
        }
        return nil
    }

    func child(_ n: String) -> XNode? { children.first { $0.name == n } }
    func kids(_ n: String) -> [XNode] { children.filter { $0.name == n } }

    var innerText: String {
        if let text { return text }
        return children.map(\.innerText).joined()
    }

    static func parse(_ data: Data) -> XNode? {
        let b = TreeBuilder()
        let p = XMLParser(data: cleanEntities(data))
        p.delegate = b
        p.shouldResolveExternalEntities = false
        return p.parse() || b.root.children.count > 0 ? b.root : nil
    }

    /// XHTML files often use HTML entities that a plain XML parser rejects.
    private static func cleanEntities(_ data: Data) -> Data {
        guard var s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              s.contains("&") else { return data }
        let known: [String: String] = ["nbsp": "&#160;", "mdash": "&#8212;", "ndash": "&#8211;", "hellip": "&#8230;",
                                       "rsquo": "&#8217;", "lsquo": "&#8216;", "ldquo": "&#8220;", "rdquo": "&#8221;",
                                       "copy": "&#169;", "shy": "&#173;", "laquo": "&#171;", "raquo": "&#187;"]
        let xml: Set<String> = ["amp", "lt", "gt", "quot", "apos"]
        guard let re = try? NSRegularExpression(pattern: "&([A-Za-z][A-Za-z0-9]*);") else { return data }
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1))
            if xml.contains(name) { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += known[name] ?? " "
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        s = out
        return Data(s.utf8)
    }

    private final class TreeBuilder: NSObject, XMLParserDelegate {
        let root = XNode(name: "#root")
        var stack: [XNode] = []
        override init() { super.init(); stack = [root] }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            var a = attributes
            for (k, v) in attributes { if let i = k.firstIndex(of: ":") { a[String(k[k.index(after: i)...])] = v } }
            let node = XNode(name: XNode.local(elementName), attrs: a)
            stack.last?.children.append(node)
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if stack.count > 1 { stack.removeLast() }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.children.append(XNode(name: "#text", text: string))
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let s = String(data: CDATABlock, encoding: .utf8) { stack.last?.children.append(XNode(name: "#text", text: s)) }
        }
    }

    static func local(_ n: String) -> String {
        if let i = n.firstIndex(of: ":") { return String(n[n.index(after: i)...]) }
        return n
    }
}

// MARK: - EPUB package

struct TOCEntry: Identifiable, Hashable {
    let id: Int
    let title: String
    let level: Int
    let spineIndex: Int
    let fragment: String?
}

struct EPUBPackage {
    var title = ""
    var author = ""
    var language: String?
    var spine: [String] = []
    var coverPath: String?
    private var navPath: String?
    private var ncxPath: String?

    static func resolve(_ href: String, relativeTo baseFile: String) -> (path: String, fragment: String?) {
        var h = href
        var frag: String?
        if let i = h.firstIndex(of: "#") { frag = String(h[h.index(after: i)...]); h = String(h[..<i]) }
        h = h.removingPercentEncoding ?? h
        var comps = baseFile.split(separator: "/").map(String.init)
        if !comps.isEmpty { comps.removeLast() } // directory of the referencing file
        if h.isEmpty { return (baseFile, frag) }
        if h.hasPrefix("/") { comps = [] }
        for c in h.split(separator: "/") {
            if c == ".." { _ = comps.popLast() } else if c != "." { comps.append(String(c)) }
        }
        return (comps.joined(separator: "/"), frag)
    }

    static func load(_ src: BookSource) throws -> EPUBPackage {
        var opfPath: String?
        if let c = src.data("META-INF/container.xml"), let x = XNode.parse(c) {
            opfPath = x.first("rootfile")?.attrs["full-path"]
        }
        guard let opfPath, let opfData = src.data(opfPath), let opf = XNode.parse(opfData) else {
            throw ZipError.invalid
        }
        var pkg = EPUBPackage()
        let meta = opf.first("metadata")
        pkg.title = (meta?.first("title")?.innerText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let creators = meta?.all("creator").map { $0.innerText.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } ?? []
        pkg.author = creators.prefix(2).joined(separator: ", ")
        pkg.language = meta?.first("language")?.innerText.trimmingCharacters(in: .whitespacesAndNewlines)

        struct Item { let path: String; let type: String; let props: String; let id: String }
        var items: [String: Item] = [:]
        for it in opf.first("manifest")?.kids("item") ?? [] {
            guard let id = it.attrs["id"], let href = it.attrs["href"] else { continue }
            items[id] = Item(path: resolve(href, relativeTo: opfPath).path, type: it.attrs["media-type"] ?? "",
                             props: it.attrs["properties"] ?? "", id: id)
        }
        let spineNode = opf.first("spine")
        for ref in spineNode?.kids("itemref") ?? [] {
            guard let idref = ref.attrs["idref"], let item = items[idref] else { continue }
            if ref.attrs["linear"] == "no" { continue }
            pkg.spine.append(item.path)
        }
        if let tocID = spineNode?.attrs["toc"] { pkg.ncxPath = items[tocID]?.path }
        if pkg.ncxPath == nil { pkg.ncxPath = items.values.first { $0.type == "application/x-dtbncx+xml" }?.path }
        pkg.navPath = items.values.first { $0.props.split(separator: " ").contains("nav") }?.path

        // Cover image
        let images = items.values.filter { $0.type.hasPrefix("image/") && !$0.type.contains("svg") }
        if let c = images.first(where: { $0.props.split(separator: " ").contains("cover-image") }) {
            pkg.coverPath = c.path
        } else if let metaCover = meta?.all("meta").first(where: { $0.attrs["name"] == "cover" })?.attrs["content"],
                  let c = items[metaCover] ?? images.first(where: { $0.path.hasSuffix(metaCover) }),
                  c.type.hasPrefix("image/") {
            pkg.coverPath = c.path
        } else if let c = images.first(where: { $0.id.lowercased().contains("cover") || $0.path.lowercased().contains("cover") }) {
            pkg.coverPath = c.path
        } else if let first = pkg.spine.first, let d = src.data(first),
                  let html = String(data: d, encoding: .utf8),
                  let re = try? NSRegularExpression(pattern: "(?:src|href)\\s*=\\s*[\"']([^\"']+\\.(?:jpe?g|png|gif|webp))[\"']", options: .caseInsensitive),
                  let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let r = Range(m.range(at: 1), in: html) {
            pkg.coverPath = resolve(String(html[r]), relativeTo: first).path
        }
        return pkg
    }

    func toc(_ src: BookSource) -> [TOCEntry] {
        var raw: [(String, Int, String, String?)] = [] // title, level, path, fragment

        if let navPath, let d = src.data(navPath), let x = XNode.parse(d) {
            let navs = x.all("nav")
            let nav = navs.first { ($0.attrs["type"] ?? "").contains("toc") } ?? navs.first
            func walk(_ ol: XNode, _ level: Int) {
                for li in ol.kids("li") {
                    if let a = li.child("a") ?? li.first("a"), let href = a.attrs["href"] {
                        let r = EPUBPackage.resolve(href, relativeTo: navPath)
                        raw.append((a.innerText, level, r.path, r.fragment))
                    }
                    if let sub = li.child("ol") { walk(sub, level + 1) }
                }
            }
            if let ol = nav?.first("ol") { walk(ol, 0) }
        }
        if raw.isEmpty, let ncxPath, let d = src.data(ncxPath), let x = XNode.parse(d) {
            func walk(_ node: XNode, _ level: Int) {
                for np in node.kids("navPoint") {
                    if let src = np.child("content")?.attrs["src"] {
                        let title = np.child("navLabel")?.innerText ?? ""
                        let r = EPUBPackage.resolve(src, relativeTo: ncxPath)
                        raw.append((title, level, r.path, r.fragment))
                    }
                    walk(np, level + 1)
                }
            }
            if let map = x.first("navMap") { walk(map, 0) }
        }

        let index = Dictionary(spine.enumerated().map { ($1.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        var out: [TOCEntry] = []
        for (t, level, path, frag) in raw {
            guard let i = index[path.lowercased()] else { continue }
            let title = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(TOCEntry(id: out.count, title: title.isEmpty ? L("Section \(i + 1)", "Abschnitt \(i + 1)") : title,
                                level: level, spineIndex: i, fragment: frag))
        }
        if out.isEmpty {
            out = spine.indices.map { TOCEntry(id: $0, title: L("Section \($0 + 1)", "Abschnitt \($0 + 1)"), level: 0, spineIndex: $0, fragment: nil) }
        }
        return out
    }
}

// MARK: - A book ready for reading

struct ReaderBook {
    let root: URL
    let spine: [URL]
    let toc: [TOCEntry]
    let language: String?
    let title: String

    func chapterTitle(for spineIndex: Int) -> String {
        toc.last { $0.spineIndex <= spineIndex }?.title ?? ""
    }

    /// Downloads (if in iCloud), unpacks into the cache and parses a book.
    static func prepare(fileURL url: URL, id: String) throws -> ReaderBook {
        try ensureDownloaded(url)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { throw CocoaError(.fileNoSuchFile) }

        let root: URL
        if isDir.boolValue {
            root = url
        } else {
            let dest = Paths.books.appendingPathComponent(stableHash(id), isDirectory: true)
            let stamp = dest.appendingPathComponent(".lz-stamp")
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
                .timeIntervalSince1970 ?? 0
            let expected = "\(Int(mtime))"
            if (try? String(contentsOf: stamp, encoding: .utf8)) != expected {
                try? fm.removeItem(at: dest)
                let zip = try ZipArchive(url: url)
                try zip.extractAll(to: dest)
                try expected.write(to: stamp, atomically: true, encoding: .utf8)
            }
            root = dest
        }
        let src = DirectorySource(root: root)
        let pkg = try EPUBPackage.load(src)
        let spine = pkg.spine.map { root.appendingPathComponent($0) }.filter { fm.fileExists(atPath: $0.path) }
        guard !spine.isEmpty else { throw ZipError.invalid }
        // TOC indices must refer to the filtered spine
        let pkgForTOC: EPUBPackage = {
            var p = pkg
            p.spine = spine.map { String($0.path.dropFirst(root.path.count + 1)) }
            return p
        }()
        return ReaderBook(root: root, spine: spine, toc: pkgForTOC.toc(src), language: pkg.language,
                          title: pkg.title.isEmpty ? url.deletingPathExtension().lastPathComponent : pkg.title)
    }

    static func ensureDownloaded(_ url: URL) throws {
        let fm = FileManager.default
        if fm.isUbiquitousItem(at: url) { try? fm.startDownloadingUbiquitousItem(at: url) }
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { _ in }
        if let err { throw err }
    }
}
