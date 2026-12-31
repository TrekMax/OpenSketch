import AppKit
import ImageIO
import OpenSketchCore
import UniformTypeIdentifiers

/// Check the byte limit before decoding and the image dimensions before
/// allocating pixels. Decoding runs off the main actor after the panel closes.
enum ImageFillImport {
    static let byteLimit = 8 * 1024 * 1024

    static func read(_ url: URL) throws -> EmbeddedImage {
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw DocumentCodecError.invalidContent("image")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try decode(file.read(upToCount: byteLimit + 1) ?? Data())
    }

    static func decode(_ data: Data) throws -> EmbeddedImage {
        guard !data.isEmpty, data.count <= byteLimit,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              hasEndMarker(data, type: type),
              CGImageSourceGetStatus(source) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...16384).contains(width), (1...16384).contains(height), width * height <= 16_000_000,
              let bitmap = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              bitmap.width == width, bitmap.height == height,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw DocumentCodecError.invalidContent("image")
        }
        return EmbeddedImage(data: data, mimeType: type == UTType.png.identifier ? "image/png" : "image/jpeg",
                             pixelSize: CGSize(width: width, height: height), preserveAspectRatio: "none")
    }

    // ImageIO may report .statusComplete and synthesize missing pixels for
    // truncated images. Require IEND or EOI, allowing trailing photo metadata.
    private static func hasEndMarker(_ data: Data, type: String) -> Bool {
        let marker: Data
        switch type {
        case UTType.png.identifier: marker = Data([0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])
        case UTType.jpeg.identifier: marker = Data([0xFF, 0xD9])
        default: return false
        }
        return data.range(of: marker, options: .backwards) != nil
    }
}

extension EditorSession {
    func imageFill(nodeID: UUID, paint: InspectorPaint) -> ImagePattern? {
        guard selection == [nodeID], let style = node(nodeID)?.style else { return nil }
        return paint.layer(in: style)?.pattern
    }

    func setImageFill(_ pattern: ImagePattern, nodeID: UUID, paint: InspectorPaint) {
        updateImageFill(nodeID: nodeID, paint: paint) { $0 = pattern }
    }

    /// Read the current paint after the previous field has committed. Switching
    /// from the opacity field to scale must not overwrite the new opacity.
    func updateImageFill(nodeID: UUID, paint: InspectorPaint, _ body: (inout ImagePattern) -> Void) {
        finishInspectorInput()
        guard var pattern = imageFill(nodeID: nodeID, paint: paint) else { return }
        body(&pattern)
        update(nodeID) { node in
            guard var value = paint.layer(in: node.style), value.pattern != nil else { return }
            value.pattern = pattern
            paint.writeLayer(value, to: &node.style)
        }
    }

    func chooseImageFill(nodeID: UUID, paint: InspectorPaint) {
        finishInspectorInput()
        guard let original = imageFill(nodeID: nodeID, paint: paint), editable(nodeID) else { return }
        let documentID = document.id, pageID = self.pageID
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.text("选择图像")
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                let imported = await Task.detached(priority: .userInitiated) { try? ImageFillImport.read(url) }.value
                guard let self, self.document.id == documentID, self.pageID == pageID,
                      self.imageFill(nodeID: nodeID, paint: paint) == original, self.editable(nodeID) else { return }
                guard let imported else {
                    self.setMessage(.key("无法读取图片。请使用不超过 8 MiB、1600 万像素且单边不超过 16384 像素的 PNG 或 JPEG。"))
                    return
                }
                self.updateImageFill(nodeID: nodeID, paint: paint) {
                    if ImageFillPreset.allCases.contains(where: { $0.pattern.image == original.image }) {
                        $0.mode = .fill
                        $0.scale = 1
                    }
                    $0.image = imported
                }
            }
        }
    }
}
