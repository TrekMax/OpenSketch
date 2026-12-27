import Foundation
import OpenSketchCore
import zlib

/// One reader per import. Only requested ZIP members are inflated, never extracted.
final class SketchArchive {
    private struct Member {
        let header, size, compressed, method, flags, crc: Int
    }
    private let file: FileHandle
    private let url: URL
    private var members = [String: Member]()
    private var directory = 0
    private var legacy = false
    private let invalid = EditorError.invalid("Sketch 文件无效或缺少资源")

    init(_ url: URL) throws {
        self.url = url
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let length = values.fileSize, length <= 512 * 1024 * 1024 else {
            throw EditorError.invalid("Sketch 文件超过 512 MiB 或不是普通文件")
        }
        file = try FileHandle(forReadingFrom: url)
        guard length >= 22, try file.seekToEnd() == length else { throw invalid }
        let n = min(length, 65535 + 22)
        let tail = try bytes(at: length - n, count: n)
        guard let end = stride(from: n - 22, through: 0, by: -1).first(where: {
            tail.zip32($0) == 0x06054b50 && $0 + 22 + tail.zip16($0 + 20) == n
        }), tail.zip32(end + 4) == 0 else { throw invalid }
        let count = tail.zip16(end + 10), size = tail.zip32(end + 12)
        directory = tail.zip32(end + 16)
        // Leave ZIP64 and uncommon container extensions to the bounded system reader.
        guard count < 65535, directory != 0xffffffff, size != 0xffffffff else { legacy = true; return }
        guard tail.zip16(end + 8) == count, directory + size <= length - n + end else { throw invalid }
        guard size <= 8 * 1024 * 1024 else { legacy = true; return }
        let index = try bytes(at: directory, count: size)
        var i = 0
        for _ in 0..<count {
            guard i + 46 <= size, index.zip32(i) == 0x02014b50, index.zip16(i + 34) == 0 else { throw invalid }
            let start = i + 46, stop = start + index.zip16(i + 28)
            let next = stop + index.zip16(i + 30) + index.zip16(i + 32)
            guard next <= size else { throw invalid }
            if let name = String(data: index[start..<stop], encoding: .ascii) {
                guard members[name] == nil else { throw invalid }
                members[name] = Member(header: index.zip32(i + 42), size: index.zip32(i + 24),
                    compressed: index.zip32(i + 20), method: index.zip16(i + 10),
                    flags: index.zip16(i + 8), crc: index.zip32(i + 16))
            }
            i = next
        }
    }

    private func bytes(at offset: Int, count: Int) throws -> Data {
        if count == 0 { return Data() }
        try file.seek(toOffset: UInt64(offset))
        guard let data = try file.read(upToCount: count), data.count == count else { throw invalid }
        return data
    }

    func read(_ name: String, limit: Int) throws -> Data {
        guard limit > 0, name.range(of: #"\A(previews/preview\.png|meta\.json|document\.json|pages/[A-Za-z0-9_-]+\.json|images/[A-Za-z0-9_-]+(\.[A-Za-z0-9]+)?)\z"#,
                                    options: .regularExpression) != nil else {
            throw DocumentCodecError.invalidContent("Sketch reference")
        }
        if legacy { return try SketchFileInspector.systemRead(url, member: name, limit: limit) }
        guard let entry = members[name], entry.flags & 1 == 0 else { throw invalid }
        if entry.header == 0xffffffff || entry.size == 0xffffffff || entry.compressed == 0xffffffff ||
            (entry.method != 0 && entry.method != 8) {
            return try SketchFileInspector.systemRead(url, member: name, limit: limit)
        }
        guard entry.size <= limit else { throw DocumentCodecError.limitExceeded("Sketch entry") }
        guard entry.compressed - 65536 <= limit, entry.header + 30 <= directory else { throw invalid }
        let header = try bytes(at: entry.header, count: 30)
        let offset = entry.header + 30 + header.zip16(26) + header.zip16(28)
        guard header.zip32(0) == 0x04034b50, header.zip16(6) == entry.flags, header.zip16(8) == entry.method,
              offset + entry.compressed <= directory, header.zip16(26) == name.utf8.count,
              try bytes(at: entry.header + 30, count: name.utf8.count).elementsEqual(name.utf8) else { throw invalid }
        if entry.flags & 8 == 0 {
            guard header.zip32(14) == entry.crc, header.zip32(18) == entry.compressed,
                  header.zip32(22) == entry.size else { throw invalid }
        }
        let input = try bytes(at: offset, count: entry.compressed)
        let data = entry.method == 0 ? input : try unpack(input, size: entry.size)
        let actual = data.withUnsafeBytes { raw in crc32(0, raw.bindMemory(to: Bytef.self).baseAddress, uInt(raw.count)) }
        guard data.count == entry.size, actual == entry.crc else { throw invalid }
        return data
    }

    private func unpack(_ input: Data, size: Int) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw invalid }
        defer { inflateEnd(&stream) }
        var output = Data(count: max(1, size))
        let result = output.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                stream.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(src.count)
                stream.next_out = dst.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(dst.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard result == Z_STREAM_END, stream.total_in == input.count, stream.total_out == size else { throw invalid }
        return size == 0 ? Data() : output
    }
}

private extension Data {
    func zip16(_ position: Int) -> Int {
        Int(self[position]) | (Int(self[position + 1]) << 8)
    }
    func zip32(_ position: Int) -> Int {
        zip16(position) | (zip16(position + 2) << 16)
    }
}
