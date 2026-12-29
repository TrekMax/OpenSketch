import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct InlineLayoutTests {
    private func host(_ session: EditorSession) -> (NSWindow, CanvasView) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x:0, y:0, width:440, height:300),
                              styleMask:.borderless, backing:.buffered, defer:false)
        window.isReleasedWhenClosed = false
        let canvas = CanvasView(session:session)
        window.contentView = canvas
        canvas.refreshCanvas()
        return (window,canvas)
    }

    struct Line: Equatable {
        let characters: NSRange
        let origin: CGPoint
    }

    private func fragments(_ manager: NSLayoutManager, in container: NSTextContainer) -> [Line] {
        manager.ensureLayout(for:container)
        var result = [Line]()
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for:container)) { rect,_,_,range,_ in
            guard range.length > 0 else { return }
            let offset = manager.location(forGlyphAt: range.location)
            result.append(Line(characters:manager.characterRange(forGlyphRange:range, actualGlyphRange:nil),
                               origin:CGPoint(x:rect.minX + offset.x, y:rect.minY + offset.y)))
        }
        return result
    }

    private func image(_ canvas: CanvasView) throws -> Data {
        let bitmap = try #require(canvas.bitmapImageRepForCachingDisplay(in:canvas.bounds))
        canvas.cacheDisplay(in:canvas.bounds, to:bitmap)
        return Data(bytes:try #require(bitmap.bitmapData),count:bitmap.bytesPerRow * bitmap.pixelsHigh)
    }

    @Test(arguments: [CGFloat(0.55), 1.5])
    func editingPreservesPreviewLinesAndPixels(zoom: CGFloat) throws {
        var label = DesignNode(kind:.text, frame:CGRect(x:12, y:8, width:94, height:124),
            text:"Centered words\n第二行 mixed text", fontSize:15, textAlignment:.center)
        label.style.fill = .white
        label.fontWeight = 600
        var parent = DesignNode(kind:.group, frame:CGRect(x:24,y:20,width:145,height:150),
            style: NodeStyle(fill:RGBAColor(red:0.14,green:0.24,blue:0.4)), children:[label])
        parent.affineTransform = [1.3,0,0,0.9,0,0]
        let session = EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[parent])]))
        session.zoom = zoom
        session.pan = CGPoint(x:8,y:10)
        session.selection = [label.id]
        let (window,canvas) = host(session)
        defer { window.close() }
        let before = try image(canvas)
        canvas.beginText(label.id)
        let field = try #require(canvas.editor)
        #expect(!field.drawsBackground)
        #expect(field.selectedRange().length == 0)
        let container = try #require(field.textContainer)
        let manager = try #require(field.layoutManager)
        let (storage, layout, source) = TextLayout.layout(label)
        let reference = withExtendedLifetime(storage) { fragments(layout,in:source) }
        let actual = fragments(manager,in:container)
        #expect(reference.count >= 3)
        #expect(reference == actual)
        #expect(container.size.width == source.size.width)
        #expect(field.textContainerOrigin == .zero)
        #expect(field.font?.pointSize == CGFloat(label.fontSize))
        let a = try #require(field.textStorage?.attributes(at:0,effectiveRange:nil))
        #expect((a[.paragraphStyle] as? NSParagraphStyle)?.alignment == .center)
        let origin = field.convert(.zero as CGPoint,to:canvas)
        let end = field.convert(CGPoint(x:94,y:124),to:canvas)
        #expect(abs(origin.x - (8 + (24 + 12 * 1.3) * zoom)) < 0.01)
        #expect(abs(origin.y - (10 + (20 + 8 * 0.9) * zoom)) < 0.01)
        #expect(abs(end.x - origin.x - 94 * zoom * 1.3) < 0.01)
        #expect(abs(end.y - origin.y - 124 * zoom * 0.9) < 0.01)
        field.setSelectedRange(NSRange(location:0,length:0))
        let during = try image(canvas)
        #expect(Bool(before == during), "Opening the editor must not change the artwork")
        field.insertText("", replacementRange:NSRange(location:0,length:field.string.utf16.count))
        let empty = try image(canvas)
        #expect(Bool(before != empty), "Old glyphs must disappear as the user types")
        #expect(session.selected?.text == label.text)
        canvas.finishText(commit:false)
        let cancelled = try image(canvas)
        #expect(Bool(before == cancelled))
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test func doubleClickPlacesCaretInRightAlignedText() throws {
        let label = DesignNode(kind:.text,frame:CGRect(x:12,y:16,width:220,height:45),
                               text:"Some text",fontSize:16,textAlignment:.right)
        let session = EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[label])]))
        session.pan = .zero
        let (window,canvas) = host(session)
        defer { window.close() }
        let event = try #require(NSEvent.mouseEvent(with:.leftMouseDown,
            location:canvas.convert(CGPoint(x:226,y:25),to:nil), modifierFlags:[], timestamp:0,
            windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:2,pressure:1))
        canvas.mouseDown(with:event)
        let field = try #require(canvas.editor)
        #expect(field.selectedRange().length == 0)
        #expect(field.selectedRange().location >= 7)
        #expect(field.alignment == .right)
        canvas.finishText(commit:false)
    }

    @Test func typingExpandsAutoWidthAndKeepsExplicitBreaks() throws {
        var label = DesignNode(kind:.text, frame:CGRect(x:12,y:16,width:36,height:92),
                               text:"Edit", fontSize:16, textAlignment:.center)
        label.constraints = NodeConstraints()
        label.constraints?.fitsTextWidth = true
        let session = EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[label])]))
        session.zoom = 1.2
        session.selection = [label.id]
        let (window,canvas) = host(session)
        defer { window.close() }
        canvas.beginText(label.id)
        let editor = try #require(canvas.editor)
        let replacement = "Longer first line\n短行"
        editor.insertText(replacement, replacementRange:NSRange(location:0,length:4))
        let container = try #require(editor.textContainer)
        let lines = fragments(try #require(editor.layoutManager),in:container)
        #expect(lines.count == 2)
        let width = ceil(("Longer first line" as NSString).size(withAttributes:TextLayout.attributes(label)).width)
        #expect(abs(container.size.width - width) < 1)
        #expect(abs(editor.frame.width - width * session.zoom) < 1)
        let draft = try image(canvas)
        canvas.finishText(commit:true)
        let committed = try image(canvas)
        #expect(Bool(draft == committed))
        #expect(abs((session.selected?.frame.width ?? 0) - width) < 1)
        session.undo()
        #expect(session.selected?.text == label.text)
    }

    @Test(arguments: [false, true], [false, true])
    func composingPinyinShowsGlyphsBeforeCandidateSelection(darkPaper: Bool, darkUI: Bool) throws {
        let paper: RGBAColor = darkPaper ? .black : .white
        let ink: RGBAColor = darkPaper ? .white : .black
        let background = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 320, height: 120),
                                    style: NodeStyle(fill: paper))
        let label = DesignNode(kind: .text, frame: CGRect(x: 24, y: 24, width: 260, height: 48),
                               style: NodeStyle(fill: ink), text: "输入文本", fontSize: 24)
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [background, label])]))
        session.pan = .zero
        let (window, canvas) = host(session)
        defer { window.close() }
        window.appearance = NSAppearance(named: darkUI ? .darkAqua : .aqua)
        canvas.beginText(label.id)
        let editor = try #require(canvas.editor)
        let insertion = NSRange(location: NSNotFound, length: 0)
        let before = try image(canvas)
        editor.setMarkedText("ce", selectedRange: NSRange(location: 2, length: 0), replacementRange: insertion)
        let first = try image(canvas)
        let text = NSAttributedString(string: "ce'shi", attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue,
                                                                    .foregroundColor: paper.nsColor,
                                                                    .backgroundColor: paper.nsColor])
        editor.setMarkedText(text, selectedRange: NSRange(location: text.length, length: 0),
                             replacementRange: insertion)
        try #require(editor.hasMarkedText())
        #expect(editor.string == label.text + text.string)
        let updated = try image(canvas)
        #expect(Bool(first != updated && first != before))
        let manager = try #require(editor.layoutManager)
        let container = try #require(editor.textContainer)
        let range = manager.glyphRange(forCharacterRange: editor.markedRange(), actualCharacterRange: nil)
        let rect = manager.boundingRect(forGlyphRange: range, in: container).insetBy(dx: 4, dy: 5)
        let sample = canvas.convert(rect, from: editor)
        let bitmap = try #require(canvas.bitmapImageRepForCachingDisplay(in: sample))
        canvas.cacheDisplay(in: sample, to: bitmap)
        var visible = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                if abs(color.greenComponent - paper.green) > 0.6 { visible += 1 }
            }
        }
        let area = bitmap.pixelsWide * bitmap.pixelsHigh
        #expect(visible > area / 20 && visible < area / 2)
        #expect(session.node(label.id)?.text == label.text)
        editor.setMarkedText("", selectedRange: .init(location: 0, length: 0), replacementRange: insertion)
        let cancelled = try image(canvas)
        #expect(Bool(cancelled == before))
        canvas.finishText(commit: false)
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test func editingDoesNotDoublePaintTranslucentEmoji() throws {
        let label = DesignNode(kind: .text, frame: CGRect(x: 24, y: 24, width: 260, height: 48),
                               style: NodeStyle(fill: .black, opacity: 0.5), text: "👩🏽‍💻 你好")
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [label])]))
        let (window, canvas) = host(session)
        defer { window.close() }
        let plain = try image(canvas)
        canvas.beginText(label.id)
        let editing = try image(canvas)
        #expect(Bool(plain == editing))
        canvas.finishText(commit: false)
    }

    @Test func choosingAnIMECandidateReplacesThePreviewInOneEdit() throws {
        let label = DesignNode(kind: .text, frame: CGRect(x: 24, y: 24, width: 260, height: 48), text: "输入文本")
        let session = EditorSession(document: DesignDocument(pages: [DesignPage(nodes: [label])]))
        let (window, canvas) = host(session)
        defer { window.close() }
        canvas.beginText(label.id, selectingPlaceholder: true)
        let editor = try #require(canvas.editor)
        let markedText = NSAttributedString(string: "ce'shi", attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue])
        let insertion = NSRange(location: NSNotFound, length: 0)
        editor.setMarkedText(markedText, selectedRange: NSRange(location: markedText.length, length: 0), replacementRange: insertion)
        try #require(editor.hasMarkedText())
        let marked = try image(canvas)
        editor.unmarkText()
        let raw = try image(canvas)
        #expect(Bool(marked != raw), "The input method's underline should distinguish the active composition")
        editor.selectAll(nil)
        editor.setMarkedText(markedText, selectedRange: NSRange(location: markedText.length, length: 0), replacementRange: insertion)
        editor.insertText("测试", replacementRange: insertion)
        #expect(!editor.hasMarkedText())
        #expect(editor.string == "测试")
        #expect(session.node(label.id)?.text == label.text && !session.canUndo)
        let chosen = try image(canvas)
        canvas.finishText(commit: true)
        let committed = try image(canvas)
        #expect(Bool(chosen == committed))
        #expect(session.node(label.id)?.text == "测试")
        session.undo()
        #expect(session.node(label.id)?.text == label.text && !session.canUndo)
    }

    @Test func rotatedTextInputAndMarkedTextStayOverTheGlyphs() throws {
        let label = DesignNode(kind:.text,frame:CGRect(x:60,y:55,width:160,height:56),
                               rotation:25, text:"预览", fontSize:18)
        let session = EditorSession(document:DesignDocument(pages:[DesignPage(nodes:[label])]))
        session.pan = CGPoint(x:14,y:18)
        session.selection = [label.id]
        let (window,canvas) = host(session)
        defer { window.close() }
        let before = try image(canvas)
        canvas.beginText(label.id)
        let editor = try #require(canvas.editor)
        let local = CGPoint(x:33,y:10)
        let correct = local.applying(SceneGeometry.localTransform(for:label))
        let converted = editor.convert(local,to:canvas)
        #expect(abs(correct.x + session.pan.x - converted.x) < 0.01)
        #expect(abs(correct.y + session.pan.y - converted.y) < 0.01)
        editor.setMarkedText("输入法",selectedRange:NSRange(location:3,length:0),replacementRange:NSRange(location:0,length:2))
        #expect(editor.hasMarkedText())
        let marked = try image(canvas)
        #expect(Bool(marked != before))
        #expect(session.selected?.text == label.text)
        canvas.finishText(commit:false)
        #expect(!session.canUndo && !session.isDirty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_EDIT_PROBE"] != nil))
    func kitLabelAndMultilineMaterialMatchPreview() throws {
        let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"]))
        let imported = try SketchImporter(url).load()
        let session = EditorSession(document:imported.document)
        session.editValidation = imported.validation
        let (window,canvas) = host(session)
        defer { window.close() }
        for suffix in ["Toolbars","Materials"] {
            let page = try #require(session.document.pages.first { $0.name.hasSuffix(suffix) })
            session.selectPage(page.id)
            let label = try #require(SceneGeometry.traversal(in:page).first { node in
                guard node.kind == .text, session.editable(node.id) else { return false }
                return suffix == "Materials" ? node.text.contains("\n") :
                    node.textAlignment == .center && node.componentSourceID != nil && node.text.count > 3
            })
            session.selection = [label.id]
            let t = try #require(SceneGeometry.worldTransform(id:label.id,in:page))
            let point = CGPoint(x:label.frame.width/2, y:label.frame.height/2).applying(t)
            session.zoom = 1.25
            session.pan = CGPoint(x:220 - point.x*session.zoom,y:150 - point.y*session.zoom)
            canvas.refreshCanvas()
            let cold = ContinuousClock.now
            let before = try image(canvas)
            let start = ContinuousClock.now
            canvas.beginText(label.id)
            let editor = try #require(canvas.editor)
            let actual = fragments(try #require(editor.layoutManager),in:try #require(editor.textContainer))
            let (storage,manager,container) = TextLayout.layout(label)
            let expected = withExtendedLifetime(storage) { fragments(manager,in:container) }
            #expect(expected == actual && !expected.isEmpty)
            let after = try image(canvas)
            #expect(Bool(before == after))
            let opened = ContinuousClock.now
            editor.insertText("编辑",replacementRange:NSRange(location:0,length:label.text.utf16.count))
            let typed = try image(canvas)
            #expect(Bool(typed != before))
            print("UI Kit: \(suffix) \(actual.count) lines, open=\(start.duration(to:opened)), insert=\(opened.duration(to:.now))")
            let from = ContinuousClock.now
            for text in ["A","B","C"] {
                editor.insertText(text,replacementRange:NSRange(location:0,length:editor.string.utf16.count))
                _ = try image(canvas)
            }
            let subsequent = from.duration(to: .now)
            print("UI Kit: \(suffix) three more edits = \(subsequent)")
            // Keep the relative timing probe opt-in. A cold material pass
            // should cost more than three small changes to the same label.
            if ProcessInfo.processInfo.environment["OPENSKETCH_TIMING_PROBE"] == "1" {
                #expect(subsequent < cold.duration(to:start))
            }
            canvas.finishText(commit:false)
            let cancelled = try image(canvas)
            #expect(Bool(cancelled == before))
            session.zoom = 10
            session.pan = CGPoint(x: 220 - point.x * session.zoom, y: 150 - point.y * session.zoom)
            canvas.refreshCanvas()
            session.grid = false
            let plain = try image(canvas)
            session.grid = true
            let zoomed = try image(canvas)
            #expect(Bool(plain != zoomed))
            canvas.beginText(label.id)
            let editing = try image(canvas)
            #expect(Bool(editing == zoomed))
            canvas.finishText(commit: false)
            #expect(!session.isDirty && !session.canUndo)
        }
    }

    @Test func foregroundPaintStillCoversEditedGlyphs() throws {
        let label = DesignNode(kind:.text,frame:CGRect(x:40,y:60,width:160,height:48), text:"Old")
        let cover = DesignNode(kind:.rectangle,frame:CGRect(x:35,y:55,width:180,height:60))
        let offscreen = (0..<260).map { i in
            DesignNode(kind:.rectangle,frame:CGRect(x:i * 20,y:500,width:16,height:16))
        }
        let page = DesignPage(nodes: offscreen + [label,cover])
        let session = EditorSession(document:DesignDocument(pages:[page]))
        session.selection = [label.id]
        let (window,canvas) = host(session)
        defer { window.close() }
        let before = try image(canvas)
        canvas.beginText(label.id)
        let editor = try #require(canvas.editor)
        editor.insertText("Draft",replacementRange:NSRange(location:0,length:3))
        let after = try image(canvas)
        #expect(Bool(before == after))
        canvas.finishText(commit:true)
        #expect(session.selected?.text == "Draft")
    }
}
