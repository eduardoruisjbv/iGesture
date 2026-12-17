import AppKit
import AVFoundation
import Combine
import CoreImage
import Vision
import os

enum CameraState: Equatable {
    case idle, requesting, starting, running, stopping, denied, restricted, failed(String)
}

struct PreviewFrame {
    let time: TimeInterval
    let image: CGImage
    let landmarks: [HandLandmark]
}

@MainActor
final class CameraService: ObservableObject {
    @Published private(set) var state: CameraState = .idle
    @Published private(set) var frame: PreviewFrame?
    private let queue = DispatchQueue(label: "iGesture.capture", qos: .userInitiated)
    private var worker: CaptureWorker?
    private var generation = UUID()
    @Published private(set) var point: CGPoint?
    @Published private(set) var action = Gesture.move
    @Published private(set) var global = false
    @Published private(set) var paused = false
    @Published private(set) var notice: String?
    private var engine = GestureEngine()
    private let pointer = PointerOutput()
    private var escapeMonitor: Any?
    private var deadline: Timer?
    private let timeout: TimeInterval = 0.35

    func pause() {
        disableGlobal()
        paused = true
    }

    func resume() {
        paused = false
    }

    func disableGlobal() {
        pointer.stop()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        deadline?.invalidate()
        deadline = nil
        global = false
        engine = GestureEngine()
        point = nil
        action = .move
        notice = nil
    }

    func enableGlobal() {
        guard state == .running, !paused, !global, point != nil else { return }
        guard pointer.trusted else {
            notice = "Autorize o iGesture em Ajustes do Sistema → Privacidade e Segurança → Acessibilidade e tente novamente."
            return
        }
        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.pause() }
        }
        guard escapeMonitor != nil else {
            notice = "Esc indisponível. Controle global desativado."
            return
        }
        engine = GestureEngine()
        action = .move
        notice = nil
        global = true
    }

    private func lostHand() {
        guard point != nil || global else { return }
        let wasGlobal = global
        let message = notice
        disableGlobal()
        notice = wasGlobal ? "Rastreamento perdido. Controle global desativado." : message
    }

    private func track(_ frame: PreviewFrame) {
        guard !paused, state == .running else { return }
        let age = ProcessInfo.processInfo.systemUptime - frame.time
        guard age < timeout,
              let sample = engine.update(frame.landmarks, at: frame.time) else {
            lostHand()
            return
        }
        // A stalled capture queue may never deliver an empty frame.
        if deadline == nil {
            let timer = Timer(timeInterval: timeout, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.lostHand() }
            }
            deadline = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        deadline?.fireDate = Date(timeIntervalSinceNow: timeout - age)
        point = sample.point
        if global && !pointer.send(sample.gesture, at: sample.point) {
            disableGlobal()
            notice = "Controle global interrompido. Confira a permissão de Acessibilidade."
            return
        }
        switch (action, sample.gesture) {
        case (.click, .move), (.release, .move), (.rightClick, .pinch): break
        default: action = sample.gesture
        }
    }

    func start() {
        switch state {
        case .starting, .running, .requesting, .stopping: return
        default: break
        }
        let token = UUID()
        generation = token
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: begin(token)
        case .notDetermined:
            state = .requesting
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    if granted { self.begin(token) } else { self.state = .denied }
                }
            }
        case .restricted: state = .restricted
        default: state = .denied
        }
    }

    private func begin(_ token: UUID) {
        state = .starting
        let worker = CaptureWorker(queue: queue, update: { [weak self] status in
            guard let self, self.generation == token else { return }
            if case .failed = status { self.finish(with: status) }
            else { self.state = status }
        }, deliver: { [weak self] frame in
            guard let self, self.generation == token else { return }
            self.frame = frame
            self.track(frame)
        })
        self.worker = worker
        queue.async { worker.start() }
    }

    func stop() {
        finish(with: .idle)
    }

    private func finish(with finalState: CameraState) {
        disableGlobal()
        paused = false
        guard state != .stopping else { return }
        generation = UUID()
        frame = nil
        guard let worker else {
            state = finalState
            return
        }
        state = .stopping
        worker.cancel()
        self.worker = nil
        queue.async {
            worker.stop()
            DispatchQueue.main.async { self.state = finalState }
        }
    }
}

// Session and Vision state are confined to the serial capture queue.
// Only the locked cancellation flag and delivery semaphore cross queues.
private final class CaptureWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    func cancel() {
        cancelled.withLock { $0 = true }
    }

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let request = VNDetectHumanHandPoseRequest()
    private let context = CIContext()
    private let queue: DispatchQueue
    private let update: @MainActor (CameraState) -> Void
    private let deliver: @MainActor (PreviewFrame) -> Void
    private let deliverySlot = DispatchSemaphore(value: 1)
    private var observers: [NSObjectProtocol] = []

    init(queue: DispatchQueue, update: @escaping @MainActor (CameraState) -> Void,
         deliver: @escaping @MainActor (PreviewFrame) -> Void) {
        self.queue = queue
        self.update = update
        self.deliver = deliver
        super.init()
        request.maximumHandCount = 1
    }

    private func publish(_ state: CameraState) {
        DispatchQueue.main.async { self.update(state) }
    }

    func start() {
        guard !cancelled.withLock({ $0 }) else { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                ?? AVCaptureDevice.default(for: .video) else {
            publish(.failed("Nenhuma câmera disponível."))
            return
        }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            publish(.failed("Não foi possível abrir a câmera."))
            return
        }
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            publish(.failed("Não foi possível configurar a prévia."))
            return
        }
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) {
                [weak self] _ in self?.publish(.failed("A captura foi interrompida. Tente iniciar novamente."))
            })
        }
        guard !cancelled.withLock({ $0 }) else { return }
        session.startRunning()
        publish(session.isRunning ? .running : .failed("Não foi possível iniciar a captura."))
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        output.setSampleBufferDelegate(nil, queue: nil)
        session.stopRunning()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard !cancelled.withLock({ $0 }),
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              deliverySlot.wait(timeout: .now()) == .success else { return }
        let time = ProcessInfo.processInfo.systemUptime
        let input = CIImage(cvPixelBuffer: buffer)
        guard let image = context.createCGImage(input, from: input.extent) else {
            deliverySlot.signal()
            return
        }
        var landmarks: [HandLandmark] = []
        do {
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
            if let hand = request.results?.first {
                landmarks = try hand.recognizedPoints(.all).compactMap { joint, point in
                    guard point.confidence > 0 else { return nil }
                    return HandLandmark(joint: joint, position: CGPoint(x: point.x, y: 1 - point.y),
                                        confidence: point.confidence)
                }
            }
        } catch {
            deliverySlot.signal()
            publish(.failed("Não foi possível analisar a mão neste quadro."))
            return
        }
        let frame = PreviewFrame(time: time, image: image, landmarks: landmarks)
        DispatchQueue.main.async {
            self.deliver(frame)
            self.deliverySlot.signal()
        }
    }
}
