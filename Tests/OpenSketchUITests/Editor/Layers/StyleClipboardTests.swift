import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct StyleClipboardTests {
    private let box = CGRect(x: 6, y: 3, width: 80, height: 55)
    private func source() -> DesignNode {
        var style = NodeStyle(opacity: 0.48, cornerRadius: 2)
        style.cornerRadii = [2, 9, 12, 18]
        style.cornerSmoothing = 0.75
        style.compositeBlend = .overlay
        style.fills = [.init(color: .black, enabled: false), .init(color: .white, blend: .screen, opacity: 0.4)]
        style.strokes = [.init(color: .black, width: 5, dashArray: [4,2], dashOffset: -1),
                         .init(color: .white, width: 2, position: .inside, blend: .multiply, opacity: 0.6)]
        style.shadows = [true, false, true].map {
            LayerShadow(inner: $0, offset: .init(width: 2, height: -7), blur: 4, spread: 1, color: .black, blend: .normal)
        }
        return DesignNode(name: "not for copying", kind: .rectangle, frame: box, style: style)
    }

    private func copied(_ session: EditorSession) throws -> Data {
        var data: Data?
        let copied = session.copyStyle { item in
            data = item.data(forType: EditorSession.stylePasteboardType)
            return true
        }
        #expect(copied)
        return try #require(data)
    }

    @Test func copiesOnlyStyleAndPastesAcrossMixedTargetsAsOneTransaction() throws {
        let origin = source()
        var text = DesignNode(name: "message", kind: .text, frame: box.offsetBy(dx: 100, dy: 10), text: "Live text")
        text.rotation = 37
        let child = DesignNode(kind: .ellipse, frame: box)
        let group = DesignNode(name: "container", kind: .group, frame: box, children: [child])
        let session = EditorSession(document: .init(pages: [.init(nodes: [origin, text, group])]))
        session.selection = [origin.id]
        let data = try copied(session)
        #expect(!String(decoding: data, as: UTF8.self).contains(origin.name))
        let before = session.document
        session.selection = [group.id, text.id]
        #expect(!session.canCopyStyle && !session.canUndo)
        #expect(session.pasteStyle { data })
        let after = session.document
        var expectedText = text, expectedGroup = group
        expectedText.style = origin.style
        expectedGroup.style = origin.style
        #expect(session.page.nodes == [origin, expectedText, expectedGroup])
        #expect(session.selection == [group.id, text.id])
        #expect(!session.pasteStyle { data })
        session.undo()
        #expect(session.document == before && !session.canUndo)
        session.redo()
        #expect(session.document == after)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(after)) == after)
    }

    @Test func preservingCornersAndPastingIndividualSectionsKeepOtherEffects() throws {
        let origin = source()
        var dest = DesignNode(kind: .rectangle, frame: box)
        dest.style.cornerRadius = 7
        dest.style.cornerRadii = [7, 0, 7, 0]
        dest.style.cornerSmoothing = 0.3
        let old = LayerShadow(inner: false, offset: .zero, blur: 10, spread: 0, color: .white, blend: .screen)
        dest.style.shadows = [old]
        let s = EditorSession(document: .init(pages: [.init(nodes: [origin, dest])]))
        s.selection = [origin.id]
        let data = try copied(s)
        s.selection = [dest.id]
        #expect(s.pasteStyle(includingCorners: false) { data })
        var expected = origin.style
        expected.cornerRadius = dest.style.cornerRadius
        expected.cornerRadii = dest.style.cornerRadii
        expected.cornerSmoothing = dest.style.cornerSmoothing
        #expect(s.selected?.style == expected)
        s.undo()
        for section in StyleSection.allCases {
            var single = dest.style
            switch section {
            case .fill: single.fills = origin.style.fills
            case .stroke: single.strokes = origin.style.strokes
            case .shadow: single.shadows = origin.style.shadows?.filter { !$0.inner }
            case .innerShadow: single.shadows = [old] + (origin.style.shadows ?? []).filter { $0.inner }
            }
            #expect(s.pasteStyle(only: section) { data })
            #expect(s.selected?.style == single)
            s.undo()
            #expect(s.selected == dest && !s.canUndo)
        }
    }

    @Test func sameWindowResolvesUpdatedVariableWhileAnotherWindowUsesCopiedColor() throws {
        let variable = ColorVariable(name: "Ink", color: .black)
        var origin = source()
        origin.style.lowerStrokes?[0].color = variable.boundColor
        origin.style.shadows?[0].color = variable.boundColor
        let dest = DesignNode(kind: .rectangle, frame: box)
        var doc = DesignDocument(pages: [.init(nodes: [origin, dest])])
        doc.colorVariables = [variable]
        let local = EditorSession(document: doc)
        local.selection = [origin.id]
        let data = try copied(local)
        let other = EditorSession(document: doc)
        for s in [local, other] {
            #expect(s.updateColorVariable(variable.id, color: .white))
            s.selection = [dest.id]
            #expect(s.pasteStyle { data })
            let color = s === local ? s.document.colorVariables[0].boundColor : RGBAColor.black
            #expect(s.selected?.style.lowerStrokes?.first?.color == color)
            #expect(s.selected?.style.shadows?.first?.color == color)
        }
    }

    @Test func partialShadowReplacementRejectsOverflowAtomicallyAcrossMultipleTargets() throws {
        let origin = source()
        let dest = DesignNode(kind: .rectangle, frame: box)
        var full = DesignNode(kind: .rectangle, frame: box)
        let inner = LayerShadow(inner: true, offset: .zero, blur: 4, spread: 0, color: .white, blend: .normal)
        full.style.shadows = Array(repeating: inner, count: 32)
        let s = EditorSession(document: .init(pages: [.init(nodes: [origin, dest, full])]))
        s.selection = [origin.id]
        let data = try copied(s)
        let before = s.document
        s.selection = [dest.id, full.id]
        #expect(!s.pasteStyle(only: .shadow) { data })
        #expect(s.document == before && !s.canUndo)
        #expect(s.pasteStyle(only: .innerShadow) { data })
        #expect(s.node(full.id)?.style.shadows?.count == 2)
        s.undo()
        #expect(s.document == before && !s.canUndo)
    }

    @Test func clipboardItemAdvertisesEachAvailableSectionAndRejectsUnrelatedOrUnavailableContent() throws {
        let origin = source()
        let dest = DesignNode(kind: .rectangle, frame: box)
        let s = EditorSession(document: .init(pages: [.init(nodes: [origin, dest])]))
        let before = s.document
        s.selection = [origin.id]
        var item: NSPasteboardItem?
        let copied = s.copyStyle { item = $0; return true }
        #expect(copied)
        let native = try #require(item)
        #expect(!native.types.contains(EditorSession.layerPasteboardType))
        for section in StyleSection.allCases {
            #expect(native.types.contains(.init("org.opensketch.style." + section.rawValue)))
        }
        let data = try #require(native.data(forType: EditorSession.stylePasteboardType))
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["version"] = 999
        let unknown = try JSONSerialization.data(withJSONObject: object)
        let ordinaryLayers = try JSONEncoder().encode([origin])
        #expect(!s.copyStyle { _ in false })
        s.selection = [dest.id]
        #expect(!s.pasteStyle { nil })
        #expect(!s.pasteStyle { unknown })
        #expect(!s.pasteStyle { ordinaryLayers })
        #expect(s.document == before && !s.canUndo)
    }

    @Test func rejectsDamagedOrStalePayloadsDraftAndPartiallyEditableDestinations() throws {
        let origin = source()
        var locked = DesignNode(kind: .ellipse, frame: box)
        locked.isLocked = true
        let dest = DesignNode(kind: .rectangle, frame: box)
        let s = EditorSession(document: .init(pages: [.init(nodes: [origin, locked, dest])]))
        let original = s.document
        s.selection = [origin.id]
        let data = try copied(s)
        s.selection = [locked.id, dest.id]
        #expect(!s.pasteStyle { data })
        s.selection = [dest.id]
        #expect(!s.pasteStyle { Data("{}".utf8) })
        #expect(!s.pasteStyle { Data(repeating: 91, count: 500) })
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var style = try #require(object["style"] as? [String: Any])
        style["opacity"] = -1
        object["style"] = style
        let malformed = try JSONSerialization.data(withJSONObject: object)
        #expect(!s.pasteStyle { malformed })
        #expect(!s.pasteStyle { s.selection = [origin.id]; return data })
        s.maskEditingGroup = origin.id
        #expect(!s.canCopyStyle)
        #expect(!s.pasteStyle { data })
        #expect(s.document == original && !s.canUndo)
    }
}
