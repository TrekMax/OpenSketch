import Foundation

extension DocumentCodec {
    /// Reuse a fully encoded snapshot only for scalar changes. No IDs, links,
    /// subtrees, resources or path counts may change on the incremental path.
    package struct EditValidation: Sendable {
        private let snapshot: DesignDocument
        private let remaining: Int

        package init(validating document: DesignDocument) throws {
            remaining = maximumDataBytes - (try DocumentCodec.validatedByteCount(document))
            snapshot = document
        }

        private init(_ document: DesignDocument, remaining: Int) {
            self.snapshot = document
            self.remaining = remaining
        }

        package func checking(_ candidate: DesignDocument) throws -> Self {
            var budget = remaining
            var changed: [DesignNode] = []
            func compare(_ old: [DesignNode], _ new: [DesignNode]) -> Bool {
                guard old.count == new.count else { return false }
                for i in new.indices where old[i] != new[i] {
                    var a = old[i], b = new[i]
                    if a.children != b.children && !compare(a.children, b.children) { return false }
                    a.children = []
                    b.children = []
                    if a == b { continue }

                    // A scalar edit can add at most six JSON bytes per UTF-8 byte.
                    // 2 KiB covers numeric values, optional keys and pretty-print
                    // indentation for the optional weight and baseline.
                    budget -= 2048
                    // Four optional text keys can add indentation at maximum depth.
                    if a.textSizing != b.textSizing || a.lineHeight != b.lineHeight ||
                        a.characterSpacing != b.characterSpacing || a.paragraphSpacing != b.paragraphSpacing {
                        budget -= 2048
                    }
                    if a.name != b.name { budget -= 6 * b.name.utf8.count }
                    if a.text != b.text { budget -= 6 * b.text.utf8.count }
                    if a.fontName != b.fontName { budget -= 6 * b.fontName.utf8.count }
                    guard budget >= 0 else { return false }
                    a.name = b.name
                    a.text = b.text
                    a.fontName = b.fontName
                    a.fontWeight = b.fontWeight
                    a.fontSize = b.fontSize
                    a.textBaseline = b.textBaseline
                    a.textAlignment = b.textAlignment
                    a.textSizing = b.textSizing
                    a.lineHeight = b.lineHeight
                    a.characterSpacing = b.characterSpacing
                    a.paragraphSpacing = b.paragraphSpacing
                    a.frame = b.frame
                    a.rotation = b.rotation
                    a.isVisible = b.isVisible
                    a.isLocked = b.isLocked
                    a.style.opacity = b.style.opacity
                    a.style.strokeWidth = b.style.strokeWidth
                    a.style.cornerRadius = b.style.cornerRadius
                    guard a == b else { return false }
                    // Already checked and unchanged. Keep validation independent
                    // of the size of images, paths and nested effect trees.
                    b.image = nil
                    b.mask = nil
                    b.clip = nil
                    b.booleanSource = nil
                    b.filter = nil
                    b.path = VectorPath()
                    b.style = NodeStyle(strokeWidth: b.style.strokeWidth, opacity: b.style.opacity,
                                        cornerRadius: b.style.cornerRadius)
                    changed.append(b)
                }
                return true
            }
            var header = candidate
            header.pages = snapshot.pages
            guard header == snapshot, candidate.pages.count == snapshot.pages.count else {
                return try Self(validating: candidate)
            }
            for i in candidate.pages.indices where candidate.pages[i] != snapshot.pages[i] {
                var page = candidate.pages[i]
                let nodes = page.nodes
                let old = snapshot.pages[i]
                page.nodes = old.nodes
                guard page == old, compare(old.nodes, nodes) else { return try Self(validating: candidate) }
            }
            if !changed.isEmpty {
                _ = try DocumentCodec.encode(DesignDocument(pages: [DesignPage(nodes: changed)]))
            }
            return Self(candidate, remaining: budget)
        }
    }
}
