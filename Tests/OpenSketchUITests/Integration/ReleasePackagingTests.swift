import Foundation
import Testing

struct ReleasePackagingTests {
    private func execute(_ command: String, _ arguments: [String], root: URL) throws -> (Int32, String) {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: command)
        task.arguments = arguments
        task.currentDirectoryURL = root
        task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory()]
        task.standardOutput = pipe
        task.standardError = pipe
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (task.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    @Test func productionWithoutCredentialsStopsBeforeDistribution() throws {
        let root = try TestPaths.repositoryRoot()
        let result = try execute("/bin/bash", ["scripts/package-release.sh", "production"], root: root)
        #expect(result.0 != 0)
        #expect(result.1.contains("DEVELOPER_ID_APPLICATION"))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_RELEASE"] == "1"))
    func localArchiveInstallsAndRefusesToReplaceExistingApplication() throws {
        let root = try TestPaths.repositoryRoot()
        let temp = root.appendingPathComponent("build/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let result = try execute("/bin/bash", ["scripts/package-release.sh", "local", temp.path], root: root)
        try #require(result.0 == 0, "\(result.1)")
        let products = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
        let zip = try #require(products.first { $0.pathExtension == "zip" })
        #expect(zip.lastPathComponent.contains("local"))
        #expect(try execute("/usr/bin/shasum", ["-a", "256", "-c", zip.lastPathComponent + ".sha256"], root: temp).0 == 0)
        let dest = temp.appendingPathComponent("Applications")
        let args = ["scripts/install-local.sh", zip.path, dest.path]
        let install = try execute("/bin/bash", args, root: root)
        try #require(install.0 == 0, "\(install.1)")
        let app = dest.appendingPathComponent("OpenSketch.app")
        let installed = try #require(Bundle(url: app))
        #expect(installed.object(forInfoDictionaryKey: "OpenSketchConfiguration") as? String == "release")
        let resources = try #require(installed.url(forResource: "OpenSketch_OpenSketchUI", withExtension: "bundle"))
        let catalogs = try FileManager.default.subpathsOfDirectory(atPath: resources.path)
            .filter { $0.hasSuffix("/Localizable.strings") }
        #expect(catalogs.count == 2)
        let bundle = try #require(Bundle(url: resources))
        let svg = try #require(bundle.url(forResource: "AppIcon", withExtension: "svg"))
        #expect(try svg.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
        #expect(try Data(contentsOf: svg) == Data(contentsOf: root.appendingPathComponent("Resources/AppIcon/AppIcon.svg")))
        for (language, expected) in [("en", "Diagnostic Report"), ("zh-Hans", "诊断报告")] {
            let url = try #require(bundle.url(forResource: language, withExtension: "lproj"))
            let catalog = try #require(Bundle(url: url))
            #expect(catalog.localizedString(forKey: "诊断报告", value: "missing", table: nil) == expected)
        }
        #expect(try execute("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], root: root).0 == 0)
        #expect(try execute("/bin/bash", args, root: root).0 != 0)
        #expect(FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/OpenSketch").path))
        try Data("corrupt".utf8).write(to: zip)
        let other = temp.appendingPathComponent("other")
        let corrupt = try execute("/bin/bash", ["scripts/install-local.sh", zip.path, other.path], root: root)
        #expect(corrupt.0 != 0)
        #expect(corrupt.1.contains("checksum mismatch"))
        #expect(!FileManager.default.fileExists(atPath: other.appendingPathComponent("OpenSketch.app").path))
    }
}
