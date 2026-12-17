import AppKit
import AVFoundation
import Combine
import Darwin
import QuartzCore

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
        var zooming = false
        var leftPinched = false
        var rightPinched = false
        var palmProgress = 0.0
        var pinchDistance: Double?
        var cursor = CGPoint(x: 200, y: 200)
        var pressed = false
        var fps = 0.0
        var captureMs: Double?
        var visionMs = 0.0
        var size = CGSize.zero
        /// Medianas, em milissegundos.
        var cadence = 0.0
        var delay = 0.0
    }
    @Published var now = Snapshot()
    /// Fora do estado publicado: a tela lê no ritmo dela, não no da câmera.
    var motion = CursorMotion()
}

@MainActor
final class CameraService: ObservableObject {
    static let shared = CameraService()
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
    @Published private(set) var cameraAllowed = false
    @Published private(set) var controlAllowed = false
    @Published private(set) var report = UserDefaults.standard.string(forKey: "report") ?? ""
    @Published private(set) var measuring = false
    @Published var magnet = UserDefaults.standard.object(forKey: "magnet") as? Bool ?? true {
        didSet {
            pointer.magnet = magnet
            UserDefaults.standard.set(magnet, forKey: "magnet")
        }
    }
    /// Ligado ou a caminho disso: é o que o interruptor mostra.
    var on: Bool { global || wantsGlobal }
    var ready: Bool { cameraAllowed && controlAllowed }
    @Published var settings: GestureSettings {
        didSet {
            engine.settings = settings
            UserDefaults.standard.set(settings.sensitivity, forKey: "sensitivity")
            UserDefaults.standard.set(settings.pinchEnter, forKey: "pinch")
            UserDefaults.standard.set(settings.steadiness, forKey: "steadiness")
        }
    }
    let live = LiveFeed()
    var area = CGSize(width: 600, height: 400)
    /// O tutorial acompanha os gestos por aqui.
    var onEvent: ((GestureEvent) -> Void)?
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
    /// Em repouso quase não chegam quadros, então o consumo é medido à parte.
    private var usageTimer: Timer?
    private var lastFrame: TimeInterval?
    private var plan = PowerPlan()
    private var lastShown: TimeInterval = 0
    /// Um relógio por câmera, já começando com as medianas do último uso.
    private var clocks: [String: CameraClock] = [:]
    @Published private var wantsGlobal = false
    private var compute = Compute(rawValue: UserDefaults.standard.string(forKey: "compute2") ?? "") ?? .neural
    private var visionTimes: [Double] = []
    private var trustTimer: Timer?
    private var usageTime: TimeInterval = 0
    private var usageCPU = 0.0
    private let timeout: TimeInterval = 0.5

    init() {
        var saved = GestureSettings()
        let defaults = UserDefaults.standard
        if let value = defaults.object(forKey: "sensitivity") as? Double { saved.sensitivity = value }
        if let value = defaults.object(forKey: "pinch") as? Double { saved.pinchEnter = value }
        if let value = defaults.object(forKey: "steadiness") as? Double { saved.steadiness = value }
        settings = saved
        engine.settings = saved
        pointer.magnet = magnet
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

    /// Só a câmera que comanda trabalha em todos os quadros. Sem mão no controle, todas descansam.
    private func pace() {
        let tier = plan.tier
        for (id, worker) in workers {
            let lead = selector.active == nil || selector.active == id
            if measuring {
                worker.set(interval: 0, preview: false, tier: .full, compute: compute, measuring: true)
                continue
            }
            let interval: Double
            switch tier {
            case .full: interval = lead ? 0 : 0.18
            case .watching: interval = lead ? 0.09 : 0.18
            case .resting: interval = 0.3
            }
            worker.set(interval: interval, preview: windowOpen && lead, tier: tier, compute: compute)
        }
    }

    private func updatePlan(_ hands: [Hand], aspect: Double, at now: TimeInterval) {
        let engaged = engine.engaged
        let palm = !engaged && hands.contains { HandPose($0, aspect: aspect)?.looksOpen == true }
        let before = plan.tier
        let tier = plan.update(engaged: engaged, palm: palm, windowOpen: windowOpen, at: now)
        guard tier != before else { return }
        holdActivity(tier)
        usageTime = 0
    }

    /// Prioridade máxima só com a mão no controle. Nos outros níveis o macOS pode economizar.
    private func holdActivity(_ tier: PowerPlan.Tier) {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        let options: ProcessInfo.ActivityOptions = tier == .full
            ? [.userInitiatedAllowingIdleSystemSleep, .latencyCritical] : .userInitiatedAllowingIdleSystemSleep
        activity = ProcessInfo.processInfo.beginActivity(options: options, reason: "Rastreamento da mão")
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
        plan = PowerPlan()
        holdActivity(.watching)
        usageTime = 0
        let timer = Timer(timeInterval: 11, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.measureUsage(ProcessInfo.processInfo.systemUptime) }
        }
        timer.tolerance = 2
        usageTimer?.invalidate()
        usageTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        syncWorkers()
    }

    func stop() { finish(with: .idle) }

    private func finish(with finalState: CameraState) {
        if wantsGlobal { wantsGlobal = false }
        disableGlobal()
        stopRecording()
        deadline?.invalidate()
        deadline = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        usageTimer?.invalidate()
        usageTimer = nil
        paused = false
        guard state != .stopping else { return }
        generation = UUID()
        for (id, clock) in clocks {
            UserDefaults.standard.set([clock.delay.value, clock.interval.value], forKey: "clock.\(id)")
        }
        clocks = [:]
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

    /// Esc: solta tudo na hora. A palma aberta retoma.
    func letGo() { dispatch(engine.reset(), at: ProcessInfo.processInfo.systemUptime) }

    func refreshPermissions() {
        let camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        if camera != cameraAllowed { cameraAllowed = camera }
        if pointer.trusted != controlAllowed { controlAllowed = pointer.trusted }
    }

    func askForCamera() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined else {
            return SystemSettings.open("Privacy_Camera")
        }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshPermissions() }
        }
    }

    func askForControl() { pointer.askForTrust() }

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

    /// Câmera e gestos ligados, sem nenhum efeito fora da janela.
    func startPractice() {
        if global { disableGlobal() }
        paused = false
        test = nil
        live.now.cursor = CGPoint(x: 280, y: 250)
        start()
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
            if event.keyCode == 53 { self?.letGo() }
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
        updatePlan(frame.hands, aspect: frame.aspect, at: now)
        if measuring { visionTimes.append(frame.visionTime * 1000) }
        let quality = frame.hands.map(\.quality).max() ?? 0
        let leads = selector.report(frame.camera, quality: quality, hasHand: !frame.hands.isEmpty,
                                    pressed: engine.pressed, at: frame.time)
        pace()
        measureUsage(now)
        guard leads else { return }
        // Sem mão no controle não há botão para soltar, e em repouso os quadros são raros mesmo.
        if engine.engaged { armDeadline() } else { deadline?.invalidate(); deadline = nil }
        // Durante a medição a imagem é fixa: não há gesto a interpretar.
        guard !measuring else { return }
        var clock = clocks[frame.camera] ?? savedClock(frame.camera)
        let ready = CACurrentMediaTime()
        let captured = frame.captureDelay.map { frame.time - $0 } ?? frame.time
        let stamp = clock.stamp(captured: captured, ready: ready)
        clocks[frame.camera] = clock
        var events: [GestureEvent] = []
        if !paused {
            events = engine.update(frame.hands, aspect: frame.aspect, source: frame.camera, at: captured)
            dispatch(events, at: frame.time)
            if global {
                pointer.setResting(engine.pointer.mode != .point)
                pointer.tick(at: stamp, interval: clock.interval.value)
            }
        }
        record(frame, events)
        if windowOpen && !global {
            live.motion.interval = clock.interval.value
            live.motion.push(live.now.cursor, at: stamp)
        }
        if windowOpen { show(frame) }
        lastFrame = frame.time
    }

    private func savedClock(_ id: String) -> CameraClock {
        guard let saved = UserDefaults.standard.array(forKey: "clock.\(id)") as? [Double], saved.count == 2,
              (0.01...0.3).contains(saved[0]), (0.008...0.1).contains(saved[1]) else { return CameraClock() }
        return CameraClock(delay: saved[0], interval: saved[1])
    }

    private func show(_ frame: CameraFrame) {
        // O cursor precisa de todos os quadros; com o controle do Mac ligado, o painel não.
        if global, let lastFrame, frame.time - lastShown < 0.1, lastFrame > 0 { return }
        lastShown = frame.time
        var next = live.now
        if let image = frame.image { next.image = image }
        next.aspect = frame.aspect
        next.size = frame.size
        next.hands = frame.hands
        next.cadence = (clocks[frame.camera]?.interval.value ?? 0) * 1000
        next.delay = (clocks[frame.camera]?.delay.value ?? 0) * 1000
        next.camera = cameras.first { $0.id == frame.camera }?.name ?? ""
        next.mode = engine.pointer.mode
        next.helping = engine.helper.pinched
        next.zooming = engine.zooming
        next.leftPinched = engine.zoom.left.closed
        next.rightPinched = engine.zoom.right.closed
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
            case .showDesktop: lastAction = "Mostrar a mesa"
            case .siri: lastAction = "Siri"
            case .move, .scroll, .zoom: break
            }
            onEvent?(event)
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

    /// Roda o reconhecimento em cada processador por alguns segundos e fica com o mais econômico
    /// que não seja bem mais lento.
    func measure() {
        guard state == .running, !measuring else { return }
        measuring = true
        let before = compute
        report = "Medindo… deixe uma mão à vista"
        Task {
            // Duas voltas intercaladas, para um pico passageiro do Mac não prejudicar um só.
            var total: [Compute: (cpu: Double, vision: Double, rounds: Double)] = [:]
            for _ in 0..<2 {
                for option in Compute.allCases where state == .running {
                    compute = option
                    pace()
                    try? await Task.sleep(for: .seconds(1))
                    visionTimes = []
                    let start = ProcessInfo.processInfo.systemUptime, used = Self.cpuSeconds()
                    try? await Task.sleep(for: .seconds(2.5))
                    let cpu = (Self.cpuSeconds() - used) / (ProcessInfo.processInfo.systemUptime - start) * 100
                    guard visionTimes.count > 10 else { continue }
                    let old = total[option] ?? (0, 0, 0)
                    total[option] = (old.cpu + cpu, old.vision + visionTimes.reduce(0, +) / Double(visionTimes.count), old.rounds + 1)
                }
            }
            let results: [(Compute, cpu: Double, vision: Double)] = Compute.allCases.compactMap { option in
                total[option].map { (option, cpu: $0.cpu / $0.rounds, vision: $0.vision / $0.rounds) }
            }
            let fastest = results.map { $0.vision }.min() ?? 0
            let best = results.filter { $0.vision <= fastest * 1.4 + 4 }.min { $0.cpu < $1.cpu }?.0 ?? .auto
            compute = state == .running && results.count == Compute.allCases.count ? best : before
            report = results.map { String(format: "\($0.0.rawValue): CPU %.0f%%, visão %.0f ms", $0.cpu, $0.vision) }
                .joined(separator: "\n") + "\nEscolhido: \(best.rawValue)"
            measuring = false
            pace()
            // Uma medição cortada pela metade não conta.
            guard state == .running, results.count == Compute.allCases.count else {
                report = "A medição foi interrompida e não vale. Continua em \(before.rawValue)."
                return
            }
            UserDefaults.standard.set(best.rawValue, forKey: "compute2")
            UserDefaults.standard.set(report, forKey: "report")
        }
    }

    private static func cpuSeconds() -> Double {
        var info = rusage()
        getrusage(RUSAGE_SELF, &info)
        return Double(info.ru_utime.tv_sec + info.ru_stime.tv_sec)
            + Double(info.ru_utime.tv_usec + info.ru_stime.tv_usec) / 1_000_000
    }

    private func measureUsage(_ now: TimeInterval) {
        guard now - usageTime > (plan.tier == .resting ? 10 : 3) else { return }
        let cpu = Self.cpuSeconds()
        if usageTime > 0 {
            let share = (cpu - usageCPU) / (now - usageTime) * 100
            usage = String(format: "\(plan.tier.rawValue): CPU %.1f%% de um núcleo · memória %.0f MB", share, Self.memoryMB())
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
