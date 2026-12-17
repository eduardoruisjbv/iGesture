import Vision

struct HandLandmark {
    let joint: VNHumanHandPoseObservation.JointName
    let position: CGPoint
    let confidence: Float
}
