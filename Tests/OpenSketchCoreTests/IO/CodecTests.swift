import Foundation
import Testing
@testable import OpenSketchCore

private func temporaryPackage() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".opensketch")
}

@Test func saveReopenPreservesEditableValuesAndAtomicReplacement() throws {
    let path = VectorPath(commands: [.move(to: CGPoint(x: 1, y: 2)),
        .cubic(control1: CGPoint(x: 10, y: 20), control2: CGPoint(x: 30, y: 40), to: CGPoint(x: 50, y: 60)), .close])
    let text = DesignNode(kind: .text, text: "中文 🧑‍🎨\n可编辑", fontName: "PingFang SC", fontSize: 18, textAlignment: .center)
    let curve = DesignNode(kind: .path, path: path)
    let frame = DesignNode(kind: .frame, rotation: 23, clipsContent: true, children: [text, curve])
    var document = DesignDocument(pages: [DesignPage(nodes: [frame])])
    let url = temporaryPackage()
    defer { try? FileManager.default.removeItem(at: url) }
    try DocumentCodec.save(document, to: url)
    #expect(FileManager.default.fileExists(atPath: url.appendingPathComponent("document.json").path))
    #expect(try DocumentCodec.load(from: url) == document)
    document.name = "第二次保存"
    try DocumentCodec.save(document, to: url)
    #expect(try DocumentCodec.load(from: url) == document)
    #expect(try DocumentCodec.decode(DocumentCodec.encode(document)) == document)
}

@Test func rejectsNewerDocumentWithoutReplacingCurrentFile() throws {
    let original = DesignDocument()
    let url = temporaryPackage()
    defer { try? FileManager.default.removeItem(at: url) }
    try DocumentCodec.save(original, to: url)
    var future = original
    future.version = 99
    #expect(throws: DocumentCodecError.unsupportedVersion(99)) { try DocumentCodec.save(future, to: url) }
    #expect(try DocumentCodec.load(from: url) == original)
    let futureJSON = try JSONEncoder().encode(future)
    #expect(throws: DocumentCodecError.unsupportedVersion(99)) { try DocumentCodec.decode(futureJSON) }
}

@Test func rejectsDuplicateIDsAndNonFiniteGeometryBeforeReplacingPackage() throws {
    let original = DesignDocument()
    let url = temporaryPackage()
    defer { try? FileManager.default.removeItem(at: url) }
    try DocumentCodec.save(original, to: url)
    let child = DesignNode(kind: .rectangle)
    var duplicate = original
    duplicate.pages[0].nodes = [child, DesignNode(kind: .group, children: [child])]
    #expect(throws: (any Error).self) { try DocumentCodec.save(duplicate, to: url) }
    #expect(throws: (any Error).self) { try DocumentCodec.decode(JSONEncoder().encode(duplicate)) }
    var invalid = original
    invalid.pages[0].nodes = [DesignNode(kind: .rectangle, frame: CGRect(x: CGFloat.infinity, y: 0, width: 10, height: 10))]
    #expect(throws: (any Error).self) { try DocumentCodec.save(invalid, to: url) }
    invalid.pages[0].nodes[0].frame = CGRect(x: 0, y: 0, width: -1, height: 2)
    #expect(throws: (any Error).self) { try DocumentCodec.save(invalid, to: url) }
    #expect(try DocumentCodec.load(from: url) == original)
}

@Test func rejectsMalformedContentAndOutOfRangeFields() throws {
    let valid = DesignDocument()
    #expect(try DocumentCodec.decode(DocumentCodec.encode(valid)) == valid)
    for literal in ["{}", "[]", "not JSON", "{\"version\":1}"] {
        #expect(throws: (any Error).self) { try DocumentCodec.decode(Data(literal.utf8)) }
    }
    var document = DesignDocument(pages: [])
    #expect(throws: (any Error).self) { try DocumentCodec.encode(document) }
    document = DesignDocument()
    document.pages[0].nodes = [DesignNode(kind: .rectangle, style: NodeStyle(fill: RGBAColor(red: 2, green: 0, blue: 0)))]
    #expect(throws: (any Error).self) { try DocumentCodec.encode(document) }
    document.pages[0].nodes[0].style = NodeStyle()
    document.pages[0].nodes[0].rotation = .nan
    #expect(throws: (any Error).self) { try DocumentCodec.encode(document) }
    document.pages[0].nodes[0].rotation = 0
    document.pages[0].nodes[0].path.commands = [.line(to: .zero)] // Must start a subpath with move.
    #expect(throws: (any Error).self) { try DocumentCodec.encode(document) }
}

@Test func embeddedImagesCanRoundTripBeyondSixteenMiB() throws {
    // Two individually valid images become more than 16 MiB when encoded as Base64.
    let image = EmbeddedImage(data: Data(repeating: 42, count: 6 * 1024 * 1024),
                              mimeType: "image/png", pixelSize: CGSize(width: 1600, height: 1600))
    let nodes = (0..<2).map { _ in
        var node = DesignNode(kind: .rectangle)
        node.image = image
        return node
    }
    let original = DesignDocument(pages: [DesignPage(nodes: nodes)])
    let url = temporaryPackage()
    defer { try? FileManager.default.removeItem(at: url) }
    try DocumentCodec.save(original, to: url)
    let restored = try DocumentCodec.load(from: url)
    let matches = restored == original
    #expect(matches)
}

@Test func largeDocumentLimitIsIndependentOfSingleInputLimit() throws {
    #expect(DocumentCodec.maximumDataBytes == 256 * 1024 * 1024)
    #expect(DocumentCodec.maximumInputBytes == 16 * 1024 * 1024)
    let image = EmbeddedImage(data: Data(repeating: 42, count: 8 * 1024 * 1024),
                              mimeType: "image/png", pixelSize: CGSize(width: 2048, height: 2048))
    let nodes = (0..<25).map { _ in
        var node = DesignNode(kind: .rectangle)
        node.image = image
        return node
    }
    #expect(throws: DocumentCodecError.limitExceeded("dataBytes")) {
        try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: nodes)]))
    }
}

@Test func rejectsOversizedDataTreesAndText() throws {
    let valid = DesignDocument()
    #expect(try DocumentCodec.decode(DocumentCodec.encode(valid)) == valid)
    #expect(throws: (any Error).self) { try DocumentCodec.decode(Data(repeating: 32, count: DocumentCodec.maximumDataBytes + 1)) }
    var node = DesignNode(kind: .group)
    for _ in 0..<DocumentCodec.maximumDepth { node = DesignNode(kind: .group, children: [node]) }
    var document = DesignDocument(pages: [DesignPage(nodes: [node])])
    #expect(throws: (any Error).self) { try DocumentCodec.encode(document) }
    document.pages[0].nodes = [DesignNode(kind: .text, text: String(repeating: "a", count: DocumentCodec.maximumStringBytes + 1))]
    #expect(throws: (any Error).self) { try DocumentCodec.encode(document) }
    let deeplyNested = String(repeating: "[", count: 300) + "0" + String(repeating: "]", count: 300)
    #expect(throws: (any Error).self) { try DocumentCodec.decode(Data(deeplyNested.utf8)) }
}

@Test func sketch196MetadataKeepsFourIndependentFields() throws {
    let literal = #"{"version":196,"appVersion":"2025.2.2","build":20803,"compatibilityVersion":99,"pagesAndArtboards":{}}"#
    let metadata = try SketchMetadata.decode(Data(literal.utf8))
    #expect(metadata.version == 196)
    #expect(metadata.appVersion == "2025.2.2")
    #expect(metadata.build == 20803)
    #expect(metadata.compatibilityVersion == 99)
    #expect(throws: (any Error).self) { try SketchMetadata.decode(Data(#"{"version":196}"#.utf8)) }
}

@Test func explicitPageNodeAndPathCountLimitsAreEnforced() throws {
    let pages = (0...DocumentCodec.maximumPageCount).map { _ in DesignPage() }
    #expect(throws: DocumentCodecError.limitExceeded("pageCount")) {
        try DocumentCodec.encode(DesignDocument(pages: pages))
    }
    let nodes = (0...DocumentCodec.maximumNodeCount).map { _ in DesignNode(kind: .rectangle) }
    #expect(throws: DocumentCodecError.limitExceeded("nodeCount")) {
        try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: nodes)]))
    }
    let path = VectorPath(commands: Array(repeating: .move(to: .zero), count: DocumentCodec.maximumPathCommands + 1))
    #expect(throws: DocumentCodecError.limitExceeded("pathCommands")) {
        try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: [DesignNode(kind: .path, path: path)])]))
    }
}

@Test func depthLimitIsCheckedOnDecodeAndStringsDoNotCountAsJSONNesting() throws {
    // Build decoder input independently. Recursive JSONEncoder setup can exhaust
    // Swift Testing's worker stack before the decoder under test is reached.
    let leaf = String(decoding: try JSONEncoder().encode(DesignNode(kind: .group)), as: UTF8.self)
    var nested = leaf
    for _ in 0..<DocumentCodec.maximumDepth {
        let template = String(decoding: try JSONEncoder().encode(DesignNode(kind: .group)), as: UTF8.self)
        let shell = template.replacingOccurrences(of: "\"children\":[]", with: "\"children\":[\(nested)]")
        nested = shell
    }
    let blank = String(decoding: try JSONEncoder().encode(DesignDocument()), as: UTF8.self)
    let deep = Data(blank.replacingOccurrences(of: "\"nodes\":[]", with: "\"nodes\":[\(nested)]").utf8)
    #expect(throws: DocumentCodecError.limitExceeded("nodeDepth")) {
        try DocumentCodec.decode(deep)
    }
    let brackets = String(repeating: "[{\\\"", count: 500)
    let valid = DesignDocument(name: brackets)
    #expect(try DocumentCodec.decode(DocumentCodec.encode(valid)) == valid)
}

@Test func packageLoadRejectsOversizedAndSymbolicJSONFiles() throws {
    let original = DesignDocument()
    let url = temporaryPackage()
    let external = temporaryPackage()
    defer {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: external)
    }
    try DocumentCodec.save(original, to: url)
    let jsonURL = url.appendingPathComponent("document.json")
    let handle = try FileHandle(forWritingTo: jsonURL)
    try handle.truncate(atOffset: UInt64(DocumentCodec.maximumDataBytes + 1))
    try handle.close()
    #expect(throws: DocumentCodecError.limitExceeded("dataBytes")) { try DocumentCodec.load(from: url) }
    try DocumentCodec.save(original, to: external)
    try FileManager.default.removeItem(at: jsonURL)
    try FileManager.default.createSymbolicLink(at: jsonURL, withDestinationURL: external.appendingPathComponent("document.json"))
    #expect(throws: DocumentCodecError.invalidContent("documentJSONFile")) { try DocumentCodec.load(from: url) }
    #expect(try DocumentCodec.load(from: external) == original)
}

@Test func componentImagesShareStorageAndRejectBrokenReferences() throws {
    var photo = DesignNode(kind: .rectangle)
    photo.image = EmbeddedImage(data: Data(repeating: 7, count: 65536), mimeType: "image/png",
                                pixelSize: CGSize(width: 100, height: 100))
    var doc = DesignDocument(pages: [DesignPage(nodes: [photo])])
    let master = try doc.makeComponentDefinition(from: photo.id, name: "Photo")
    for _ in 0..<4 { _ = try doc.makeComponentInstance(definitionID: master.id, in: doc.pages[0].id) }
    let bytes = try DocumentCodec.encode(doc)
    #expect(bytes.count < 110_000)
    #expect(try DocumentCodec.decode(bytes) == doc)
    #expect(try DocumentCodec.decode(JSONEncoder().encode(doc)) == doc)
    var json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    json["imageResources"] = []
    let damaged = try JSONSerialization.data(withJSONObject: json)
    #expect(throws: (any Error).self) { try DocumentCodec.decode(damaged) }
}

@Test func componentTemplateLimitIsSeparateFromPageLayerLimit() throws {
    let nodes = (0..<(DocumentCodec.maximumNodeCount / 2)).map { _ in DesignNode(kind: .rectangle) }
    var doc = DesignDocument(pages: [DesignPage(nodes: nodes)])
    doc.componentDefinitions = [ComponentDefinition(name: "Large", root: DesignNode(kind: .group, children: nodes.map { $0.cloned() }))]
    _ = try DocumentCodec.encode(doc)
}

// Regression coverage for the shared iterative depth check across masks and children.
@Test func mixedMaskAndGroupDepthIsBounded() throws {
    var node = DesignNode(kind: .rectangle)
    for level in 0..<DocumentCodec.maximumDepth {
        var group = DesignNode(kind: .group)
        if level.isMultiple(of: 2) {
            group.mask = .content(region: group.frame, nodes: [node], alphaOnly: true)
        } else {
            group.children = [node]
        }
        node = group
    }
    #expect(throws: DocumentCodecError.limitExceeded("nodeDepth")) {
        try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: [node])]))
    }
}

// The 65-level rejection case above caught stack exhaustion after adding image paints.
// Its valid neighbour must still round-trip with the full style and independent copies.
@Test func maximumDepthPreservesMaterialValuesAndCopyIsolation() throws {
    var node = DesignNode(kind: .rectangle)
    let shadow = LayerShadow(inner: true, offset: CGSize(width: 1, height: 2),
                             blur: 3, spread: 0, color: .black, blend: .normal)
    node.style.shadows = [shadow]
    for _ in 1..<DocumentCodec.maximumDepth {
        var group = DesignNode(kind: .group, children: [node])
        group.style.shadows = [shadow]
        node = group
    }
    let source = DesignDocument(pages: [DesignPage(nodes: [node])])
    let bytes = try DocumentCodec.encode(source)
    let copy = try DocumentCodec.decode(bytes)
    var current = try #require(copy.pages.first?.nodes.first)
    for _ in 1..<DocumentCodec.maximumDepth {
        #expect(current.style.shadows?.first?.blur == 3)
        current = try #require(current.children.first)
    }
    current.style.shadows?[0].blur = 20
    #expect(current.style.shadows?.first?.blur == 20)
    #expect(SceneGeometry.traversal(in: source.pages[0]).last?.style.shadows?.first?.blur == 3)
}

@Test func decodingStopsAtDepthBoundaryBeforeInspectingInvalidDescendant() throws {
    let shell = String(decoding: try JSONEncoder().encode(DesignNode(kind: .group)), as: UTF8.self)
    var nested = "{}"
    for _ in 0..<DocumentCodec.maximumDepth {
        nested = shell.replacingOccurrences(of: "\"children\":[]", with: "\"children\":[\(nested)]")
    }
    let blank = String(decoding: try JSONEncoder().encode(DesignDocument()), as: UTF8.self)
    let json = blank.replacingOccurrences(of: "\"nodes\":[]", with: "\"nodes\":[\(nested)]")
    #expect(throws: DocumentCodecError.limitExceeded("nodeDepth")) {
        try DocumentCodec.decode(Data(json.utf8))
    }
}

@Test func maximumDepthRoundTripsPooledImagesOnAWorkerStack() async throws {
    let image = EmbeddedImage(data: Data(repeating: 42, count: 2048), mimeType: "image/png",
                              pixelSize: CGSize(width: 8, height: 8))
    var leaf = DesignNode(kind: .rectangle)
    leaf.image = image
    var root = leaf
    for _ in 1..<DocumentCodec.maximumDepth { root = DesignNode(kind: .group, children: [root]) }
    let document = DesignDocument(pages: [DesignPage(nodes: [root, leaf.cloned()])])
    // Keep the worker's stack independent of Swift Testing's executor and
    // exercise the pooled decoder's data strategy all the way to the leaf.
    let decoded: DesignDocument = try await withCheckedThrowingContinuation { continuation in
        let worker = Thread {
            continuation.resume(with: Result { try DocumentCodec.decode(DocumentCodec.encode(document)) })
        }
        worker.stackSize = 512 * 1024
        worker.start()
    }
    var node = decoded.pages[0].nodes[0]
    for _ in 1..<DocumentCodec.maximumDepth { node = try #require(node.children.first) }
    #expect(node.id == leaf.id)
    #expect(node.image == image)
}

@Test func nestedChildrenPreserveOrderAndLegacyEmptyArrays() throws {
    let leaf = DesignNode(kind: .rectangle)
    let group = DesignNode(kind: .group, children: [leaf])
    let root = DesignNode(kind: .group, children: [group, DesignNode(kind: .ellipse)])
    let data = try JSONEncoder().encode(root)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var children = try #require(object["children"] as? [[String: Any]])
    children[1]["children"] = NSNull()
    object["children"] = children
    let legacy = try JSONSerialization.data(withJSONObject: object)
    #expect(try JSONDecoder().decode(DesignNode.self, from: legacy) == root)
    children[1].removeValue(forKey: "children")
    object["children"] = children
    let missing = try JSONSerialization.data(withJSONObject: object)
    #expect(try JSONDecoder().decode(DesignNode.self, from: missing) == root)
    children[1]["children"] = [NSNull()]
    object["children"] = children
    let malformed = try JSONSerialization.data(withJSONObject: object)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(DesignNode.self, from: malformed) }
}
