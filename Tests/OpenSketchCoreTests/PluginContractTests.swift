import Foundation
import Testing
@testable import OpenSketchCore

struct PluginContractTests {
    @Test func legacyManifestWithoutProvenanceStillDecodes() throws {
        let data = Data(#"{"id":"org.example.old","name":"Old","version":"1.0.0","apiVersion":1,"kind":"exporter","capabilities":["export"],"fileTypes":[]}"#.utf8)
        let plugin = try JSONDecoder().decode(PluginManifest.self, from: data)
        #expect(plugin.author == nil)
        #expect(plugin.homepage == nil)
        #expect(plugin.repository == nil)
        #expect(plugin.license == nil)
        #expect(plugin.licenseURL == nil)
        try PluginPackageManifest(plugin: plugin, entrypoint: "Contents/Main").validate()
    }

    @Test func provenanceSurvivesPackageAndRegistryEncoding() throws {
        let plugin = PluginManifest(id: "org.example.metadata", name: "Metadata", kind: .operation,
                                    author: "示例作者", homepage: "https://example.com",
                                    repository: "https://example.com/repo", license: "Apache-2.0",
                                    licenseURL: "https://example.com/repo/LICENSE")
        let item = InstalledPlugin(manifest: PluginPackageManifest(plugin: plugin, entrypoint: "Contents/Main"),
                                   packageURL: URL(fileURLWithPath: "/example.opskplugin"))
        let restored = try JSONDecoder().decode(InstalledPlugin.self, from: JSONEncoder().encode(item))
        #expect(restored.manifest.plugin == plugin)
        #expect(BuiltInPluginRegistry.manifests.allSatisfy {
            $0.author == "OpenSketch contributors" && $0.license == "MIT" &&
            $0.repository == "https://github.com/TrekMax/OpenSketch" && $0.licenseURL != nil
        })
    }
    @Test func builtInFormatsDeclareStableCapabilities() throws {
        let manifests = BuiltInPluginRegistry.manifests
        #expect(manifests.map(\.id) == [
            "org.opensketch.format.document",
            "org.opensketch.export.svg",
            "org.opensketch.export.png",
            "org.opensketch.export.jpg",
            "org.opensketch.export.pdf",
            "org.opensketch.export.html",
            "org.opensketch.export.assets",
            "org.opensketch.preview.local",
            "org.opensketch.operation.local"
        ])
        #expect(manifests[1].capabilities == [.readDocument, .export])
        let data = try JSONEncoder().encode(manifests)
        #expect(try JSONDecoder().decode([PluginManifest].self, from: data) == manifests)
    }

    @Test func snapshotAndExportResultPreserveDocumentIdentityAndDiagnostics() throws {
        let document = DesignDocument.blank()
        let pageID = document.pages[0].id
        let snapshot = PluginDocumentSnapshot(document: document, pageID: pageID)
        let result = PluginExportResult(diagnostics: [PluginDiagnostic(severity: .warning, message: "unsupported filter")])
        #expect(try JSONDecoder().decode(PluginDocumentSnapshot.self, from: JSONEncoder().encode(snapshot)) == snapshot)
        #expect(try JSONDecoder().decode(PluginExportResult.self, from: JSONEncoder().encode(result)) == result)
    }

    @Test func pluginPackageManifestDefinesTheOpskpluginFormat() throws {
        let plugin = PluginManifest(id: "org.example.demo", name: "Demo", kind: .exporter,
                                    capabilities: [.readDocument, .export])
        let package = PluginPackageManifest(plugin: plugin, entrypoint: "Contents/DemoPlugin")
        try package.validate()
        let decoded = try JSONDecoder().decode(PluginPackageManifest.self, from: JSONEncoder().encode(package))
        #expect(decoded == package)
        #expect(PluginPackageManifest.packageExtension == "opskplugin")
        #expect(PluginPackageLayout.manifestPath == "plugin.json")
    }

    @Test func pluginPackageManifestRejectsInvalidIdentity() {
        let plugin = PluginManifest(id: "bad id", name: "Bad", kind: .exporter)
        let package = PluginPackageManifest(plugin: plugin, entrypoint: "Contents/Main")
        #expect(throws: PluginPackageError.invalidManifest) { try package.validate() }
    }
}
