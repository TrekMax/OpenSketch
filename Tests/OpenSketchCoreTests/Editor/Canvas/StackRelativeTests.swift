import Foundation
import Testing
@testable import OpenSketchCore

struct StackRelativeTests {
    private func box(_ width: Double, _ height: Double) -> DesignNode {
        DesignNode(kind: .rectangle, frame: .init(x: 0, y: 0, width: width, height: height))
    }

    // Inject the wire fields independently, so old readers that silently
    // drop responsive constraints are covered as well as the layout solver.
    private func relative(_ values: [String: Double]) throws -> NodeConstraints {
        let data = try JSONEncoder().encode(NodeConstraints())
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for (key, value) in values { object[key] = value }
        return try JSONDecoder().decode(NodeConstraints.self, from: JSONSerialization.data(withJSONObject: object))
    }

    @Test func fixedItemsPaddingAndGapsAreDeductedBeforePercentagesAndFill() throws {
        var percentage = box(20, 20)
        percentage.constraints = try relative(["relativeWidth": 30, "relativeHeight": 50])
        var remaining = box(20, 20)
        remaining.constraints = NodeConstraints(fixedWidth: false)
        var row = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 220, height: 80),
                             children: [box(40, 12), percentage, remaining])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 5,
                                      padding: .init(top: 10, right: 10, bottom: 10, left: 10), alignment: .center)
        StackLayoutEngine.arrange(&row)
        #expect(row.children[1].frame == CGRect(x: 55, y: 25, width: 45, height: 30))
        #expect(row.children[2].frame == CGRect(x: 105, y: 30, width: 105, height: 20))
        let before = DesignDocument(pages: [.init(nodes: [row])])
        let reopened = try DocumentCodec.decode(DocumentCodec.encode(before))
        let expanded = try ResponsiveLayoutEngine.applying(reopened, frameID: row.id,
                                                           newSize: CGSize(width: 320, height: 100))
        let children = expanded.pages[0].nodes[0].children
        #expect(children[1].frame == CGRect(x: 55, y: 30, width: 75, height: 40))
        #expect(children[2].frame.width == 175)
        #expect(try StackLayoutEngine.applying(expanded) == expanded)
    }

    @Test func verticalPercentagesUseTheSameBudgetEvenWhenOneIsCapped() throws {
        var first = box(15, 20)
        first.constraints = try relative(["relativeHeight": 50])
        first.constraints?.maxHeight = 60
        var second = box(15, 20)
        second.constraints = try relative(["relativeHeight": 50])
        var fill = box(15, 20)
        fill.constraints = NodeConstraints(fixedHeight: false)
        var column = DesignNode(kind: .frame, frame: CGRect(x: 0, y: 0, width: 90, height: 250),
                                children: [box(15, 50), first, second, fill])
        column.stackLayout = StackLayout(axis: .vertical, spacing: 0)
        StackLayoutEngine.arrange(&column)
        #expect(column.children.map(\.frame.height) == [50, 60, 100, 40])
        column.frame.size.height = 150
        StackLayoutEngine.arrange(&column)
        #expect(column.children.map(\.frame.height) == [50, 50, 50, 0.1])
    }

    @Test func invalidPercentagesAreRejected() throws {
        for fraction in [-1.0, 0.0, 101.0] {
            var node = box(10, 10)
            node.constraints = try relative(["relativeWidth": fraction])
            #expect(throws: DocumentCodecError.self) { try DocumentCodec.encode(.init(pages: [.init(nodes: [node])])) }
        }
    }
}

extension StackRelativeTests {
    @Test func nonStackParentSizesNestedStackBeforeDistributingItsItems() throws {
        var row = DesignNode(kind: .group, frame: .init(x: 10, y: 15, width: 40, height: 40),
                             children: [box(12, 8), box(10, 8)])
        row.constraints = try relative(["relativeWidth": 75, "relativeHeight": 50])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 4)
        row.stackLayout?.distribution = .spaceBetween
        let parent = DesignNode(kind: .frame, frame: .init(x: 0, y: 0, width: 200, height: 130), children: [row])
        let arranged = try StackLayoutEngine.applying(.init(pages: [.init(nodes: [parent])]))
        #expect(arranged.node(id: row.id)?.frame == CGRect(x: 10, y: 15, width: 150, height: 65))
        #expect(arranged.node(id: row.id)?.children[1].frame.minX == 140)
        let expanded = try ResponsiveLayoutEngine.applying(arranged, frameID: parent.id, newSize: CGSize(width: 300, height: 180))
        #expect(expanded.node(id: row.id)?.frame == CGRect(x: 10, y: 15, width: 225, height: 90))
        #expect(expanded.node(id: row.id)?.children[1].frame.minX == 215)
        #expect(try StackLayoutEngine.applying(expanded) == expanded)
    }

    @Test func wrappingUsesTheIntrinsicBasisAndRecomputesPerLine() throws {
        var percent = box(35, 12)
        percent.constraints = try relative(["relativeWidth": 50])
        var row = DesignNode(kind: .frame, frame: .init(x: 0, y: 0, width: 100, height: 90),
                             children: [box(50, 15), percent, box(20, 22), percent.cloned()])
        row.stackLayout = StackLayout(axis: .horizontal, spacing: 4)
        row.stackLayout?.wraps = true
        StackLayoutEngine.arrange(&row)
        #expect(row.children.map(\.frame.width) == [50, 23, 20, 38])
        #expect(row.children.map(\.frame.minY) == [0, 0, 19, 19])
        let once = row
        StackLayoutEngine.arrange(&row)
        #expect(row == once)
    }
}
