import Foundation
import OpenSketchCore
import Darwin

enum SketchFileInspector {
    static func inspect(_ url: URL) throws -> SketchMetadata {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 512 * 1024 * 1024 else { throw EditorError.invalid("Sketch 文件超过 512 MiB 或不是普通文件") }
        return try SketchMetadata.decode(read(url, member: "meta.json", limit: 1_048_576))
    }

    static func read(_ url: URL, member: String, limit: Int) throws -> Data {
        guard limit > 0, member.range(of: #"^(previews/preview\.png|meta\.json|document\.json|pages/[A-Za-z0-9_-]+\.json|images/[A-Za-z0-9_-]+(\.[A-Za-z0-9]+)?)$"#, options: .regularExpression) != nil,
              !member.contains("\n") else { throw DocumentCodecError.invalidContent("Sketch reference") }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); process.arguments = ["-p", url.path, member]
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        try process.run(); try? pipe.fileHandleForWriting.close()
        let fd = pipe.fileHandleForReading.fileDescriptor
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            try? pipe.fileHandleForReading.close()
        }
        var data = Data(), bytes = [UInt8](repeating: 0, count: 64 * 1024)
        var input = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        // This is the pipe's only reader. Wait for data or EOF without sleeping
        // between chunks, which can consume the timeout on large page JSON.
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw EditorError.invalid("Sketch 文件读取超时") }
            let ready = Darwin.poll(&input, 1, Int32(ceil(remaining * 1000)))
            if ready < 0 && errno == EINTR { continue }
            guard ready >= 0 else { throw EditorError.invalid("Sketch 文件读取失败") }
            guard ready > 0 else { throw EditorError.invalid("Sketch 文件读取超时") }
            let count = Darwin.read(fd, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw EditorError.invalid("Sketch 文件读取失败") }
            if count == 0 { break }
            guard data.count + count <= limit else { throw DocumentCodecError.limitExceeded("Sketch entry") }
            data.append(bytes, count: count)
        }
        while process.isRunning {
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw EditorError.invalid("Sketch 文件读取超时") }
            Thread.sleep(forTimeInterval: 0.001)
        }
        guard process.terminationStatus == 0 else { throw EditorError.invalid("Sketch 文件无效或缺少资源") }
        return data
    }
}
