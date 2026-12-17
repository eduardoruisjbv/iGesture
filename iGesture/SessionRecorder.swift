#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct RecordedHand: Codable {
    let side: Side?
    let joints: [String: [Double]]

    init(_ hand: Hand) {
        side = hand.side
        var j: [String: [Double]] = [:]
        for l in hand.landmarks { j[l.joint.rawValue] = [Double(l.position.x), Double(l.position.y), Double(l.confidence)] }
        joints = j
    }

    var hand: Hand { Hand(side: side, landmarks: Self.landmarks(joints)) }

    static func landmarks(_ joints: [String: [Double]]) -> [HandLandmark] {
        joints.compactMap { name, v in
            guard let joint = Joint(rawValue: name), v.count == 3 else { return nil }
            return HandLandmark(joint: joint, position: CGPoint(x: v[0], y: v[1]), confidence: Float(v[2]))
        }
    }
}

/// Uma linha de gravação: só coordenadas da mão, nunca imagem.
struct RecordedFrame: Codable {
    let t: Double
    let aspect: Double
    var camera: String?
    var hands: [RecordedHand]?
    /// Formato da primeira versão, com uma mão só.
    var joints: [String: [Double]]?
    let events: [String]
    let engaged: Bool
    var captureMs: Double?
    var visionMs: Double?

    var allHands: [Hand] {
        if let hands { return hands.map(\.hand) }
        guard let joints, !joints.isEmpty else { return [] }
        return [Hand(side: nil, landmarks: RecordedHand.landmarks(joints))]
    }
}

final class SessionRecorder {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("iGesture", isDirectory: true)
    }

    private let handle: FileHandle
    private let encoder = JSONEncoder()

    init() throws {
        handle = try Self.create(prefix: "gravacao", ext: "jsonl")
    }

    static func create(prefix: String, ext: String) throws -> FileHandle {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = folder.appendingPathComponent("\(prefix)_\(format.string(from: Date())).\(ext)")
        try Data().write(to: url)
        return try FileHandle(forWritingTo: url)
    }

    func write(_ frame: RecordedFrame) throws {
        var data = try encoder.encode(frame)
        data.append(10)
        try handle.write(contentsOf: data)
    }

    func close() { try? handle.close() }
}
