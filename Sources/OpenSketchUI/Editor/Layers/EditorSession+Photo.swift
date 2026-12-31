import AppKit
import OpenSketchCore
import UniformTypeIdentifiers

extension EditorSession {
    func choosePhoto(replacing target: DesignNode? = nil) {
        finishInput?()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canChooseDirectories = false
        panel.prompt = L10n.text("选择图像")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadPhoto(url, at: photoCenter?() ?? .zero, replacing: target)
    }

    func loadPhoto(_ url: URL, at point: CGPoint, replacing target: DesignNode? = nil) {
        let documentID = document.id, page = pageID
        Task { @MainActor [weak self] in
            let image = await Task.detached(priority: .userInitiated) { try? ImageFillImport.read(url) }.value
            guard let self, self.document.id == documentID, self.pageID == page,
                  target == nil || target == self.selected else { return }
            guard let image else {
                self.setMessage(.key("无法读取图片。请使用不超过 8 MiB、1600 万像素且单边不超过 16384 像素的 PNG 或 JPEG。"))
                return
            }
            self.placePhoto(image, named: url.deletingPathExtension().lastPathComponent, at: point, replacing: target)
        }
    }

    func placePhoto(_ image: EmbeddedImage, named name: String, at center: CGPoint, replacing target: DesignNode? = nil) {
        finishInput?()
        if let target {
            guard selected == target, target.image != nil else { return }
            update(target.id) { $0.image = image }
            return
        }
        let rect = CGRect(x: center.x - image.pixelSize.width / 2, y: center.y - image.pixelSize.height / 2,
                          width: image.pixelSize.width, height: image.pixelSize.height)
        var photo = DesignNode(name: name, kind: .rectangle, frame: rect, style: .init(fill: nil))
        photo.image = image
        change { try? $0.insertNode(photo, into: pageID) }
        if node(photo.id) != nil {
            tool = .select
            selection = [photo.id]
        }
    }

    enum PhotoChannel: CaseIterable {
        case brightness, contrast, saturation

        @MainActor var title: String {
            switch self {
            case .brightness: L10n.text("亮度")
            case .contrast: L10n.text("对比度")
            case .saturation: L10n.text("饱和度")
            }
        }

        func value(_ edit: PhotoAdjustment) -> Double {
            switch self {
            case .brightness: edit.brightness
            case .contrast: edit.contrast - 1
            case .saturation: edit.saturation - 1
            }
        }
    }

    func editPhoto(_ id: UUID, tracking: Bool) {
        if tracking {
            finishInput?()
            guard selected?.image != nil, selection == [id], editable(id) else { return }
            photoGesture = id
            beginGesture()
        } else if photoGesture == id {
            photoGesture = nil
            commitGesture()
        }
    }

    func adjustPhoto(_ id: UUID, channel: PhotoChannel, value: Double) {
        guard selection == [id], editable(id), let image = selected?.image, (-1...1).contains(value) else { return }
        let old = image.adjustment ?? PhotoAdjustment()
        let edit = PhotoAdjustment(crop: old.crop, brightness: channel == .brightness ? value : old.brightness,
                                   contrast: channel == .contrast ? 1+value : old.contrast,
                                   saturation: channel == .saturation ? 1+value : old.saturation)
        let adjusted = edit == PhotoAdjustment() ? nil : edit
        if photoGesture == id {
            updateOnPage(id) { $0.image?.adjustment = adjusted }
        } else {
            update(id) { $0.image?.adjustment = adjusted }
        }
    }
}
