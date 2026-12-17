import Foundation
import Compression

// MARK: - CRC32

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data {
            c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8)
        }
        return c ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func le16(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
    }

    mutating func le32(_ v: UInt32) {
        for shift in stride(from: 0, to: 32, by: 8) {
            append(UInt8((v >> UInt32(shift)) & 0xFF))
        }
    }
}

// MARK: - Запись ZIP (без сжатия)

struct ZipWriter {
    private struct Entry {
        let name: Data
        let crc: UInt32
        let size: UInt32
        let offset: UInt32
    }

    private var out = Data()
    private var entries: [Entry] = []

    mutating func add(_ name: String, _ data: Data) {
        let nameData = Data(name.utf8)
        let crc = CRC32.checksum(data)
        let offset = UInt32(out.count)

        out.le32(0x04034b50)
        out.le16(20)
        out.le16(0x0800)        // имена в UTF-8
        out.le16(0)             // без сжатия
        out.le16(0)
        out.le16(33)            // дата 1980-01-01
        out.le32(crc)
        out.le32(UInt32(data.count))
        out.le32(UInt32(data.count))
        out.le16(UInt16(nameData.count))
        out.le16(0)
        out.append(nameData)
        out.append(data)

        entries.append(Entry(name: nameData, crc: crc, size: UInt32(data.count), offset: offset))
    }

    func finish() -> Data {
        var result = out
        let cdOffset = UInt32(result.count)

        for e in entries {
            result.le32(0x02014b50)
            result.le16(20)
            result.le16(20)
            result.le16(0x0800)
            result.le16(0)
            result.le16(0)
            result.le16(33)
            result.le32(e.crc)
            result.le32(e.size)
            result.le32(e.size)
            result.le16(UInt16(e.name.count))
            result.le16(0)
            result.le16(0)
            result.le16(0)
            result.le16(0)
            result.le32(0)
            result.le32(e.offset)
            result.append(e.name)
        }

        let cdSize = UInt32(result.count) - cdOffset
        result.le32(0x06054b50)
        result.le16(0)
        result.le16(0)
        result.le16(UInt16(entries.count))
        result.le16(UInt16(entries.count))
        result.le32(cdSize)
        result.le32(cdOffset)
        result.le16(0)
        return result
    }
}

// MARK: - Чтение ZIP (store и deflate)

struct ZipEntry {
    let name: String
    let method: Int
    let compressedSize: Int
    let size: Int
    let localOffset: Int
}

struct ZipArchive {
    private let bytes: [UInt8]
    let entries: [ZipEntry]

    private static func u16(_ b: [UInt8], _ o: Int) -> Int {
        Int(b[o]) | (Int(b[o + 1]) << 8)
    }

    private static func u32(_ b: [UInt8], _ o: Int) -> Int {
        Int(b[o]) | (Int(b[o + 1]) << 8) | (Int(b[o + 2]) << 16) | (Int(b[o + 3]) << 24)
    }

    init?(data: Data) {
        let b = [UInt8](data)
        guard b.count >= 22 else { return nil }

        var eocd = -1
        var i = b.count - 22
        let lowest = max(0, b.count - 22 - 65535)
        while i >= lowest {
            if b[i] == 0x50 && b[i + 1] == 0x4b && b[i + 2] == 0x05 && b[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { return nil }

        let count = ZipArchive.u16(b, eocd + 10)
        var p = ZipArchive.u32(b, eocd + 16)
        var list: [ZipEntry] = []

        for _ in 0..<count {
            guard p + 46 <= b.count, ZipArchive.u32(b, p) == 0x02014b50 else { return nil }
            let method = ZipArchive.u16(b, p + 10)
            let csize = ZipArchive.u32(b, p + 20)
            let size = ZipArchive.u32(b, p + 24)
            let nlen = ZipArchive.u16(b, p + 28)
            let elen = ZipArchive.u16(b, p + 30)
            let clen = ZipArchive.u16(b, p + 32)
            let off = ZipArchive.u32(b, p + 42)
            guard p + 46 + nlen <= b.count else { return nil }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            list.append(ZipEntry(name: name, method: method, compressedSize: csize, size: size, localOffset: off))
            p += 46 + nlen + elen + clen
        }

        self.bytes = b
        self.entries = list
    }

    func read(_ e: ZipEntry) -> Data? {
        let o = e.localOffset
        guard o + 30 <= bytes.count, ZipArchive.u32(bytes, o) == 0x04034b50 else { return nil }
        let start = o + 30 + ZipArchive.u16(bytes, o + 26) + ZipArchive.u16(bytes, o + 28)
        let end = start + e.compressedSize
        guard start <= end, end <= bytes.count else { return nil }

        if e.method == 0 {
            return Data(bytes[start..<end])
        }
        guard e.method == 8 else { return nil }
        if e.size == 0 { return Data() }

        let src = Array(bytes[start..<end])
        guard !src.isEmpty else { return nil }
        var out = [UInt8](repeating: 0, count: e.size)
        let total = e.size
        let n: Int = src.withUnsafeBufferPointer { sp in
            out.withUnsafeMutableBufferPointer { dp in
                compression_decode_buffer(dp.baseAddress!, total, sp.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == e.size else { return nil }
        return Data(out)
    }

    /// Все файлы архива (без папок и системного мусора macOS).
    /// Если какой-то файл прочитать не удалось, он попадает в `failed`, а не пропадает молча.
    func filesChecked() -> (files: [(path: String, data: Data)], failed: [String]) {
        var result: [(path: String, data: Data)] = []
        var failed: [String] = []
        for e in entries {
            if e.name.hasSuffix("/") { continue }
            if e.name.hasPrefix("__MACOSX/") || e.name.hasSuffix(".DS_Store") { continue }
            if let d = read(e) {
                result.append((e.name, d))
            } else {
                failed.append(e.name)
            }
        }
        return (result, failed)
    }

    func files() -> [(path: String, data: Data)] {
        filesChecked().files
    }
}
