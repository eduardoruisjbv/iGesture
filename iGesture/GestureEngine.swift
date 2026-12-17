import Vision

enum Gesture: Equatable {
    case move, pinch, click, drag, release, rightClick, scroll(Int32)
}

struct GestureEngine {
    private enum Mode {
        case waiting, pointing, left(TimeInterval), dragging, right, scrolling(CGFloat)
    }

    private var mode = Mode.waiting
    private var cursor = CGPoint.zero

    mutating func update(_ landmarks: [HandLandmark], at time: TimeInterval) -> (point: CGPoint, gesture: Gesture)? {
        func point(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let p = landmarks.first(where: { $0.joint == joint && $0.confidence >= 0.3 })?.position,
                  (0...1).contains(p.x), (0...1).contains(p.y) else { return nil }
            return CGPoint(x: 1 - p.x, y: p.y)
        }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot(a.x - b.x, a.y - b.y)
        }

        guard let index = point(.indexTip), let middle = point(.middleTip), let thumb = point(.thumbTip),
              let base = point(.indexMCP), let little = point(.littleMCP), distance(base, little) > 0.03 else {
            self = GestureEngine()
            return nil
        }
        let width = distance(base, little)
        let left = distance(index, thumb) / width
        let right = distance(middle, thumb) / width

        // A wider opening to release prevents chatter near the pinch threshold.
        switch mode {
        case .waiting:
            cursor = index
            guard min(left, right) > 0.45 else { return (cursor, .pinch) }
            mode = .pointing
        case .left(let start):
            if left > 0.45 {
                mode = .waiting
                return (cursor, time - start < 0.35 ? .click : .release)
            }
            guard time - start >= 0.35 else { return (cursor, .pinch) }
            mode = .dragging
            cursor = index
            return (cursor, .drag)
        case .dragging:
            if left > 0.45 {
                mode = .waiting
                return (cursor, .release)
            }
            cursor = index
            return (cursor, .drag)
        case .right:
            guard min(left, right) > 0.45 else { return (cursor, .pinch) }
            mode = .pointing
        case .scrolling(let y):
            if distance(index, middle) < width * 0.48 {
                let delta = Int32((y - index.y) * 900)
                if abs(delta) >= 4 {
                    mode = .scrolling(index.y)
                    return (cursor, .scroll(delta))
                }
                return (cursor, .scroll(0))
            }
            mode = .waiting
            return (cursor, .move)
        case .pointing: break
        }

        if min(left, right) < 0.28 {
            if left <= right {
                mode = .left(time)
                return (cursor, .pinch)
            }
            mode = .right
            return (cursor, .rightClick)
        }
        if distance(index, middle) < width * 0.35,
           let pip = point(.middlePIP), middle.y < pip.y, index.y < base.y {
            mode = .scrolling(index.y)
            return (cursor, .scroll(0))
        }
        cursor = CGPoint(x: (index.x + cursor.x) / 2, y: (index.y + cursor.y) / 2)
        return (cursor, .move)
    }
}
