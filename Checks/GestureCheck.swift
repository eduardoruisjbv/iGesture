import Vision

@main
struct GestureCheck {
    static func main() {
        var engine = GestureEngine()
        func sample(_ time: TimeInterval, thumb: CGFloat, middle: CGFloat = 0.6, y: CGFloat = 0.3) -> Gesture? {
            let points: [(VNHumanHandPoseObservation.JointName, CGFloat, CGFloat)] = [
                (.indexMCP, 0.4, 0.6), (.littleMCP, 0.6, 0.6),
                (.indexTip, 0.4, y), (.middleTip, middle, y), (.middlePIP, middle, 0.5), (.thumbTip, thumb, 0.3)
            ]
            return engine.update(points.map {
                HandLandmark(joint: $0.0, position: CGPoint(x: $0.1, y: $0.2), confidence: 1)
            }, at: time)?.gesture
        }
        assert(sample(0, thumb: 0.2) == .move)
        assert(sample(0.1, thumb: 0.4) == .pinch)
        assert(sample(0.2, thumb: 0.2) == .click)
        assert(sample(0.3, thumb: 0.2) == .move)
        assert(sample(0.4, thumb: 0.4) == .pinch)
        assert(sample(0.8, thumb: 0.4) == .drag)
        assert(engine.update([], at: 0.9) == nil)
        assert(sample(1, thumb: 0.4) == .pinch)
        assert(sample(1.5, thumb: 0.2) == .move)
        assert(sample(1.6, thumb: 0.6) == .rightClick)
        assert(sample(1.7, thumb: 0.6) == .pinch)
        assert(sample(1.8, thumb: 0.2, middle: 0.44) == .scroll(0))
        assert(sample(1.9, thumb: 0.2, middle: 0.44, y: 0.05) == .scroll(225))
    }
}
