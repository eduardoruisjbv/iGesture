import AVFoundation
import CoreImage
import CoreML
import Vision
import os

struct CameraFrame {
    let camera: String
    let time: TimeInterval
    /// Segundos entre a captura e a chegada do quadro, e depois no reconhecimento.
    let captureDelay: Double?
    let visionTime: Double
    let aspect: Double
    let size: CGSize
    let hands: [Hand]
    let image: CGImage?
}

/// Onde o reconhecimento roda. A medição escolhe o melhor para este Mac.
enum Compute: String, CaseIterable {
    case auto = "Automático", neural = "Neural Engine", neuralGPU = "Neural Engine + GPU", neuralCPU = "Neural Engine + CPU"
    case gpu = "GPU", gpuCPU = "GPU + CPU", cpu = "CPU"

    /// O Vision tem dois estágios: a rede neural e o acabamento dos pontos. Cada um pode ir para um processador.
    func matches(_ device: MLComputeDevice, main: Bool) -> Bool {
        let wanted: Compute
        switch self {
        case .neuralGPU: wanted = main ? .neural : .gpu
        case .neuralCPU: wanted = main ? .neural : .cpu
        case .gpuCPU: wanted = main ? .gpu : .cpu
        default: wanted = self
        }
        switch (wanted, device) {
        case (.neural, .neuralEngine), (.gpu, .gpu), (.cpu, .cpu): return true
        default: return false
        }
    }
}

enum WorkerStatus: Equatable { case running, failed(String) }

/// Uma câmera. Sessão e Vision ficam presos à fila serial; só `control` e o semáforo cruzam filas.
final class CaptureWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Control {
        var cancelled = false
        /// Intervalo mínimo entre reconhecimentos. Zero usa todos os quadros.
        var interval = 0.0
        var preview = false
        var tier = PowerPlan.Tier.watching
        var compute = Compute.auto
        /// Na medição, todos analisam a mesma imagem.
        var measuring = false
    }

    private static let names: [VNHumanHandPoseObservation.JointName: Joint] = [
        .wrist: .wrist,
        .thumbCMC: .thumbCMC, .thumbMP: .thumbMP, .thumbIP: .thumbIP, .thumbTip: .thumbTip,
        .indexMCP: .indexMCP, .indexPIP: .indexPIP, .indexDIP: .indexDIP, .indexTip: .indexTip,
        .middleMCP: .middleMCP, .middlePIP: .middlePIP, .middleDIP: .middleDIP, .middleTip: .middleTip,
        .ringMCP: .ringMCP, .ringPIP: .ringPIP, .ringDIP: .ringDIP, .ringTip: .ringTip,
        .littleMCP: .littleMCP, .littlePIP: .littlePIP, .littleDIP: .littleDIP, .littleTip: .littleTip
    ]

    let id: String
    private let device: AVCaptureDevice
    private let queue: DispatchQueue
    private let control = OSAllocatedUnfairLock(initialState: Control())
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    /// Some da memória quando fica muito tempo sem uso, e volta no primeiro movimento.
    private var request: VNDetectHumanHandPoseRequest?
    private var gate = MotionGate()
    private var lastVision = 0.0
    private var context: CIContext?
    private let update: @MainActor (WorkerStatus) -> Void
    private let deliver: @MainActor (CameraFrame) -> Void
    private let deliverySlot = DispatchSemaphore(value: 1)
    private var observers: [NSObjectProtocol] = []
    private var lastRun = 0.0
    private var lastImage = 0.0
    private var compute = Compute.auto
    private var tier = PowerPlan.Tier.watching
    /// Duração de quadro no ritmo cheio. Inválida quer dizer o padrão da câmera.
    private var fullPace = CMTime.invalid
    private var reference: (buffer: CVPixelBuffer, hands: Int)?

    init(device: AVCaptureDevice, update: @escaping @MainActor (WorkerStatus) -> Void,
         deliver: @escaping @MainActor (CameraFrame) -> Void) {
        id = device.uniqueID
        self.device = device
        queue = DispatchQueue(label: "iGesture.camera", qos: .userInteractive)
        self.update = update
        self.deliver = deliver
        super.init()
    }

    func set(interval: Double, preview: Bool, tier: PowerPlan.Tier, compute: Compute, measuring: Bool = false) {
        control.withLock {
            $0.measuring = measuring
            $0.interval = interval
            $0.preview = preview
            $0.tier = tier
            $0.compute = compute
        }
    }

    private func ready(_ state: Control) -> VNDetectHumanHandPoseRequest {
        let request: VNDetectHumanHandPoseRequest
        if let old = self.request, state.compute == compute {
            request = old
        } else {
            request = VNDetectHumanHandPoseRequest()
            request.maximumHandCount = 2
            compute = state.compute
            if compute != .auto, let stages = try? request.supportedComputeStageDevices {
                for (stage, devices) in stages {
                    request.setComputeDevice(devices.first { compute.matches($0, main: stage == .main) }, for: stage)
                }
            }
            self.request = request
        }
        return request
    }

    /// Ajusta o ritmo da câmera ao nível de uso.
    private func settle(_ next: PowerPlan.Tier) {
        guard next != tier else { return }
        tier = next
        gate = MotionGate()
        var pace = fullPace
        if next != .full {
            let wanted = next == .resting ? 5.0 : 15.0
            // Nem toda câmera aceita ritmos baixos: usa o menor que ela permite.
            let ranges = device.activeFormat.videoSupportedFrameRateRanges
            guard let range = ranges.min(by: { $0.minFrameRate < $1.minFrameRate }) else { return }
            let rate = max(wanted, range.minFrameRate.rounded(.up))
            guard rate <= range.maxFrameRate else { return }
            pace = CMTime(value: 1, timescale: CMTimeScale(rate))
        }
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.activeVideoMinFrameDuration = pace
        device.unlockForConfiguration()
        if next == .resting {
            context = nil
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// Média de claridade em 24 por 14 blocos, lendo 16 pontos de cada um.
    private func thumbnail(_ buffer: CVPixelBuffer) -> [UInt8] {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return [] }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let w = CVPixelBufferGetWidthOfPlane(buffer, 0) / MotionGate.columns
        let h = CVPixelBufferGetHeightOfPlane(buffer, 0) / MotionGate.rows
        guard w >= 4, h >= 4 else { return [] }
        var out = [UInt8](repeating: 0, count: MotionGate.columns * MotionGate.rows)
        for r in 0..<MotionGate.rows {
            for c in 0..<MotionGate.columns {
                var sum = 0
                for y in 0..<4 {
                    for x in 0..<4 { sum += Int(base[(r * h + y * h / 4) * stride + c * w + x * w / 4]) }
                }
                out[r * MotionGate.columns + c] = UInt8(sum / 16)
            }
        }
        return out
    }

    func start() { queue.async { self.open() } }

    func stop(then done: @escaping @MainActor () -> Void) {
        control.withLock { $0.cancelled = true }
        queue.async {
            for observer in self.observers { NotificationCenter.default.removeObserver(observer) }
            self.observers.removeAll()
            self.output.setSampleBufferDelegate(nil, queue: nil)
            self.session.stopRunning()
            DispatchQueue.main.async { done() }
        }
    }

    private var cancelled: Bool { control.withLock { $0.cancelled } }

    private func publish(_ status: WorkerStatus) {
        DispatchQueue.main.async { self.update(status) }
    }

    private func open() {
        guard !cancelled else { return }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            return publish(.failed("Não foi possível abrir a câmera."))
        }
        session.beginConfiguration()
        session.addInput(input)
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            return publish(.failed("Não foi possível configurar a câmera."))
        }
        output.alwaysDiscardsLateVideoFrames = true
        // Formato nativo da câmera: evita converter cada quadro para RGB.
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        session.commitConfiguration()
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) {
                [weak self] _ in self?.publish(.failed("A captura foi interrompida."))
            })
        }
        guard !cancelled else { return }
        // Se a câmera faz 60 quadros por segundo, como a do iPhone, usa. Segura a trava até iniciar,
        // porque a sessão trocaria o formato de volta.
        let fast = device.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return (640...1920).contains(size.width) && size.width > size.height
                && format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 60 && $0.maxFrameRate >= 60 }
        }.min { CMVideoFormatDescriptionGetDimensions($0.formatDescription).width < CMVideoFormatDescriptionGetDimensions($1.formatDescription).width }
        let locked = fast != nil && (try? device.lockForConfiguration()) != nil
        if locked, let fast {
            device.activeFormat = fast
            fullPace = CMTime(value: 1, timescale: 60)
            device.activeVideoMinFrameDuration = fullPace
        }
        session.startRunning()
        if locked { device.unlockForConfiguration() }
        publish(session.isRunning ? .running : .failed("Não foi possível iniciar a captura."))
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let state = control.withLock { $0 }
        let time = ProcessInfo.processInfo.systemUptime
        guard !state.cancelled, time - lastRun >= state.interval,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              deliverySlot.wait(timeout: .now()) == .success else { return }
        settle(state.tier)
        if state.tier == .resting, !gate.open(thumbnail(buffer), at: time) {
            // Nada se mexe: nem procura mãos. Depois de 20 s assim, libera o modelo da memória.
            if self.request != nil, time - lastVision > 20 {
                self.request = nil
                malloc_zone_pressure_relief(nil, 0)
            }
            deliverySlot.signal()
            return
        }
        lastRun = time
        lastVision = time
        let request = ready(state)
        let captured = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        let delay = CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())) - captured
        var hands: [Hand] = []
        do {
            let source = state.measuring ? (reference?.buffer ?? buffer) : buffer
            try VNImageRequestHandler(cvPixelBuffer: source, orientation: .up).perform([request])
            hands = try (request.results ?? []).map { try Self.hand($0) }
            if state.measuring {
                // Fica com uma imagem que tenha mão, porque é o caso que mais custa.
                if reference == nil || (reference!.hands == 0 && !hands.isEmpty) { reference = (source, hands.count) }
                if reference!.hands == 0 { reference = nil }
            } else {
                reference = nil
            }
        } catch {
            deliverySlot.signal()
            return publish(.failed("Não foi possível analisar a imagem."))
        }
        let visionTime = ProcessInfo.processInfo.systemUptime - time
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        var image: CGImage?
        if state.preview, time - lastImage > 0.09 {
            lastImage = time
            let small = CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
            let context = self.context ?? CIContext(options: [.cacheIntermediates: false])
            self.context = context
            image = context.createCGImage(small, from: small.extent)
        } else if !state.preview {
            context = nil
        }
        let frame = CameraFrame(camera: id, time: time, captureDelay: (0..<1).contains(delay) ? delay : nil,
                                visionTime: visionTime, aspect: Double(width) / Double(height),
                                size: CGSize(width: width, height: height), hands: hands, image: image)
        DispatchQueue.main.async {
            self.deliver(frame)
            self.deliverySlot.signal()
        }
    }

    private static func hand(_ observation: VNHumanHandPoseObservation) throws -> Hand {
        let landmarks: [HandLandmark] = try observation.recognizedPoints(.all).compactMap { name, point in
            guard point.confidence > 0, let joint = names[name] else { return nil }
            return HandLandmark(joint: joint, position: CGPoint(x: point.x, y: 1 - point.y), confidence: point.confidence)
        }
        let side: Side?
        switch observation.chirality {
        case .left: side = .left
        case .right: side = .right
        default: side = nil
        }
        return Hand(side: side, landmarks: landmarks)
    }
}
