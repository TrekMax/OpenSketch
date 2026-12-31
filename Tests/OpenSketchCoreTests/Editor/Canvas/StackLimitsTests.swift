import Foundation
import Testing
@testable import OpenSketchCore

struct StackLimitsTests {
    @Test func remainingFillSpaceIsRedistributedAfterCapsOnEitherAxis() {
        var child = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 20, height: 30))
        child.constraints = NodeConstraints(fixedWidth: false, fixedHeight: false)
        var row = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 250, height: 80),
                             children: [child, child.cloned()])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 0)
        row.children[0].constraints?.maxWidth = 70
        row.children[1].constraints?.maxHeight = 55
        StackLayoutEngine.arrange(&row)
        #expect(row.children.map(\.frame.width) == [70, 180])
        #expect(row.children.map(\.frame.height) == [80, 55])
        row.stackLayout?.axis = .vertical
        row.children[0].constraints?.minHeight = 63
        StackLayoutEngine.arrange(&row)
        #expect(row.children.map(\.frame.height) == [63, 17])
        row.children[1].constraints?.minHeight = 30
        StackLayoutEngine.arrange(&row)
        #expect(row.children.map(\.frame.height) == [63, 30])
    }

    @Test func pinnedLayersPreserveInsetsAfterCrossingLimitsAndReopening() throws {
        var child = DesignNode(kind: .rectangle, frame: CGRect(x: 12, y: 4, width: 80, height: 40))
        child.constraints = NodeConstraints(pinLeft: true, pinRight: true, pinBottom: true, fixedWidth: false)
        child.constraints?.minWidth = 60
        child.constraints?.maxWidth = 140
        let frame = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 100, height: 50), children: [child])
        let doc = DesignDocument(pages: [.init(nodes: [frame])])
        let small = try ResponsiveLayoutEngine.applying(doc, frameID: frame.id, newSize: CGSize(width: 40, height: 60))
        #expect(small.node(id: child.id)?.frame == CGRect(x: 12, y: 14, width: 60, height: 40))
        let reopened = try DocumentCodec.decode(DocumentCodec.encode(small))
        let large = try ResponsiveLayoutEngine.applying(reopened, frameID: frame.id, newSize: CGSize(width: 300, height: 50))
        #expect(large.node(id: child.id)?.frame.width == 140)
        let restored = try ResponsiveLayoutEngine.applying(large, frameID: frame.id, newSize: frame.frame.size)
        #expect(restored.node(id: child.id) == child)
    }

    @Test func nestedFreeformFrameInsideFillForwardsSizeToPinnedStackAndItsChildren() throws {
        let rect = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 20, height: 12))
        var inner = DesignNode(kind: .frame, frame: CGRect(x: 5, y: 3, width: 90, height: 14), children: [rect, rect.cloned()])
        inner.constraints = NodeConstraints(pinLeft: true, pinRight: true, fixedWidth: false)
        inner.stackLayout = StackLayout(axis: .horizontal, spacing: 0)
        inner.stackLayout?.distribution = .spaceBetween
        var card = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 100, height: 20), children: [inner])
        card.constraints = NodeConstraints(fixedWidth: false)
        var row = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 320, height: 50), children: [card])
        row.stackLayout = StackLayout(axis: .horizontal, padding: .init(right: 10, left: 10))
        let solved = try StackLayoutEngine.applying(.init(pages: [.init(nodes: [row])]))
        #expect(solved.node(id: inner.id)?.frame.width == 290)
        #expect(solved.node(id: inner.id)?.children[1].frame.minX == 270)
        #expect(try StackLayoutEngine.applying(solved) == solved)
    }

    @Test func invalidOrInvertedLimitsAreRejected() {
        var box = DesignNode(kind: .rectangle)
        box.constraints = NodeConstraints()
        box.constraints?.minWidth = 90
        box.constraints?.maxWidth = 70
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(.init(pages: [.init(nodes: [box])])) }
        box.constraints?.minWidth = -1
        #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(.init(pages: [.init(nodes: [box])])) }
    }
}
