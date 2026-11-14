import CoreGraphics
import OpenSketchCore

struct SVGTextPath {
    var points: [CGPoint]
    private var breaks: Set<Int> = []
    var startOffset: Double
    var length: Double { points.indices.dropFirst().filter{!breaks.contains($0)}.reduce(0){$0+hypot(points[$1].x-points[$1-1].x,points[$1].y-points[$1-1].y)} }
    func location(at distance: Double) -> (CGPoint, Double)? {
        guard distance >= 0 else { return nil }
        var remaining = distance
        for index in points.indices.dropFirst() where !breaks.contains(index) {
            let a=points[index-1],b=points[index]
            let length = hypot(b.x - a.x, b.y - a.y)
            if remaining <= length && length > 0 {
                let t = remaining / length
                return (CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), atan2(b.y - a.y, b.x - a.x) * 180 / .pi)
            }
            remaining -= length
        }
        return nil
    }
    init(path: VectorPath, transform: CGAffineTransform, startOffset: Double = 0) {
        points = []; self.startOffset = startOffset
        var current = CGPoint.zero, start = CGPoint.zero
        func flatten(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, depth: Int) {
            let chord = hypot(d.x - a.x, d.y - a.y)
            let polygon = hypot(b.x - a.x,b.y - a.y) + hypot(c.x - b.x,c.y - b.y) + hypot(d.x - c.x,d.y - c.y)
            if polygon - chord < 0.01 || depth >= 12 { points.append(d); return }
            func mid(_ p: CGPoint,_ q: CGPoint) -> CGPoint { CGPoint(x:(p.x+q.x)/2,y:(p.y+q.y)/2) }
            let ab=mid(a,b), bc=mid(b,c), cd=mid(c,d), abc=mid(ab,bc), bcd=mid(bc,cd), center=mid(abc,bcd)
            flatten(a,ab,abc,center,depth:depth+1); flatten(center,bcd,cd,d,depth:depth+1)
        }
        for command in path.commands {
            switch command {
            case .move(let p): current=p.applying(transform);start=current; breaks.insert(points.count);points.append(current)
            case .line(let p): current=p.applying(transform);points.append(current)
            case .cubic(let b,let c,let d):
                let end=d.applying(transform);flatten(current,b.applying(transform),c.applying(transform),end,depth:0);current=end
            case .close: current=start;points.append(current)
            }
        }
    }
}
