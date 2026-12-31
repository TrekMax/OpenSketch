import CoreGraphics

/// Each render cache owns its bitmaps. Hits touch one entry; only an eviction
/// scans the bounded set, without comparing large Data keys in recency order.
final class BitmapCache<Key: Hashable> {
    private struct Entry {
        let image: CGImage
        let cost: Int
        var lastUse: UInt64
    }

    private let byteLimit: Int
    private let countLimit: Int
    private var entries: [Key: Entry] = [:]
    private var bytes = 0
    private var clock: UInt64 = 0

    init(byteLimit: Int, countLimit: Int) {
        precondition(byteLimit > 0 && countLimit > 0)
        self.byteLimit = byteLimit
        self.countLimit = countLimit
    }

    var count: Int { entries.count }
    var isEmpty: Bool { entries.isEmpty }

    subscript(_ key: Key, matching size: CGSize? = nil) -> CGImage? {
        guard let index = entries.index(forKey: key) else { return nil }
        let image = entries.values[index].image
        if let size, size != CGSize(width: image.width, height: image.height) { return nil }
        clock += 1
        entries.values[index].lastUse = clock
        return image
    }

    func store(_ image: CGImage, for key: Key, sourceBytes: Int) {
        guard sourceBytes <= byteLimit, image.height > 0,
              image.bytesPerRow <= (byteLimit - sourceBytes) / image.height else { return }
        let cost = image.bytesPerRow * image.height + sourceBytes
        if let replaced = entries.removeValue(forKey: key) { bytes -= replaced.cost }
        while entries.count >= countLimit || bytes > byteLimit - cost {
            guard let oldest = entries.min(by: { $0.value.lastUse < $1.value.lastUse }) else { break }
            entries.removeValue(forKey: oldest.key)
            bytes -= oldest.value.cost
        }
        clock += 1
        entries[key] = Entry(image: image, cost: cost, lastUse: clock)
        bytes += cost
    }
}
