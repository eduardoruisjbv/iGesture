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
    /// Segundos entre a captura e a chegada do quadro, quando o relógio da câmera permite calcular.
    let captureDelay: Double?
    let image: CGImage
    let landmarks: [HandLandmark]
    var aspect: Double { Double(image.width) / Double(image.height) }
}

/// O que muda a cada quadro. Fica separado para a barra de menus não redesenhar 30 vezes por segundo.
@MainActor
final class LiveFeed: ObservableObject {
    struct Snapshot {
        var frame: PreviewFrame?
        var mode = GestureEngine.Mode.none
        var palmProgress = 0.0
        var pinchDistance: Double?
        var cursor = CGPoint(x: 200, y: 200)
        var pressed = false
        var fps = 0.0
        var latency: Double?
    }
    @Published var now = Snapshot()
}

@MainActor
final class CameraService: ObservableObject {
    @Published private(set) var state: CameraState = .idle
    @Published private(set) var global = false
    @Published private(set) var engaged = false
    @Published private(set) var paused = false
    @Published private(set) var recording = false
    @Published private(set) var notice: String?
    @Published private(set) var lastAction = ""
    @Published private(set) var test: TargetTest?
    @Published var settings: GestureSettings {
        didSet {
            engine.settings = settings
            UserDefaults.standard.set(settings.sensitivity, forKey: "sensitivity")
            UserDefaults.standard.set(settings.pinchEnter, forKey: "pinchEnter")
        }
    }
    let live = LiveFeed()
    var area = CGSize(width: 600, height: 400)

    private let queue = DispatchQueue(label: "iGesture.capture", qos: .userInteractive)
    private var worker: CaptureWorker?
    private var generation = UUID()
    private var engine = GestureEngine()
    private let pointer = PointerOutput()
    private var recorder: SessionRecorder?
    private var escapeMonitor: Any?
    private var deadline: Timer?
    private var activity: NSObjectProtocol?
    private var lastFrame: TimeInterval?
    private let timeout: TimeInterval = 0.35

    init() {
        var saved = GestureSettings()
        let defaults = UserDefaults.standard
        if let value = defaults.object(forKey: "sensitivity") as? Double { saved.sensitivity = value }
        if let value = defaults.object(forKey: "pinchEnter") as? Double { saved.pinchEnter = value }
        settings = saved
        engine.settings = saved
    }

    // MARK: Controle

    func pause() {
        disableGlobal()
        paused = true
    }

    func resume() { paused = false }

    /// Desliga o controle do Mac e solta qualquer botão pressionado.
    func disableGlobal() {
        pointer.stop()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        global = false
        resetEngine()
    }

    func enableGlobal() {
        guard state == .running, !paused, !global else { return }
        guard pointer.trusted else {
            pointer.askForTrust()
            notice = "Autorize o iGesture em Ajustes do Sistema → Privacidade e Segurança → Acessibilidade e clique de novo."
            return
        }
        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.pause() }
        }
        guard escapeMonitor != nil else {
            notice = "Esc indisponível. O controle do Mac continua desligado."
            return
        }
        resetEngine()
        test = nil
        notice = nil
        global = true
    }

    private func resetEngine() {
        _ = engine.reset()
        engaged = false
        live.now.pressed = false
        live.now.mode = .none
        live.now.palmProgress = 0
        lastAction = ""
    }

    // MARK: Teste de alvos e gravação

    func startTest() { test = TargetTest(at: ProcessInfo.processInfo.systemUptime) }

    func skipTarget() {
        test?.skip(at: ProcessInfo.processInfo.systemUptime)
        saveTestIfDone()
    }

    func closeTest() { test = nil }

    private func saveTestIfDone() {
        guard let test, test.current == nil else { return }
        do {
            let handle = try SessionRecorder.create(prefix: "alvos", ext: "json")
            try handle.write(contentsOf: JSONEncoder().encode(test.steps))
            try handle.close()
        } catch { notice = "Não consegui salvar o resultado: \(error.localizedDescription)" }
    }

    func toggleRecording() {
        if recording { return stopRecording() }
        do {
            recorder = try SessionRecorder()
            recording = true
        } catch { notice = "Não consegui gravar: \(error.localizedDescription)" }
    }

    private func stopRecording() {
        recorder?.close()
        recorder = nil
        recording = false
    }

    func showFiles() {
        try? FileManager.default.createDirectory(at: SessionRecorder.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(SessionRecorder.folder)
    }

    // MARK: Quadros

    private func track(_ frame: PreviewFrame) {
        guard state == .running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var snapshot = live.now
        snapshot.frame = frame
        if let lastFrame, frame.time > lastFrame {
            snapshot.fps += 0.1 * (1 / (frame.time - lastFrame) - snapshot.fps)
        }
        lastFrame = frame.time
        live.now = snapshot
        guard !paused else { return }
        guard now - frame.time < timeout else { return stalled() }
        armDeadline()

        let events = engine.update(frame.landmarks, aspect: frame.aspect, at: frame.time)
        dispatch(events, at: frame.time)
        let latency = frame.captureDelay.map { ($0 + ProcessInfo.processInfo.systemUptime - frame.time) * 1000 }
        live.now.mode = engine.mode
        live.now.palmProgress = engine.palmProgress
        live.now.pinchDistance = engine.pinchDistance
        live.now.latency = latency
        record(frame, events, latency)
    }

    private func record(_ frame: PreviewFrame, _ events: [GestureEvent], _ latency: Double?) {
        guard let recorder else { return }
        var joints: [String: [Double]] = [:]
        for l in frame.landmarks {
            joints[l.joint.rawValue] = [Double(l.position.x), Double(l.position.y), Double(l.confidence)]
        }
        do {
            try recorder.write(RecordedFrame(t: frame.time, aspect: frame.aspect, joints: joints,
                                             events: events.map { String(describing: $0) },
                                             engaged: engine.engaged, latencyMs: latency))
        } catch {
            stopRecording()
            notice = "A gravação parou: \(error.localizedDescription)"
        }
    }

    private func dispatch(_ events: [GestureEvent], at time: TimeInterval) {
        for event in events {
            switch event {
            case .engaged: engaged = true; lastAction = "Controle ligado"
            case .disengaged: engaged = false; lastAction = "Controle desligado"
            case .down(let count): live.now.pressed = true; lastAction = count == 2 ? "Clique duplo" : "Clique"
            case .up: live.now.pressed = false
            case .rightClick: lastAction = "Clique direito"
            case .move, .scroll: break
            }
            if global {
                guard pointer.send(event) else {
                    disableGlobal()
                    notice = "Controle do Mac interrompido. Confira a permissão de Acessibilidade."
                    return
                }
                continue
            }
            if case .move(let dx, let dy) = event {
                live.now.cursor = CGPoint(x: min(max(live.now.cursor.x + dx, 0), area.width),
                                          y: min(max(live.now.cursor.y + dy, 0), area.height))
            } else if test?.current != nil {
                test?.handle(event, cursor: live.now.cursor, area: area, at: time)
                saveTestIfDone()
            }
        }
    }

    /// Se a câmera travar, nenhum quadro vazio chega. O temporizador solta o botão.
    private func armDeadline() {
        if deadline == nil {
            let timer = Timer(timeInterval: timeout, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.stalled() }
            }
            deadline = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        deadline?.fireDate = Date(timeIntervalSinceNow: timeout)
    }

    private func stalled() {
        deadline?.invalidate()
        deadline = nil
        dispatch(engine.reset(), at: ProcessInfo.processInfo.systemUptime)
        live.now.mode = .none
    }

    // MARK: Câmera

    func start() {
        switch state {
        case .starting, .running, .requesting, .stopping: return
        default: break
        }
        let token = UUID()
        generation = token
        notice = nil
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
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Rastreamento da mão")
        let worker = CaptureWorker(queue: queue, update: { [weak self] status in
            guard let self, self.generation == token else { return }
            if case .failed = status { self.finish(with: status) }
            else { self.state = status }
        }, deliver: { [weak self] frame in
            guard let self, self.generation == token else { return }
            self.track(frame)
        })
        self.worker = worker
        queue.async { worker.start() }
    }

    func stop() { finish(with: .idle) }

    private func finish(with finalState: CameraState) {
        disableGlobal()
        stopRecording()
        deadline?.invalidate()
        deadline = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        paused = false
        guard state != .stopping else { return }
        generation = UUID()
        live.now = LiveFeed.Snapshot()
        lastFrame = nil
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
    private static let names: [VNHumanHandPoseObservation.JointName: Joint] = [
        .wrist: .wrist,
        .thumbCMC: .thumbCMC, .thumbMP: .thumbMP, .thumbIP: .thumbIP, .thumbTip: .thumbTip,
        .indexMCP: .indexMCP, .indexPIP: .indexPIP, .indexDIP: .indexDIP, .indexTip: .indexTip,
        .middleMCP: .middleMCP, .middlePIP: .middlePIP, .middleDIP: .middleDIP, .middleTip: .middleTip,
        .ringMCP: .ringMCP, .ringPIP: .ringPIP, .ringDIP: .ringDIP, .ringTip: .ringTip,
        .littleMCP: .littleMCP, .littlePIP: .littlePIP, .littleDIP: .littleDIP, .littleTip: .littleTip
    ]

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
        let captured = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let delay = CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())) - CMTimeGetSeconds(captured)
        var landmarks: [HandLandmark] = []
        do {
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
            if let hand = request.results?.first {
                landmarks = try hand.recognizedPoints(.all).compactMap { name, point in
                    guard point.confidence > 0, let joint = Self.names[name] else { return nil }
                    return HandLandmark(joint: joint, position: CGPoint(x: point.x, y: 1 - point.y),
                                        confidence: point.confidence)
                }
            }
        } catch {
            deliverySlot.signal()
            publish(.failed("Não foi possível analisar a mão neste quadro."))
            return
        }
        let input = CIImage(cvPixelBuffer: buffer)
        guard let image = context.createCGImage(input, from: input.extent) else {
            deliverySlot.signal()
            return
        }
        let frame = PreviewFrame(time: time, captureDelay: (0..<1).contains(delay) ? delay : nil,
                                 image: image, landmarks: landmarks)
        DispatchQueue.main.async {
            self.deliver(frame)
            self.deliverySlot.signal()
        }
    }
}
