#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Sequência de alvos para medir acerto e tempo. Roda só com o ponteiro virtual.
struct TargetTest {
    enum Kind: String, Codable { case click, double, right, drag, scroll }

    struct Target {
        let kind: Kind
        let center: CGPoint // 0...1 dentro da área
        let size: Double
        var destination: CGPoint?
    }

    struct Step: Codable {
        let kind: Kind
        let size: Double
        let seconds: Double
        let misses: Int
    }

    static let targets = [
        Target(kind: .click, center: CGPoint(x: 0.5, y: 0.5), size: 80),
        Target(kind: .click, center: CGPoint(x: 0.15, y: 0.2), size: 80),
        Target(kind: .click, center: CGPoint(x: 0.85, y: 0.8), size: 80),
        Target(kind: .click, center: CGPoint(x: 0.8, y: 0.2), size: 44),
        Target(kind: .click, center: CGPoint(x: 0.2, y: 0.85), size: 44),
        Target(kind: .click, center: CGPoint(x: 0.5, y: 0.9), size: 44),
        Target(kind: .click, center: CGPoint(x: 0.35, y: 0.35), size: 24),
        Target(kind: .click, center: CGPoint(x: 0.7, y: 0.6), size: 24),
        Target(kind: .double, center: CGPoint(x: 0.5, y: 0.3), size: 64),
        Target(kind: .right, center: CGPoint(x: 0.3, y: 0.6), size: 64),
        Target(kind: .drag, center: CGPoint(x: 0.2, y: 0.3), size: 64, destination: CGPoint(x: 0.75, y: 0.7)),
        Target(kind: .scroll, center: CGPoint(x: 0.5, y: 0.5), size: 120)
    ]

    private(set) var steps: [Step] = []
    private(set) var misses = 0
    private(set) var grabbed = false
    private(set) var scrolled = 0.0
    private var started: TimeInterval
    static let scrollGoal = 600.0

    init(at time: TimeInterval) { started = time }

    var current: Target? { steps.count < Self.targets.count ? Self.targets[steps.count] : nil }
    var totalMisses: Int { steps.reduce(misses) { $0 + $1.misses } }
    var averageSeconds: Double { steps.isEmpty ? 0 : steps.reduce(0) { $0 + $1.seconds } / Double(steps.count) }

    mutating func handle(_ event: GestureEvent, cursor: CGPoint, area: CGSize, at time: TimeInterval) {
        guard let target = current else { return }
        func inside(_ center: CGPoint) -> Bool {
            hypot(cursor.x - center.x * area.width, cursor.y - center.y * area.height) <= target.size / 2
        }
        let hit = inside(target.center)
        switch (target.kind, event) {
        case (.click, .down):
            hit ? advance(target, time) : miss()
        case (.double, .down(let count)):
            if !hit { miss() } else if count == 2 { advance(target, time) }
        case (.right, .rightClick):
            hit ? advance(target, time) : miss()
        case (.drag, .down):
            if hit { grabbed = true } else { miss() }
        case (.drag, .up):
            guard grabbed, let destination = target.destination else { return }
            grabbed = false
            inside(destination) ? advance(target, time) : miss()
        case (.scroll, .scroll(let amount)):
            scrolled += abs(amount)
            if scrolled >= Self.scrollGoal { advance(target, time) }
        case (_, .down), (_, .rightClick):
            miss()
        default: break
        }
    }

    private mutating func miss() { misses += 1 }

    /// Pula um alvo que não sai, contando o tempo gasto e um erro.
    mutating func skip(at time: TimeInterval) {
        guard let target = current else { return }
        misses += 1
        advance(target, time)
    }

    private mutating func advance(_ target: Target, _ time: TimeInterval) {
        steps.append(Step(kind: target.kind, size: target.size, seconds: time - started, misses: misses))
        misses = 0
        grabbed = false
        scrolled = 0
        started = time
    }
}
