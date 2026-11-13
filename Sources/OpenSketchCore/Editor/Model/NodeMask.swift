import Foundation

/// Indirect storage avoids inflating every recursive DesignNode value.
public indirect enum NodeMask: Codable, Equatable, Sendable {
    case content(region: CGRect, nodes: [DesignNode], alphaOnly: Bool)
    public var region: CGRect { switch self { case .content(let r, _, _): r } }
    public var nodes: [DesignNode] { switch self { case .content(_, let n, _): n } }
    public var alphaOnly: Bool { switch self { case .content(_, _, let a): a } }
    public func cloned() -> NodeMask { .content(region: region, nodes: nodes.map { $0.cloned() }, alphaOnly: alphaOnly) }
    public func hasSameContent(as other: NodeMask) -> Bool {
        let identity = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        func normalized(_ node: DesignNode) -> DesignNode {
            var node = node; node.id = identity
            node.children = node.children.map(normalized)
            if let mask = node.mask { node.mask = .content(region: mask.region, nodes: mask.nodes.map(normalized), alphaOnly: mask.alphaOnly) }
            return node
        }
        return region == other.region && alphaOnly == other.alphaOnly && nodes.map(normalized) == other.nodes.map(normalized)
    }
}
