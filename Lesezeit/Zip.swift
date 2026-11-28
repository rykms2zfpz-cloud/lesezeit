import Foundation
import Compression

/// Something an EPUB's files can be read from: a zipped .epub or an unpacked folder.
protocol BookSource {
    func data(_ path: String) -> Data?
}

struct DirectorySource: BookSource {
    let root: URL
    func data(_ path: String) -> Data? {
        try? Data(contentsOf: root.appendingPathComponent(path))
    }
}

enum ZipError: Error { case invalid, unsupported }

/// Minimal read-only ZIP reader (stored + deflate), enough for EPUB files.
final class ZipArchive: BookSource {
    struct Entry { let name: String; let method: Int; let compressedSize: Int; let size: Int; let localOffset: Int }

    private let bytes: Data
    private(set) var entries: [String: Entry] = [:]
    private var lowercased: [String: String] = [:]

    init(url: URL) throws {
        bytes = try Data(contentsOf: url, options: .alwaysMapped)
        try parse()
    }

    private func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
    private func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }

    private func parse() throws {
        let n = bytes.count
        guard n >= 22 else { throw ZipError.invalid }
        var eocd = -1
        var i = n - 22
        let lower = max(0, n - 65_557)
        while i >= lower {
            if bytes[i] == 0x50, u32(i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.invalid }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        for _ in 0..<count {
            guard p + 46 <= n, u32(p) == 0x0201_4B50 else { break }
            let method = u16(p + 10), csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), elen = u16(p + 30), clen = u16(p + 32), loff = u32(p + 42)
            guard p + 46 + nlen <= n else { break }
            let nameData = bytes.subdata(in: (p + 46)..<(p + 46 + nlen))
            let name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            entries[name] = Entry(name: name, method: method, compressedSize: csize, size: usize, localOffset: loff)
            lowercased[name.lowercased()] = name
            p += 46 + nlen + elen + clen
        }
        if entries.isEmpty { throw ZipError.invalid }
    }

    func data(_ path: String) -> Data? {
        guard let e = entries[path] ?? lowercased[path.lowercased()].flatMap({ entries[$0] }) else { return nil }
        return read(e)
    }

    private func read(_ e: Entry) -> Data? {
        let lo = e.localOffset
        guard lo + 30 <= bytes.count, u32(lo) == 0x0403_4B50 else { return nil }
        let start = lo + 30 + u16(lo + 26) + u16(lo + 28)
        guard start + e.compressedSize <= bytes.count else { return nil }
        let comp = bytes.subdata(in: start..<(start + e.compressedSize))
        switch e.method {
        case 0: return comp
        case 8: return inflate(comp, size: e.size)
        default: return nil
        }
    }

    private func inflate(_ src: Data, size: Int) -> Data? {
        if size == 0 { return Data() }
        var dst = Data(count: size)
        let written = dst.withUnsafeMutableBytes { d in
            src.withUnsafeBytes { s in
                compression_decode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, size,
                                          s.bindMemory(to: UInt8.self).baseAddress!, src.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        if written < size { dst.count = written }
        return dst
    }

    /// Unpacks every file into `dir`, refusing paths that would escape it.
    func extractAll(to dir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, entry) in entries where !name.hasSuffix("/") {
            let parts = name.split(separator: "/").map(String.init).filter { $0 != ".." && $0 != "." && !$0.isEmpty }
            guard !parts.isEmpty, let data = read(entry) else { continue }
            let target = parts.reduce(dir) { $0.appendingPathComponent($1) }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target)
        }
    }
}
