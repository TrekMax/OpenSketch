import Foundation
import Testing

struct ReleasePackagingTests {
    private func execute(_ command: String, _ arguments: [String], root: URL,
                         environment: [String: String] = [:]) throws -> (Int32, String) {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: command)
        task.arguments = arguments
        task.currentDirectoryURL = root
        task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(),
                            "TMPDIR": NSTemporaryDirectory()]
        task.environment?.merge(environment) { _, new in new }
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

    @Test func signedDiskImagesNeverFallBackToAdHocSigning() throws {
        let root = try TestPaths.repositoryRoot()
        let output = root.appendingPathComponent("build/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        let result = try execute("/bin/bash", ["scripts/package-release.sh", "signed-dmg", output.path, "v0.4.0"],
                                 root: root, environment: ["APPLE_TEAM_ID": "A123456789"])
        #expect(result.0 != 0 && result.1.contains("MACOS_P12_BASE64"), "\(result.1)")
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_UNIVERSAL2"] == "1"),
          arguments: ["Success", "EmptyList", "NotVisible", "WrongTeam", "Duplicate", "SignFailed", "ImportFailed"])
    func signingIdentityIsVisibleToCodesignAndKeychainsAreRestored(scenario: String) throws {
        let root = try TestPaths.repositoryRoot()
        let app = try #require(Bundle(url: root.appendingPathComponent("build/OpenSketch.app")))
        let version = try #require(app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let files = FileManager.default
        let temp = root.appendingPathComponent("build/Signing test \(UUID().uuidString)")
        try files.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temp) }
        let original = scenario == "EmptyList" ? "" : "/Users/Test User/login.keychain-db\n/test/other.keychain-db\n"
        let list = temp.appendingPathComponent("list")
        try Data(original.utf8).write(to: list)
        // A scoped lookup can succeed even when the runner's search list cannot resolve the signer.
        let stub = #"""
        #!/bin/bash
        set -eu
        cd "$RUNNER_TEMP"
        hash=0123456789ABCDEF0123456789ABCDEF01234567
        visible() { [[ "$CASE" != NotVisible ]] && grep -Fxq "$(cat created)" list; }
        case "$(basename "$0")" in
            security)
                case "$1" in
                    list-keychains)
                        [[ "$2 $3" == "-d user" ]]
                        if [[ "$#" == 3 ]]; then
                            while IFS= read -r item; do echo "    \"$item\""; done < list
                        else
                            [[ "$4" == -s ]]
                            shift 4
                            for item in "$@"; do echo "$item"; done > list
                        fi ;;
                    create-keychain) echo "${!#}" > created; touch "${!#}" ;;
                    set-keychain-settings|unlock-keychain|set-key-partition-list) ;;
                    import) echo "$2" > imported; [[ "$CASE" != ImportFailed ]] ;;
                    find-identity)
                        if [[ "${!#}" != "$(cat created)" ]] && ! visible; then exit 0; fi
                        echo '  1) 0000000000000000000000000000000000000000 "Apple Development: Example (A123456789)"'
                        echo '  2) 1111111111111111111111111111111111111111 "Developer ID Application: Other (B123456789)"'
                        if [[ "$CASE" != WrongTeam ]]; then
                            echo "  3) $hash \"Developer ID Application: Example (A123456789)\""
                        fi
                        if [[ "$CASE" == Duplicate ]]; then
                            echo '  4) 2222222222222222222222222222222222222222 "Developer ID Application: Example (A123456789)"'
                        fi ;;
                    delete-keychain) [[ "$2" == "$(cat created)" ]]; touch deleted ;;
                    *) exit 2 ;;
                esac ;;
            codesign)
                if [[ "$1" == --verify ]]; then exit 0; fi
                echo "${!#}" >> attempts
                visible || { echo "$hash: no identity found" >&2; exit 1; }
                [[ " $* " == *" --sign $hash "* && " $* " == *" --timestamp "* ]] || exit 2
                [[ "${!#}" != *.app || " $* " == *" --options runtime "* ]] || exit 2
                [[ "$CASE" != SignFailed ]] ;;
            hdiutil) if [[ "$1" == create ]]; then touch "${!#}"; fi ;;
        esac
        """#
        for tool in ["security", "codesign", "hdiutil"] {
            let url = temp.appendingPathComponent(tool)
            try Data(stub.utf8).write(to: url)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        let output = temp.appendingPathComponent("assets")
        let result = try execute("/bin/bash", ["scripts/package-release.sh", "signed-dmg", output.path, "v\(version)"],
            root: root, environment: ["PATH": "\(temp.path):/usr/bin:/bin", "RUNNER_TEMP": temp.path, "CASE": scenario,
                                      "APPLE_TEAM_ID": "A123456789", "MACOS_P12_BASE64": "ZHVtbXk=",
                                      "MACOS_P12_PASSWORD": "fake-password"])
        let success = scenario == "Success" || scenario == "EmptyList"
        #expect((result.0 == 0) == success, "\(result.1)")
        #expect(!result.1.contains("fake-password") && !result.1.contains("ZHVtbXk="))
        #expect(try String(contentsOf: list, encoding: .utf8) == original)
        #expect(files.fileExists(atPath: temp.appendingPathComponent("deleted").path))
        for record in ["created", "imported"] {
            let path = try String(contentsOf: temp.appendingPathComponent(record), encoding: .utf8)
            #expect(!files.fileExists(atPath: path.trimmingCharacters(in: .newlines)))
        }
        let log = try? String(contentsOf: temp.appendingPathComponent("attempts"), encoding: .utf8)
        #expect((log?.split(separator: "\n").count ?? 0) == (success ? 4 : scenario == "SignFailed" ? 1 : 0))
        let expected = ["arm64", "universal2"].map { "OpenSketch-\(version)-\($0).dmg" }
        #expect(try files.contentsOfDirectory(atPath: output.path).sorted() == (success ? expected : []))
        if scenario == "NotVisible" { #expect(result.1.contains("search list")) }
    }

    @Test(arguments: ["Accepted", "Invalid", "Timeout", "BadTicket", "Unsigned", "MissingKey", "MissingUniversal"])
    func onlyFullyNotarizedImagesGetFinalChecksums(scenario: String) throws {
        let root = try TestPaths.repositoryRoot()
        let files = FileManager.default
        let temp = root.appendingPathComponent("build/Notary test \(UUID().uuidString)")
        try files.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temp) }
        let version = try execute("/usr/bin/plutil", ["-extract", "CFBundleShortVersionString", "raw",
                                                       "Resources/Info.plist"], root: root)
        try #require(version.0 == 0)
        let number = version.1.trimmingCharacters(in: .whitespacesAndNewlines)
        let images = ["arm64", "universal2"].map { "OpenSketch-\(number)-\($0).dmg" }
        for name in images {
            if scenario == "MissingUniversal" && name.hasSuffix("-universal2.dmg") { continue }
            try Data(name.utf8).write(to: temp.appendingPathComponent(name))
        }
        // Only the second image fails. A partial success must never produce a release manifest.
        let stub = #"""
        #!/bin/bash
        set -eu
        case "$(basename "$0")" in
            codesign) [[ "$CASE" != Unsigned ]] ;;
            hdiutil|spctl) exit 0 ;;
            xcrun)
                case "$1 $2" in
                    "notarytool submit")
                        echo "$3" >> "$RUNNER_TEMP/submissions"
                        if [[ "$3" == *-universal2.dmg ]]; then
                            [[ "$CASE" != Timeout ]] || exit 1
                            if [[ "$CASE" == Invalid ]]; then
                                echo '{"id":"test","status":"Invalid"}'
                                exit 0
                            fi
                        fi
                        echo '{"id":"test","status":"Accepted"}' ;;
                    "notarytool log") echo '{"issues":[]}' ;;
                    "stapler staple") echo ticket >> "$3" ;;
                    "stapler validate") [[ "$CASE" != BadTicket || "$3" != *-universal2.dmg ]] ;;
                    *) exit 2 ;;
                esac ;;
        esac
        """#
        for tool in ["xcrun", "codesign", "hdiutil", "spctl"] {
            let url = temp.appendingPathComponent(tool)
            try Data(stub.utf8).write(to: url)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        let result = try execute("/bin/bash", ["scripts/notarize-dmgs.sh", temp.path, "v\(number)"], root: root,
            environment: ["PATH": "\(temp.path):/usr/bin:/bin", "RUNNER_TEMP": temp.path, "CASE": scenario,
                          "APPLE_TEAM_ID": "A123456789", "ASC_KEY_ID": "ABCDEFGHIJ",
                          "ASC_ISSUER_ID": "12345678-1234-1234-1234-123456789abc",
                          "ASC_KEY_BASE64": scenario == "MissingKey" ? "" : Data("fake".utf8).base64EncodedString()])
        let manifest = temp.appendingPathComponent("SHA256SUMS")
        let log = temp.appendingPathComponent("submissions")
        let remaining = try files.contentsOfDirectory(atPath: temp.path)
        #expect(!remaining.contains { $0.hasPrefix("notary.") || $0.hasSuffix(".p8") })
        if scenario == "Accepted" {
            try #require(result.0 == 0, "\(result.1)")
            let submitted = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
            #expect(submitted == images)
            let sums = try execute("/usr/bin/shasum", ["-a", "256"] + images, root: temp)
            #expect(try String(contentsOf: manifest, encoding: .utf8) == sums.1)
            for image in images {
                #expect(try String(contentsOf: temp.appendingPathComponent(image), encoding: .utf8) == image + "ticket\n")
            }
        } else {
            #expect(result.0 != 0 && !files.fileExists(atPath: manifest.path))
            if ["Unsigned", "MissingKey", "MissingUniversal"].contains(scenario) {
                #expect(!files.fileExists(atPath: log.path))
            } else {
                let submitted = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
                #expect(submitted.count == 2)
            }
        }
    }

    @Test(arguments: ["Matching", "Moved", "Missing", "Existing"])
    func releaseDraftRequiresTheTestedTagCommit(scenario: String) throws {
        let root = try TestPaths.repositoryRoot()
        let files = FileManager.default
        let temp = root.appendingPathComponent("build/Draft test \(UUID().uuidString)")
        try files.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temp) }

        // Run the actual draft step without a token or a network connection.
        let extract = #"""
        steps = YAML.safe_load(File.read(ARGV[0])).fetch("jobs").fetch("draft").fetch("steps")
        print steps.find { |s| s["working-directory"] == "delivery" }.fetch("run")
        """#
        let step = try execute("/usr/bin/ruby", ["--disable-gems", "-ryaml", "-e", extract,
                                                ".github/workflows/ci.yml"], root: root)
        try #require(step.0 == 0, "\(step.1)")
        let setup = #"""
        sha256sum() { shasum -a 256 "$@"; }
        echo arm64 > OpenSketch-0.4.0-arm64.dmg
        echo universal > OpenSketch-0.4.0-universal2.dmg
        sha256sum OpenSketch-*.dmg > SHA256SUMS
        gh() {
            case "$1 $2" in
                "api repos/example/project/commits/tags/v0.4.0")
                    echo "No commit found for SHA: tags/v0.4.0 (HTTP 422)" >&2
                    return 1 ;;
                "api repos/example/project/commits/refs/tags/v0.4.0")
                    [[ "$3 $4" == "--jq .sha" ]] || return 2
                    if [[ "$CASE" == Missing ]]; then echo "HTTP 404" >&2; return 1; fi
                    if [[ "$CASE" == Moved ]]; then echo moved; else echo "$GITHUB_SHA"; fi ;;
                "api --paginate")
                    if [[ "$CASE" == Existing ]]; then echo '[{"tag_name":"v0.4.0","id":42}]'; else echo '[]'; fi ;;
                "release create") printf '%s\n' "$@" >> calls ;;
                *) echo "Unexpected gh command: $*" >&2; return 2 ;;
            esac
        }
        """#
        let result = try execute("/bin/bash", ["-eo", "pipefail", "-c", setup + "\n" + step.1], root: temp,
            environment: ["CASE": scenario, "GITHUB_REPOSITORY": "example/project",
                          "GITHUB_REF_NAME": "v0.4.0", "GITHUB_REF": "refs/tags/v0.4.0",
                          "GITHUB_SERVER_URL": "https://github.com", "GITHUB_SHA": String(repeating: "a", count: 40)])
        let calls = temp.appendingPathComponent("calls")
        if scenario == "Matching" {
            try #require(result.0 == 0, "\(result.1)")
            let args = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n")
            #expect(args.prefix(3) == ["release", "create", "v0.4.0"])
            #expect(args.filter { $0 == "create" }.count == 1)
            #expect(args.contains("--draft") && args.contains("--prerelease") && args.contains("--verify-tag"))
            #expect(args.suffix(3) == ["OpenSketch-0.4.0-arm64.dmg", "OpenSketch-0.4.0-universal2.dmg", "SHA256SUMS"])
        } else {
            #expect(result.0 != 0 && !files.fileExists(atPath: calls.path), "\(result.1)")
            if scenario == "Moved" { #expect(result.1.contains("no longer points")) }
            if scenario == "Missing" { #expect(result.1.contains("HTTP 404")) }
            if scenario == "Existing" { #expect(result.1.contains("already exists")) }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_UNIVERSAL2"] == "1"),
          arguments: ["universal2", "native"], ["apple", "out"])
    func intelBuildRequestsOneUniversalProduct(target: String, backend: String) throws {
        let root = try TestPaths.repositoryRoot()
        let files = FileManager.default
        let temp = root.appendingPathComponent("build/Build test \(UUID().uuidString)")
        let tools = temp.appendingPathComponent("scripts")
        try files.createDirectory(at: tools, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temp) }
        for script in ["build.sh", "macos-sdk.sh", "opensketch-mcp.py"] {
            try files.copyItem(at: root.appendingPathComponent("scripts/\(script)"), to: tools.appendingPathComponent(script))
        }
        try files.createSymbolicLink(at: temp.appendingPathComponent("Resources"),
                                     withDestinationURL: root.appendingPathComponent("Resources"))
        // Model each SwiftPM backend's handoff to clang, then link a real, tiny Mach-O.
        let contents = root.appendingPathComponent("build/OpenSketch.app/Contents")
        let products = temp.appendingPathComponent(".build/universal2/\(backend)/Products/Release")
        try files.createDirectory(at: products, withIntermediateDirectories: true)
        let bundle = "OpenSketch_OpenSketchUI.bundle"
        try files.copyItem(at: contents.appendingPathComponent("Resources/\(bundle)"), to: products.appendingPathComponent(bundle))
        let swift = #"""
        #!/bin/bash
        set -eu
        if [[ " $* " == *" --show-bin-path "* ]]; then echo "$PRODUCTS"; exit 0; fi
        echo build >> invocations
        # Reproduce the incorrect SDK recorded when the explicit linker flags are missing.
        flags=(-mmacosx-version-min=15.0 -Wl,-platform_version,macos,15.0,15.0)
        while (( $# )); do
            case "$1" in
                --arch) flags+=(-arch "$2"); shift ;;
                --sdk) flags+=(-isysroot "$2"); shift ;;
                -Xlinker)
                    # XCBuild forwards values verbatim. Swift Build wraps them for clang.
                    if [[ "$BACKEND" == out ]]; then flags+=(-Xlinker); fi
                    flags+=("$2"); shift ;;
            esac
            shift
        done
        echo 'int main(void) { return 0; }' > main.c
        xcrun clang "${flags[@]}" main.c -o "$PRODUCTS/OpenSketch"
        """#
        for (name, source) in ["swift": swift, "uname": "#!/bin/bash\necho x86_64\n"] {
            let url = tools.appendingPathComponent(name)
            try Data(source.utf8).write(to: url)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        let result = try execute("/bin/bash", ["scripts/build.sh", "release", target], root: temp,
                                 environment: ["PATH": "\(tools.path):/usr/bin:/bin", "PRODUCTS": products.path, "BACKEND": backend])
        try #require(result.0 == 0, "\(result.1)")
        #expect(try String(contentsOf: temp.appendingPathComponent("invocations"), encoding: .utf8) == "build\n")

        let sdk = try execute("/usr/bin/xcrun", ["--sdk", "macosx", "--show-sdk-version"], root: temp)
        try #require(sdk.0 == 0, "\(sdk.1)")
        try checkUniversalProduct(root: temp, expectedSDK: sdk.1.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_RELEASE"] == "1"))
    func packagingRejectsIntelOnlyInputs() throws {
        let root = try TestPaths.repositoryRoot()
        let files = FileManager.default
        let temp = root.appendingPathComponent("build/Intel input \(UUID().uuidString)")
        try files.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temp) }
        let tool = temp.appendingPathComponent("lipo")
        try Data("#!/bin/bash\necho x86_64\n".utf8).write(to: tool)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let result = try execute("/bin/bash", ["scripts/package-release.sh", "local", temp.path], root: root,
                                 environment: ["PATH": "\(temp.path):/usr/bin:/bin"])
        #expect(result.0 != 0 && result.1.contains("universal2"), "\(result.1)")
        #expect(try files.contentsOfDirectory(atPath: temp.path) == ["lipo"])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_UNIVERSAL2"] == "1"))
    func universalReleaseTargetsBothMacArchitectures() throws {
        try checkUniversalProduct(root: TestPaths.repositoryRoot())
    }

    private func checkUniversalProduct(root: URL, expectedSDK: String? = nil) throws {
        let binary = "build/OpenSketch.app/Contents/MacOS/OpenSketch"
        let list = try execute("/usr/bin/lipo", ["-archs", binary], root: root)
        try #require(list.0 == 0, "\(list.1)")
        let expected: Set<String> = ["arm64", "x86_64"]
        #expect(Set(list.1.split(whereSeparator: \.isWhitespace).map(String.init)) == expected)
        for arch in expected {
            let info = try execute("/usr/bin/vtool", ["-arch", arch, "-show-build", binary], root: root)
            try #require(info.0 == 0, "\(info.1)")
            let fields = info.1.split(separator: "\n").map { $0.split(separator: " ") }
            #expect(fields.contains(["minos", "15.0"]))
            let sdk = try #require(fields.first { $0.first == "sdk" }?.last)
            #expect((Int(sdk.prefix(while: \.isNumber)) ?? 0) >= 26)
            if let expectedSDK { #expect(String(sdk) == expectedSDK) }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_UNIVERSAL2"] == "1"))
    func diskImagesShipOnlyAppleSiliconAndUniversalDownloads() throws {
        let root = try TestPaths.repositoryRoot()
        let app = try #require(Bundle(url: root.appendingPathComponent("build/OpenSketch.app")))
        let version = try #require(app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let temp = root.appendingPathComponent("build/DMG 测试 \(UUID().uuidString)")
        let files = FileManager.default
        defer { try? files.removeItem(at: temp) }
        let command = ["scripts/package-release.sh", "dmg", temp.path]
        let bad = try execute("/bin/bash", command + ["v\(version)-beta"], root: root)
        #expect(bad.0 != 0 && bad.1.contains("v\(version)"))
        #expect(((try? files.contentsOfDirectory(atPath: temp.path)) ?? []).isEmpty)
        let build = try execute("/bin/bash", command + ["v\(version)"], root: root)
        try #require(build.0 == 0, "\(build.1)")
        let images = ["arm64", "universal2"].map { "OpenSketch-\(version)-\($0).dmg" }
        let outputs = try files.contentsOfDirectory(atPath: temp.path)
        #expect(Set(outputs) == Set(images + ["SHA256SUMS"]))
        let sums = try execute("/usr/bin/shasum", ["-a", "256"] + images, root: temp)
        try #require(sums.0 == 0)
        let manifest = try String(contentsOf: temp.appendingPathComponent("SHA256SUMS"), encoding: .utf8)
        #expect(sums.1 == manifest)
        for image in images {
            let verify = try execute("/usr/bin/hdiutil", ["verify", image], root: temp)
            #expect(verify.0 == 0, "\(verify.1)")
        }
        let mounted = try execute("/bin/bash", ["scripts/verify-dmgs.sh", temp.path, temp.appendingPathComponent("smoke").path], root: root)
        #expect(mounted.0 == 0, "\(mounted.1)")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_RELEASE"] == "1"))
    func rejectsFinderMetadataOnTheMountedAppBeforeCopying() throws {
        let root = try TestPaths.repositoryRoot()
        let files = FileManager.default
        let temp = root.appendingPathComponent("build/DMG metadata \(UUID().uuidString)")
        try files.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temp) }
        let app = try #require(Bundle(url: root.appendingPathComponent("build/OpenSketch.app")))
        let version = try #require(app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let images = ["arm64", "universal2"].map { "OpenSketch-\(version)-\($0).dmg" }
        for name in images {
            try Data(name.utf8).write(to: temp.appendingPathComponent(name))
        }
        let sums = try execute("/usr/bin/shasum", ["-a", "256"] + images, root: temp)
        try #require(sums.0 == 0)
        try Data(sums.1.utf8).write(to: temp.appendingPathComponent("SHA256SUMS"))

        // Simulate only the mount. Reproduce the icon location written by makehybrid
        // into the HFS+ catalog, then let macOS codesign inspect the real signed app.
        let mount = #"""
        #!/bin/bash
        set -eu
        case "$1" in
            attach)
                while [[ "$1" != -mountpoint ]]; do shift; done
                ln -s /Applications "$2/Applications"
                ditto build/OpenSketch.app "$2/OpenSketch.app"
                xattr -wx com.apple.FinderInfo 00000000000000000000ffffffff000000000000000000000000000000000000 "$2/OpenSketch.app"
                ;;
            detach) mv "$2" "$RUNNER_TEMP/detached" ;;
            *) exit 2 ;;
        esac
        """#
        let tool = temp.appendingPathComponent("hdiutil")
        try Data(mount.utf8).write(to: tool)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let result = try execute("/bin/bash", ["scripts/verify-dmgs.sh", temp.path, temp.appendingPathComponent("smoke").path],
                                 root: root, environment: ["PATH": "\(temp.path):/usr/bin:/bin", "RUNNER_TEMP": temp.path])
        #expect(result.0 != 0 && result.1.contains("com.apple.FinderInfo"), "\(result.1)")
        #expect(!files.fileExists(atPath: temp.appendingPathComponent("smoke/arm64/OpenSketch.app").path))
        #expect(files.fileExists(atPath: temp.appendingPathComponent("detached").path))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_RELEASE"] == "1"))
    func releaseTagMustMatchThePackagedVersion() throws {
        let root = try TestPaths.repositoryRoot()
        let app = try #require(Bundle(url: root.appendingPathComponent("build/OpenSketch.app")))
        let version = try #require(app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let temp = root.appendingPathComponent("build/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        let otherVersion = version == "0.0.0" ? "v0.0.1" : "v0.0.0"
        for tag in [otherVersion, "v\(version).1", "v\(version)-beta", version, ""] {
            let result = try execute("/bin/bash", ["scripts/package-release.sh", "local", temp.path, tag], root: root)
            #expect(result.0 != 0 && result.1.contains("v\(version)"), "Unexpected result for \(tag)")
            let files = (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? []
            #expect(files.isEmpty)
        }
        let valid = try execute("/bin/bash", ["scripts/package-release.sh", "local", temp.path, "v\(version)"], root: root)
        try #require(valid.0 == 0, "\(valid.1)")
        let files = try FileManager.default.contentsOfDirectory(atPath: temp.path)
        #expect(files.contains { $0.hasPrefix("OpenSketch-\(version)-") && $0.hasSuffix("-local.zip") })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_RELEASE"] == "1"))
    func packagingRejectsSignedReleaseLinkedAgainstLegacySDK() throws {
        let root = try TestPaths.repositoryRoot()
        let temp = root.appendingPathComponent("build/\(UUID().uuidString)")
        let files = FileManager.default
        defer { try? files.removeItem(at: temp) }
        try files.createDirectory(at: temp.appendingPathComponent("build"), withIntermediateDirectories: true)
        for path in ["scripts", "Resources", "LICENSE", "THIRD_PARTY_NOTICES.md", "build/OpenSketch.app"] {
            try files.copyItem(at: root.appendingPathComponent(path), to: temp.appendingPathComponent(path))
        }
        // Reproduce the old SwiftPM output in a disposable copy, keeping the deployment target at 15.
        let app = "build/OpenSketch.app"
        let executable = app + "/Contents/MacOS/OpenSketch"
        let legacy = try execute("/usr/bin/vtool", ["-set-build-version", "macos", "15.0", "15.0",
            "-replace", "-output", "legacy", executable], root: temp)
        try #require(legacy.0 == 0, "\(legacy.1)")
        try files.removeItem(at: temp.appendingPathComponent(executable))
        try files.moveItem(at: temp.appendingPathComponent("legacy"), to: temp.appendingPathComponent(executable))
        let sign = try execute("/usr/bin/codesign", ["--force", "--sign", "-", app], root: temp)
        try #require(sign.0 == 0, "\(sign.1)")
        let result = try execute("/bin/bash", ["scripts/package-release.sh", "local"], root: temp)
        #expect(result.0 != 0)
        #expect(result.1.contains("Liquid Glass"), "\(result.1)")
        let outputs = try files.subpathsOfDirectory(atPath: temp.path)
        #expect(!outputs.contains { $0.hasSuffix(".zip") })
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
        let executable = try #require(installed.executableURL)
        let metadata = try execute("/usr/bin/vtool", ["-show-build", executable.path], root: root)
        try #require(metadata.0 == 0, "\(metadata.1)")
        let fields = metadata.1.split(separator: "\n").map { $0.split(separator: " ") }
        let sdks = fields.filter { $0.first == "sdk" }
        #expect(!sdks.isEmpty)
        #expect(sdks.allSatisfy { $0.count == 2 && (Int($0[1].prefix(while: \.isNumber)) ?? 0) >= 26 })
        #expect(fields.contains(["minos", "15.0"]))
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

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_TEST_RELEASE"] == "1"))
    func standaloneInstallerUpgradesSameVersionAndRollsBackFailedLaunch() throws {
        let root = try TestPaths.repositoryRoot()
        let temp = root.appendingPathComponent("build/安装测试 \(UUID().uuidString)")
        let files = FileManager.default
        defer { try? files.removeItem(at: temp) }
        try files.createDirectory(at: temp, withIntermediateDirectories: true)
        let package = try execute("/bin/bash", ["scripts/package-release.sh", "local", temp.path], root: root)
        try #require(package.0 == 0, "\(package.1)")
        let installer = temp.appendingPathComponent("Install-OpenSketch.command")
        try #require(files.isExecutableFile(atPath: installer.path))
        // Keep just the .command, move it, and launch from another working directory.
        let moved = temp.appendingPathComponent("独立 安装.command")
        try files.moveItem(at: installer, to: moved)
        for url in try files.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
            where url.lastPathComponent != moved.lastPathComponent { try files.removeItem(at: url) }
        let check = try execute(moved.path, ["--check"], root: root)
        try #require(check.0 == 0, "\(check.1)")

        let destination = temp.appendingPathComponent("Applications")
        let backups = temp.appendingPathComponent("Backups")
        let target = destination.appendingPathComponent("OpenSketch.app")
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        // Exercise the real file transaction without addressing LaunchServices or the system folder.
        func run(_ scenario: String, script: URL? = nil) throws -> (Int32, String) {
            let transaction = #"""
            source "$1"
            request_quit() { [[ "$scenario" != cancel ]]; }
            app_state() { echo stopped; }
            launch_app() { [[ "$scenario" != fail ]]; }
            scenario="$4"
            install_release "$2" "$3"
            """#
            return try execute("/bin/bash", ["-c", transaction, "_", (script ?? moved).path,
                destination.path, backups.path, scenario], root: root)
        }
        func backupList() throws -> [URL] {
            if !files.fileExists(atPath: backups.path) { return [] }
            return try files.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
        }
        let fresh = try run("ok")
        try #require(fresh.0 == 0, "\(fresh.1)")
        let lock = destination.appendingPathComponent(".OpenSketch.install.lock")
        #expect(!files.fileExists(atPath: lock.path), "\(fresh.1)")
        #expect(try backupList().isEmpty)
        let marker = "Contents/Resources/old-release.txt"
        try Data("old".utf8).write(to: target.appendingPathComponent(marker))
        let sign = try execute("/usr/bin/codesign", ["--force", "--sign", "-", target.path], root: root)
        try #require(sign.0 == 0, "\(sign.1)")
        let cancel = try run("cancel")
        #expect(cancel.0 != 0 && cancel.1.contains("未替换应用"), "\(cancel.1)")
        #expect(!files.fileExists(atPath: lock.path), "\(cancel.1)")
        #expect(files.fileExists(atPath: target.appendingPathComponent(marker).path))
        let failed = try run("fail")
        #expect(failed.0 != 0 && failed.1.contains("已恢复旧版"), "\(failed.1)")
        #expect(!files.fileExists(atPath: lock.path), "\(failed.1)")
        #expect(files.fileExists(atPath: target.appendingPathComponent(marker).path))
        let update = try run("ok")
        try #require(update.0 == 0, "\(update.1)")
        #expect(!files.fileExists(atPath: target.appendingPathComponent(marker).path))
        let copies = try backupList()
        #expect(copies.contains { files.fileExists(atPath: $0.appendingPathComponent("OpenSketch.app/" + marker).path) })
        #expect(try run("ok").0 == 0)
        #expect(try backupList().count == copies.count)
        #expect(try execute("/usr/bin/codesign", ["--verify", "--strict", "--deep", target.path], root: root).0 == 0)

        let corrupted = temp.appendingPathComponent("corrupt.command")
        var contents = try Data(contentsOf: moved)
        let start = try #require(contents.range(of: Data("# OPENSKETCH_PAYLOAD\n".utf8))?.upperBound)
        contents[start] = contents[start] == 65 ? 66 : 65
        try contents.write(to: corrupted)
        let bad = try execute("/bin/bash", [corrupted.path, "--check"], root: temp)
        #expect(bad.0 != 0 && bad.1.contains("SHA-256"))

        let other = temp.appendingPathComponent("real.app")
        try files.moveItem(at: target, to: other)
        try files.createSymbolicLink(at: target, withDestinationURL: other)
        #expect(try run("ok").0 != 0)
        #expect(try files.destinationOfSymbolicLink(atPath: target.path) == other.path)
        try files.removeItem(at: target)
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        #expect(try run("ok").0 != 0)
        #expect(try files.contentsOfDirectory(atPath: target.path).isEmpty)
    }
}
