import AppKit
import OpenSketchCore

extension DesignNode {
    /// Existing "mark for export" flags on artwork retain their original
    /// isolated-layer behavior. A weightless slice frames the page beneath it.
    var isSliceGuide: Bool {
        isExportSlice && kind == .rectangle && image == nil && children.isEmpty &&
            !style.hasVisibleFill && !style.hasVisibleStroke && style.shadows == nil &&
            style.backdrops == nil && filter == nil && mask == nil
    }

    var handoffClass: String { "layer-" + id.uuidString.lowercased() }

    /// Transfer local metrics and simple paints without interpolating arbitrary
    /// document text into CSS selectors or property values.
    var handoffCSS: String {
        func number(_ value: Double) -> String {
            String(format: "%.8g", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        func rgba(_ color: RGBAColor, opacity: Double) -> String {
            let rgb = [color.red, color.green, color.blue].map { String(Int(($0 * 255).rounded())) }
            return "rgba(" + (rgb + [number(color.alpha * opacity)]).joined(separator: ", ") + ")"
        }
        var properties = [
            "box-sizing: border-box",
            "position: absolute",
            "left: \(number(frame.minX))px", "top: \(number(frame.minY))px",
            "width: \(number(frame.width))px", "height: \(number(frame.height))px"
        ]
        if style.opacity != 1 { properties.append("opacity: \(number(style.opacity))") }
        if rotation != 0 { properties.append("transform: rotate(\(number(rotation))deg)") }
        if kind == .ellipse { properties.append("border-radius: 50%") }
        else if let radii = style.cornerRadii, radii.count == 4 {
            if radii.contains(where: { $0 > 0 }) {
                // CSS scales all radii at once. Fit adjacent pairs first, as on the canvas.
                let fitted = SceneGeometry.fittedCornerLengths(radii, in: frame.size)
                let corners = fitted.map { number($0) + "px" }.joined(separator: " ")
                properties.append("border-radius: \(corners)")
            }
        } else if style.cornerRadius > 0 { properties.append("border-radius: \(number(style.cornerRadius))px") }
        if style.fillEnabled != false, style.linearGradient == nil, style.fillPattern == nil, let fill = style.fill {
            let key = kind == .text ? "color" : "background-color"
            properties.append("\(key): \(rgba(fill, opacity: style.fillOpacity ?? 1))")
        }
        if style.strokeEnabled != false, style.strokeGradient == nil, let color = style.stroke, style.strokeWidth > 0 {
            let line = style.dashArray?.contains(where: { $0 > 0 }) == true ? "dashed" : "solid"
            properties.append("border: \(number(style.strokeWidth))px \(line) \(rgba(color, opacity: style.strokeOpacity ?? 1))")
        }
        // Canvas paints from back to front. CSS lists the topmost shadow first.
        if let shadows = style.shadows {
            let layers = shadows.reversed().filter(\.isVisible).map { shadow in
                let lengths = [shadow.offset.width, shadow.offset.height, shadow.blur, shadow.spread]
                let geometry = lengths.map { number($0) + "px" }.joined(separator: " ")
                let inset = shadow.inner ? "inset " : ""
                return inset + geometry + " " + rgba(shadow.color, opacity: shadow.opacity)
            }
            if !layers.isEmpty { properties.append("box-shadow: " + layers.joined(separator: ", ")) }
        }
        if kind == .text {
            let alignment = textAlignment == .justified ? "justify" : textAlignment.rawValue
            properties.append("text-align: \(alignment)")
            properties.append("font-size: \(number(fontSize))px")
            if let weight = fontWeight { properties.append("font-weight: \(weight)") }
            if let height = lineHeight { properties.append("line-height: \(number(height))px") }
            if let spacing = characterSpacing { properties.append("letter-spacing: \(number(spacing))px") }
        }
        return ".\(handoffClass) {\n  " + properties.joined(separator: ";\n  ") + ";\n}\n"
    }
}

extension EditorSession {
    func makeSliceFromSelection() {
        finishInput?()
        guard !selection.isEmpty else { return }
        do {
            let snapshot = try ExportSnapshot.make(page: page, selection: selection, scope: .selection)
            var rect = snapshot.bounds
            if let selected, selected.kind == .frame, let transform = SceneGeometry.worldTransform(id: selected.id, in: page) {
                rect = CGRect(origin: .zero, size: selected.frame.size).applying(transform)
            }
            var node = DesignNode(name: snapshot.name + " " + L10n.text("切片"), kind: .rectangle, frame: rect, style: .init(fill: nil))
            node.isExportSlice = true
            change { try? $0.insertNode(node, into: pageID) }
            if self.node(node.id) != nil {
                selection = [node.id]
                exportOptions.scope = .selection
                tool = .select
            }
        } catch { setMessage(.error(error)) }
    }

    func copyHandoffCSS() {
        finishInput?()
        let css = SceneGeometry.traversal(in: page).filter { selection.contains($0.id) }.map(\.handoffCSS).joined(separator: "\n")
        guard !css.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(css, forType: .string) { setMessage(.key("已拷贝图层 CSS")) }
        else { setMessage(.key("无法写入剪贴板。")) }
    }
}
