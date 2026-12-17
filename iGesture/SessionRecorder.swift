#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Uma linha de gravação: só coordenadas da mão, nunca imagem.
struct RecordedFrame: Codable {
    let t: Double
    let aspect: Double
    let joints: [String: [Double]]
    let events: [String]
    let engaged: Bool
    let latencyMs: Double?

    var landmarks: [HandLandmark] {
        joints.compactMap { name, v in
            guard let joint = Joint(rawValue: name), v.count == 3 else { return nil }
            return HandLandmark(joint: joint, position: CGPoint(x: v[0], y: v[1]), confidence: Float(v[2]))
        }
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
