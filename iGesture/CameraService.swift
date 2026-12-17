import AppKit
import AVFoundation
import Combine
import Darwin

enum CameraState: Equatable {
    case idle, requesting, starting, running, stopping, denied, restricted, failed(String)
}

struct CameraInfo: Identifiable, Equatable {
    let id: String
    let name: String
}

/// O que muda a cada quadro. Só é atualizado com a janela de testes aberta.
@MainActor
final class LiveFeed: ObservableObject {
    struct Snapshot {
        var image: CGImage?
        var aspect = 16.0 / 9
        var hands: [Hand] = []
        var camera = ""
        var mode = PointerEngine.Mode.none
        var helping = false
        var palmProgress = 0.0
        var pinchDistance: Double?
        var cursor = CGPoint(x: 200, y: 200)
        var pressed = false
        var fps = 0.0
        var captureMs: Double?
        var visionMs = 0.0
    }
    @Published var now = Snapshot()
}

@MainActor
final class CameraService: ObservableObject {
    @Published private(set) var state: CameraState = .idle
    @Published private(set) var cameras: [CameraInfo] = []
    @Published private(set) var enabled: Set<String> = []
    @Published private(set) var global = false
    @Published private(set) var engaged = false
    @Published private(set) var paused = false
    @Published private(set) var recording = false
    @Published private(set) var notice: String?
    @Published private(set) var lastAction = ""
    @Published private(set) var test: TargetTest?
    @Published private(set) var displays = DisplayMap()
    @Published private(set) var usage = ""
    @Published var settings: GestureSettings {
        didSet {
            engine.settings = settings
            UserDefaults.standard.set(settings.sensitivity, forKey: "sensitivity")
            UserDefaults.standard.set(settings.pinchEnter, forKey: "pinchEnter")
        }
    }
    let live = LiveFeed()
    var area = CGSize(width: 600, height: 400)
    /// Sem janela aberta não há imagem nem redesenho: sobra só o reconhecimento.
    var windowOpen = false { didSet { pace() } }

    private var workers: [String: CaptureWorker] = [:]
    private var selector = CameraSelector()
    private var generation = UUID()
    private var engine = GestureEngine()
    private let pointer = PointerOutput()
    private var recorder: SessionRecorder?
    private var escapeMonitor: Any?
    private var deadline: Timer?
    private var activity: NSObjectProtocol?
    private var lastFrame: TimeInterval?
    private var handSeen: TimeInterval = 0
    private var lastShown: TimeInterval = 0
    private var wantsGlobal = false
    private var trustTimer: Timer?
    private var usageTime: TimeInterval = 0
    private var usageCPU = 0.0
    private let timeout: TimeInterval = 0.5

    init() {
        var saved = GestureSettings()
        let defaults = UserDefaults.standard
        if let value = defaults.object(forKey: "sensitivity") as? Double { saved.sensitivity = value }
        if let value = defaults.object(forKey: "pinchEnter") as? Double { saved.pinchEnter = value }
        settings = saved
        engine.settings = saved
        displays = pointer.displays
        refreshCameras()
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshCameras() }
            }
        }
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pointer.refreshDisplays()
                self.displays = self.pointer.displays
            }
        }
    }

    // MARK: Câmeras

    private func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
                                         mediaType: .video, position: .unspecified).devices
    }

    private func refreshCameras() {
        let found = devices()
        cameras = found.map { CameraInfo(id: $0.uniqueID, name: $0.localizedName) }
        if let saved = UserDefaults.standard.stringArray(forKey: "cameras"), !saved.isEmpty {
            enabled = Set(saved)
        } else if let first = found.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? found.first {
            enabled = [first.uniqueID]
        }
        for id in workers.keys where !found.contains(where: { $0.uniqueID == id }) { drop(id) }
        if state == .running || state == .starting { syncWorkers() }
    }

    func setCamera(_ id: String, on: Bool) {
        if on { enabled.insert(id) } else { enabled.remove(id) }
        UserDefaults.standard.set(Array(enabled), forKey: "cameras")
        if state == .running || state == .starting { syncWorkers() }
    }

    private func syncWorkers() {
        for id in workers.keys where !enabled.contains(id) { drop(id) }
        let token = generation
        for device in devices() where enabled.contains(device.uniqueID) && workers[device.uniqueID] == nil {
            let id = device.uniqueID, name = device.localizedName
            let worker = CaptureWorker(device: device, update: { [weak self] status in
                guard let self, self.generation == token, self.workers[id] != nil else { return }
                switch status {
                case .running: self.started()
                case .failed(let message): self.failed(id, "\(name): \(message)")
                }
            }, deliver: { [weak self] frame in
                guard let self, self.generation == token, self.workers[id] != nil else { return }
                self.track(frame)
            })
            workers[id] = worker
            worker.start()
        }
        pace()
        if workers.isEmpty { finish(with: .failed("Nenhuma câmera escolhida está disponível.")) }
    }

    private func drop(_ id: String) {
        workers.removeValue(forKey: id)?.stop {}
        selector.remove(id)
    }

    private func failed(_ id: String, _ message: String) {
        drop(id)
        if workers.isEmpty { finish(with: .failed(message)) } else { notice = message }
    }

    private func started() {
        state = .running
        if wantsGlobal {
            wantsGlobal = false
            enableGlobal()
        }
    }

    /// Só a câmera que comanda trabalha em todos os quadros. As outras vigiam, e sem mão todas descansam.
    private func pace() {
        let idle = ProcessInfo.processInfo.systemUptime - handSeen > 3
        // Desligado, basta enxergar a palma: 10 leituras por segundo em vez de 30.
        let full = engine.engaged ? 0 : 0.09
        for (id, worker) in workers {
            let lead = selector.active == nil || selector.active == id
            worker.set(interval: idle ? 0.16 : (lead ? full : 0.18), preview: windowOpen && lead)
        }
    }

    func start() {
        switch state {
        case .starting, .running, .requesting, .stopping: return
        default: break
        }
        let token = UUID()
        generation = token
        notice = nil
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: begin()
        case .notDetermined:
            state = .requesting
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    if granted { self.begin() } else { self.state = .denied }
                }
            }
        case .restricted: state = .restricted
        default:
            state = .denied
            SystemSettings.open("Privacy_Camera")
        }
    }

    private func begin() {
        state = .starting
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Rastreamento da mão")
        handSeen = ProcessInfo.processInfo.systemUptime
        syncWorkers()
    }

    func stop() { finish(with: .idle) }

    private func finish(with finalState: CameraState) {
        wantsGlobal = false
        disableGlobal()
        stopRecording()
        deadline?.invalidate()
        deadline = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        paused = false
        guard state != .stopping else { return }
        generation = UUID()
        selector = CameraSelector()
        live.now = LiveFeed.Snapshot()
        lastFrame = nil
        let closing = Array(workers.values)
        workers = [:]
        guard !closing.isEmpty else {
            state = finalState
            return
        }
        state = .stopping
        let group = DispatchGroup()
        for worker in closing {
            group.enter()
            worker.stop { group.leave() }
        }
        group.notify(queue: .main) { self.state = finalState }
    }

    // MARK: Controle

    func pause() {
        disableGlobal()
        paused = true
    }

    func resume() { paused = false }

    /// Liga câmera e controle de uma vez, para usar pela barra de menus.
    func startControl() {
        paused = false
        if state == .running { return enableGlobal() }
        start()
        switch state {
        case .starting, .requesting: wantsGlobal = true
        default: break
        }
    }

    /// Desliga o controle do Mac, solta o botão e devolve o mouse.
    func disableGlobal() {
        trustTimer?.invalidate()
        trustTimer = nil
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
            notice = "Ligue o iGesture na lista de Acessibilidade que abriu. O controle começa sozinho. Se ele já aparece ligado, remova com o botão de menos e adicione de novo."
            waitForTrust()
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

    /// Espera a autorização por até 3 minutos e liga o controle assim que ela sair.
    private func waitForTrust() {
        trustTimer?.invalidate()
        let limit = Date(timeIntervalSinceNow: 180)
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let granted = self.pointer.trusted
                guard granted || Date() > limit else { return }
                self.trustTimer?.invalidate()
                self.trustTimer = nil
                if granted { self.enableGlobal() }
            }
        }
        trustTimer = timer
        RunLoop.main.add(timer, forMode: .common)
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

    private func track(_ frame: CameraFrame) {
        guard state == .running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !frame.hands.isEmpty { handSeen = now }
        let quality = frame.hands.map(\.quality).max() ?? 0
        let leads = selector.report(frame.camera, quality: quality, hasHand: !frame.hands.isEmpty,
                                    pressed: engine.pressed, at: frame.time)
        pace()
        measureUsage(now)
        guard leads else { return }
        armDeadline()
        var events: [GestureEvent] = []
        if !paused {
            events = engine.update(frame.hands, aspect: frame.aspect, source: frame.camera, at: frame.time)
            dispatch(events, at: frame.time)
            if global { pointer.setResting(engine.pointer.mode != .point) }
        }
        record(frame, events)
        if windowOpen { show(frame) }
        lastFrame = frame.time
    }

    private func show(_ frame: CameraFrame) {
        // O cursor precisa de todos os quadros; com o controle do Mac ligado, o painel não.
        if global, let lastFrame, frame.time - lastShown < 0.1, lastFrame > 0 { return }
        lastShown = frame.time
        var next = live.now
        if let image = frame.image { next.image = image }
        next.aspect = frame.aspect
        next.hands = frame.hands
        next.camera = cameras.first { $0.id == frame.camera }?.name ?? ""
        next.mode = engine.pointer.mode
        next.helping = engine.helper.pinched
        next.palmProgress = engine.pointer.palmProgress
        next.pinchDistance = engine.pointer.pinchDistance
        next.captureMs = frame.captureDelay.map { $0 * 1000 }
        next.visionMs += 0.1 * (frame.visionTime * 1000 - next.visionMs)
        if let lastFrame, frame.time > lastFrame { next.fps += 0.1 * (1 / (frame.time - lastFrame) - next.fps) }
        live.now = next
    }

    private func record(_ frame: CameraFrame, _ events: [GestureEvent]) {
        guard let recorder else { return }
        do {
            try recorder.write(RecordedFrame(
                t: frame.time, aspect: frame.aspect, camera: frame.camera, hands: frame.hands.map { RecordedHand($0) },
                events: events.map { String(describing: $0) }, engaged: engine.engaged,
                captureMs: frame.captureDelay.map { $0 * 1000 }, visionMs: frame.visionTime * 1000))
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
        if let active = selector.active { selector.remove(active) }
        dispatch(engine.reset(), at: ProcessInfo.processInfo.systemUptime)
        live.now.mode = .none
    }

    // MARK: Consumo

    private func measureUsage(_ now: TimeInterval) {
        guard now - usageTime > 3 else { return }
        var info = rusage()
        getrusage(RUSAGE_SELF, &info)
        let cpu = Double(info.ru_utime.tv_sec + info.ru_stime.tv_sec)
            + Double(info.ru_utime.tv_usec + info.ru_stime.tv_usec) / 1_000_000
        if usageTime > 0 {
            let share = (cpu - usageCPU) / (now - usageTime) * 100
            usage = String(format: "CPU %.0f%% de um núcleo · memória %.0f MB", share, Self.memoryMB())
        }
        usageTime = now
        usageCPU = cpu
    }

    private static func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
