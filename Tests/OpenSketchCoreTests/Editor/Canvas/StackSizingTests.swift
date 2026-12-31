import Foundation
import Testing
@testable import OpenSketchCore

struct StackSizingTests {
    private func box(_ w: Double = 30, _ h: Double = 20) -> DesignNode {
        DesignNode(kind: .rectangle, frame: .init(x: 4, y: 3, width: w, height: h))
    }

    @Test func fillOnNestedStackReceivesAvailableSpaceAndReflowsItsOwnChildren() throws {
        var inner = DesignNode(kind: .group, frame: CGRect(x: 0, y: 0, width: 40, height: 35),
                               children: [box(), box()])
        inner.stackLayout = StackLayout(axis: .horizontal, spacing: 6, sizing: .fill)
        inner.stackLayout?.distribution = .spaceBetween
        var row = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 300, height: 80), children: [box(), inner])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 12, padding: .init(right: 10, left: 14))
        let solved = try StackLayoutEngine.applying(.init(pages: [.init(nodes: [row])]))
        let nested = solved.pages[0].nodes[0].children[1]
        #expect(nested.frame == CGRect(x: 56, y: 0, width: 234, height: 35))
        #expect(nested.children[1].frame.minX == 204)
        #expect(try StackLayoutEngine.applying(solved) == solved)
    }

    @Test func defaultStackHonorsChildFillVisibleAndAbsolutePlacement() throws {
        var hidden = box()
        hidden.isVisible = false
        var overlay = box()
        overlay.constraints = NodeConstraints()
        overlay.constraints?.ignoresStack = true
        var flexible = box()
        flexible.constraints = NodeConstraints(fixedWidth: false, fixedHeight: false)
        var row = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 170, height: 60),
                             children: [box(), overlay, hidden, flexible])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 7, padding: .init(top: 6, right: 8, bottom: 4, left: 5))
        StackLayoutEngine.arrange(&row)
        #expect(row.children[1].frame == overlay.frame)
        #expect(row.children[3].frame == CGRect(x: 42, y: 6, width: 120, height: 50))
        row.children[2].constraints = NodeConstraints()
        row.children[2].constraints?.reservesHiddenSpace = true
        StackLayoutEngine.arrange(&row)
        #expect(row.children[3].frame == CGRect(x: 79, y: 6, width: 83, height: 50))
    }

    @Test func fitStackWithNoChildrenKeepsOnlyPadding() {
        var row = DesignNode(kind: .frame)
        row.stackLayout = StackLayout(axis: .vertical, padding: .init(top: 6, right: 8, bottom: 4, left: 5), sizing: .fit)
        row.stackLayout?.fitCrossAxis = true
        StackLayoutEngine.arrange(&row)
        #expect(row.frame.size == CGSize(width: 13, height: 10))
    }
}
