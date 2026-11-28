// PetVoice — 반려동물 이름을 부르면 보드 속 아이가 반응하는 작은 맥 앱.
//
// 하는 일
//  - 맥 마이크로 계속 듣다가(Apple 음성 인식, 이 맥 안에서만 처리) 이름이 들리면 바로 반응한다.
//  - "손", "앉아", "산책 가자", "보고 싶어" 같은 명령어가 들리면 보드에 신호를 보낸다.
//  - 조용하면 앉고, 더 조용하면 눕는다. 앉거나 누워 있을 때 부르면 먼저 일어난다.
//  - 산책·보고 싶어는 맥 화면에 아이를 띄운다(PetShow).
//
// 메뉴 막대의 🐾 아이콘에서 상태 보기, 듣기 멈추기, 시험, 로그인할 때 켜기, 끄기를 할 수 있다.
// 기록: ~/Library/Logs/PetVoice.log
//
// 설정: petvoice.json — 만들 때 앱 안에 같이 넣는다 (앱 옆에 있으면 그게 먼저)
//   { "names": ["희동", "히동", "이동아"],   ← 이름과, 자주 잘못 알아듣는 비슷한 말
//     "media": "/Users/나/pet-cube/mac",    ← PetShow, walk_alpha.mov, greet_alpha.mov 가 있는 폴더
//     "sitAfter": 40, "sleepAfter": 120 }    ← 조용하면 앉기·잠들기까지 걸리는 초
//
// 만들기·실행: ./build_petvoice.sh  → 응용 프로그램 폴더에 PetVoice 가 설치되고 켜진다
// 주의: 모니펫 앱과 동시에 켜지 마세요 (보드 연결을 서로 차지해요).

import AppKit
import AVFoundation
import Speech
import ServiceManagement

// MARK: 설정

struct Config: Decodable {
    var names: [String] = ["희동", "히동", "이동아"]
    var media: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("pet-cube/mac").path
    var sitAfter: Double = 40
    var sleepAfter: Double = 120
}

func loadConfig() -> Config {
    let appDir = Bundle.main.bundleURL.deletingLastPathComponent()
    var places = [appDir.appendingPathComponent("petvoice.json")]
    if let inside = Bundle.main.url(forResource: "petvoice", withExtension: "json") { places.append(inside) }
    for url in places {
        if let data = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(Config.self, from: data) {
            log("설정 읽음: \(url.path)")
            return c
        }
    }
    return Config()
}

let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/PetVoice.log")

func log(_ s: String) {
    let t = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
    let line = "[\(t)] \(s)\n"
    print(line, terminator: "")
    fflush(stdout)
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
    } else {
        try? line.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

// MARK: 보드 연결 (USB 시리얼)

final class Board {
    private var fd: Int32 = -1
    private(set) var port: String?   // 연결된 포트 (메뉴에 보여 준다)

    func send(_ line: String) {
        // USB 선을 다시 꽂으면 포트 이름이 바뀐다 (예: usbmodem1101 → usbmodem2101). 예전 포트는 버리고 새로 찾는다.
        if fd >= 0, let p = port, !FileManager.default.fileExists(atPath: "/dev/" + p) {
            close(fd); fd = -1; port = nil
            log("보드 포트가 사라져서 다시 찾아요")
        }
        if fd < 0 { connect() }
        guard fd >= 0 else { log("보드가 연결돼 있지 않아요"); return }
        let bytes = Array((line + "\n").utf8)
        if bytes.withUnsafeBufferPointer({ Darwin.write(fd, $0.baseAddress, $0.count) }) < 0 {
            close(fd); fd = -1; port = nil
            connect()
            if fd >= 0 { _ = bytes.withUnsafeBufferPointer { Darwin.write(fd, $0.baseAddress, $0.count) } }
        }
        log("→ 보드: \(line)")
    }

    private func connect() {
        let ports = (try? FileManager.default.contentsOfDirectory(atPath: "/dev"))?
            .filter { $0.hasPrefix("cu.usbmodem") }.sorted() ?? []
        guard let port = ports.first else { return }
        let f = Darwin.open("/dev/" + port, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard f >= 0 else { return }
        var t = termios()
        tcgetattr(f, &t)
        cfmakeraw(&t)
        cfsetspeed(&t, speed_t(B115200))
        tcsetattr(f, TCSANOW, &t)
        fd = f
        self.port = port
        log("보드 연결: /dev/\(port)")
    }
}

// MARK: 반려동물 행동

enum Posture { case standing, sitting, sleeping }

/// 보드 자리 이름 (board/tools/build_pack.py 와 같다)
enum Slot {
    static let standing = "idle_01_loop", sitDown = "perfect_day_01", sitting = "relaxing_01_loop"
    static let standUp = "perfect_day_02", lieDown = "relaxing_couch_in", sleeping = "sleeping_loop"
    static let wakeUp = "calendar_in", walkIn = "startup", walkOut = "break_start", runToMe = "day_planned"
    static let tilt = "listening_in", paw = "thumbs_up", lieFlat = "blush", jump = "trophy", greet = "wow"
    static let empty = "square"
}

final class Pet {
    let board = Board()
    let cfg: Config
    var posture = Posture.standing
    var lastActivity = Date()
    var standingAt = Date.distantPast   // 일어서는 장면이 끝나는 시각
    var outing = false                  // 맥 화면에 나가 있는 중

    init(cfg: Config) {
        self.cfg = cfg
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        board.send("S")  // 서 있기로 시작
    }

    /// 조용하면 앉고, 더 조용하면 일어나서 한 바퀴 돌고 눕는다.
    func tick() {
        guard !outing else { lastActivity = Date(); return }
        let quiet = Date().timeIntervalSince(lastActivity)
        if posture == .standing, quiet >= cfg.sitAfter {
            posture = .sitting
            board.send("\(Slot.sitDown)>\(Slot.sitting)")
        } else if posture == .sitting, quiet >= cfg.sleepAfter {
            posture = .sleeping
            board.send("\(Slot.standUp)>\(Slot.standing)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [self] in
                if posture == .sleeping { board.send("\(Slot.lieDown)>\(Slot.sleeping)") }
            }
        }
    }

    /// 앉아 있거나 자고 있으면 먼저 일어선 다음 할 일을 한다.
    func standThen(_ action: @escaping () -> Void) {
        lastActivity = Date()
        var wait = standingAt.timeIntervalSinceNow
        switch posture {
        case .standing:
            if wait <= 0 { action(); return }
        case .sitting:
            board.send("\(Slot.standUp)>\(Slot.standing)"); wait = 1.4
        case .sleeping:
            board.send("\(Slot.wakeUp)>\(Slot.standing)"); wait = 4.0
        }
        posture = .standing
        standingAt = Date().addingTimeInterval(wait)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [self] in lastActivity = Date(); action() }
    }

    /// 이름이 들린 순간(말이 끝나기 전) 바로: 서 있으면 갸웃, 앉아 있거나 자고 있으면 일어나기 시작.
    func heardName() {
        guard !outing else { return }
        lastActivity = Date()
        if posture == .standing {
            if standingAt.timeIntervalSinceNow <= 0 { board.send("\(Slot.tilt)>\(Slot.standing)") }
        } else {
            standThen {}
        }
    }

    /// 이름 뒤에 온 말을 처리한다. rest가 비어 있으면 이름만 부른 것.
    func command(_ rest: String) {
        let t = rest.replacingOccurrences(of: " ", with: "")
        func has(_ w: [String]) -> Bool { w.contains { t.contains($0) } }
        lastActivity = Date()
        if outing { log("맥 화면에 나가 있어서 무시"); return }
        log("명령: \(t.isEmpty ? "(이름만)" : t)")
        if has(["산책"]) { standThen { self.goOut() }; return }
        if has(["보고싶", "보구싶", "보고파", "보고십"]) { standThen { self.missYou() }; return }
        if has(["앉아"]) {
            if posture == .sitting { return }
            standThen { self.posture = .sitting; self.board.send("\(Slot.sitDown)>\(Slot.sitting)") }
            return
        }
        if has(["자자", "잘자", "자러", "코자"]) {
            if posture == .sleeping { return }
            standThen { self.posture = .sleeping; self.board.send("\(Slot.lieDown)>\(Slot.sleeping)") }
            return
        }
        let slot: String
        if has(["손"]) { slot = Slot.paw }
        else if has(["엎드려", "엎드리"]) { slot = Slot.lieFlat }
        else if has(["점프", "뛰어"]) { slot = Slot.jump }
        else if t.isEmpty || has(["예쁘", "이쁘", "착하", "잘했", "귀여", "사랑", "이리와", "와봐"]) { slot = Slot.greet }
        else { slot = Slot.tilt }  // 모르는 말: 고개만 갸웃
        standThen { self.board.send("\(slot)>\(Slot.standing)") }
    }

    /// 산책: 보드에서 걸어 나가고 → 맥 화면을 가로질러 걷고 → 보드로 걸어 들어온다.
    func goOut() {
        guard !outing else { return }
        outing = true
        board.send("\(Slot.walkOut)>\(Slot.empty)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [self] in
            show(["walk_alpha.mov", "0.35", "160"])
        }
    }

    /// 보고 싶어: 멀리서 달려와 보드 밖으로 뛰어들고 → 맥 화면에서 튀어나와 반가워하고 → 돌아온다.
    func missYou() {
        guard !outing else { return }
        outing = true
        board.send("\(Slot.runToMe)>\(Slot.empty)")
        // 보드 반응 0.7초 + 달려오기 4초 뒤, 보드 밖으로 튀어나가는 순간에 맞춘다
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) { [self] in
            show(["greet_alpha.mov", "greet", "10.8"])
        }
    }

    private func show(_ args: [String]) {
        let dir = URL(fileURLWithPath: cfg.media)
        let p = Process()
        p.executableURL = dir.appendingPathComponent("PetShow")
        p.arguments = [dir.appendingPathComponent(args[0]).path] + args.dropFirst()
        p.terminationHandler = { _ in
            DispatchQueue.main.async { [self] in
                outing = false
                lastActivity = Date()
                board.send("\(Slot.walkIn)>\(Slot.standing)")  // 보드로 다시 걸어 들어온다
            }
        }
        do { try p.run() } catch {
            log("맥 화면 보여 주기 실패: \(error.localizedDescription) (\(p.executableURL!.path))")
            outing = false
            board.send("\(Slot.walkIn)>\(Slot.standing)")
        }
    }
}

// MARK: 듣기 (Apple 음성 인식, 이 맥 안에서만)

/// 음성 인식 한 번(한 덩어리의 말). 새로 듣기를 시작해도 이전 것은 늦게 나오는 결과를 끝까지 내놓는다.
final class Listen {
    let id: Int
    let request = SFSpeechAudioBufferRecognitionRequest()
    var task: SFSpeechRecognitionTask?
    let startedAt = Date()
    var gotResult = false
    var lastBest = ""
    var lastChangeAt = Date()   // 결과 내용이 마지막으로 바뀐 시각
    var nameSeen = false        // 이 말에서 이름이 들렸다
    var used = false            // 이 말로 이미 명령을 했다 (같은 말로 두 번 하지 않는다)
    init(id: Int) { self.id = id }
}

final class Ears {
    let pet: Pet
    let names: [String]
    let engine = AVAudioEngine()
    let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR"))
    var current: Listen?
    var finishing: [Listen] = []   // 새로 듣기 뒤에도 늦은 결과를 기다리는 이전 것들
    var nextId = 0
    var state = "준비 중…" { didSet { onChange?() } }   // 메뉴에 보여 줄 상태
    var lastHeard = ""                                   // 마지막에 알아들은 말 (이름을 잘 못 알아들을 때 보기)
    var paused = false
    var onChange: (() -> Void)?

    // 이름과 명령 처리 (말 덩어리가 바뀌어도 이어진다: "희동아" | "손"이 둘로 갈라져 들려도 된다)
    var nameAt: Date?              // 이름이 들린 시각 (아직 명령으로 쓰지 않음)
    var settle: DispatchWorkItem?  // 잠깐 기다렸다 할 명령
    var fallbackAt: Date?          // 이름만/모르는 말로 먼저 반응한 시각. 3초 안에 명령이 이어서 들리면 그 명령을 한다
    var holdUntil = Date.distantPast   // 이때까지는 새로 듣기를 미룬다

    // 소리 상태
    var lastBufferAt = CFAbsoluteTimeGetCurrent()   // 마이크 소리가 마지막으로 들어온 시각
    var lastLoudAt = CFAbsoluteTimeGetCurrent()     // 마지막으로 말소리(주변 소음보다 10dB 이상 큰 소리)가 난 시각
    var noiseFloor: Float = -60                       // 주변 소음 크기(dB), 천천히 따라간다
    var lastErrorLog: [Int: Date] = [:]
    var feeding = false

    static let commandWords = ["손", "앉아", "엎드려", "엎드리", "점프", "뛰어", "자자", "잘자", "코자", "산책",
                               "보고싶", "보구싶", "보고파", "예쁘", "이쁘", "착하", "잘했", "귀여", "사랑", "이리와", "와봐"]

    init(pet: Pet, names: [String]) {
        self.pet = pet
        self.names = names
    }

    func start() {
        SFSpeechRecognizer.requestAuthorization { auth in
            DispatchQueue.main.async {
                guard auth == .authorized else {
                    self.state = "음성 인식 허락이 필요해요"
                    log("음성 인식 권한이 없어요 (시스템 설정 → 개인정보 보호 → 음성 인식)"); return
                }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else { self.state = "마이크 허락이 필요해요"; log("마이크 권한이 없어요"); return }
                        self.startEngine()
                    }
                }
            }
        }
    }

    // MARK: 마이크

    /// 소리 조각의 크기를 재서 말하는 중인지 기록한다 (오디오 스레드에서 불린다)
    func noteLevel(_ buf: AVAudioPCMBuffer) {
        guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buf.frameLength) { sum += ch[i] * ch[i] }
        let db = 10 * log10(max(sum / Float(buf.frameLength), 1e-10))
        if db < noiseFloor + 6 { noiseFloor = noiseFloor * 0.98 + db * 0.02 }
        if db > noiseFloor + 10 { lastLoudAt = CFAbsoluteTimeGetCurrent() }
    }

    /// 마이크를 (다시) 연다. 마이크 장치가 바뀌면 소리 형식도 바뀌어서 처음부터 다시 연결한다.
    @discardableResult
    private func openMic() -> Bool {
        engine.stop()
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { log("마이크를 찾을 수 없어요"); return false }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buf, _ in
            guard let self else { return }
            self.lastBufferAt = CFAbsoluteTimeGetCurrent()
            if !self.feeding { self.noteLevel(buf); self.current?.request.append(buf) }
        }
        engine.prepare()
        do { try engine.start() } catch { log("마이크 시작 실패: \(error.localizedDescription)"); return false }
        lastBufferAt = CFAbsoluteTimeGetCurrent()
        return true
    }

    private func startEngine() {
        guard openMic() else { state = "마이크를 켤 수 없어요"; return }
        state = "듣는 중"
        log("듣는 중: \"\(names.first ?? "")\" 하고 불러 주세요")
        restart()
        // 마이크 장치가 바뀌면(아이폰 마이크가 붙었다 떨어지거나, 이어폰을 꽂거나) 맥의 녹음 엔진이 멈춘다. 다시 연다.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, !self.paused else { return }
            log("마이크 장치가 바뀌어서 다시 열어요")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.reviveMic() }
        }
        // 말과 말 사이에 새로 듣기를 시작한다.
        //  - 이미 다른 말을 들은 상태에서 새 말이 시작되면 앞부분("희동아")을 빠뜨리는 일이 많다.
        //  - 긴 말(TV, 영상 소리)을 계속 들으면 글자로 바뀌는 게 점점 늦어진다.
        //  말하는 도중에는 새로 시작하지 않는다 (말이 둘로 쪼개지면 이름을 못 알아듣는다).
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, !self.paused, self.state == "듣는 중", let cur = self.current else { return }
            guard self.settle == nil, Date() > self.holdUntil else { return }   // 명령을 처리하는 중
            let quiet = CFAbsoluteTimeGetCurrent() - self.lastLoudAt
            let age = Date().timeIntervalSince(cur.startedAt)
            if cur.gotResult, quiet > 0.5 { self.restart() }                         // 무언가 들은 뒤 조용해지면
            else if cur.gotResult, age > 12, quiet > 0.25 { self.restart() }          // 긴 말이 계속될 때: 짧은 틈에
            else if age > 50, quiet > 0.25 { self.restart("50초") }                   // 한 번에 1분까지만 들을 수 있다
        }
        // 지킴이: 마이크 소리가 4초 넘게 안 들어오거나 음성 인식이 꺼져 있으면 다시 켠다
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self, !self.paused, self.state == "듣는 중" else { return }
            let silentFor = CFAbsoluteTimeGetCurrent() - self.lastBufferAt
            if !self.engine.isRunning || silentFor > 4 {
                log("마이크 소리가 끊겨서 다시 열어요 (\(Int(silentFor))초)")
                self.reviveMic()
            } else if self.current == nil {
                self.restart("인식이 꺼져 있음")
            }
        }
    }

    private func reviveMic() {
        if openMic() { restart("마이크 다시 열기") } else { log("마이크를 다시 열지 못했어요. 3초 뒤 다시 해 볼게요") }
    }

    /// 듣기 잠시 멈추기 / 다시 듣기 (멈추면 마이크도 꺼진다)
    func setPaused(_ p: Bool) {
        guard p != paused, state == "듣는 중" || state == "멈춤" else { return }
        paused = p
        if p {
            settle?.cancel(); settle = nil
            current?.request.endAudio(); current?.task?.cancel(); current = nil
            engine.stop()
            state = "멈춤"; log("듣기 멈춤")
        } else {
            state = "듣는 중"; log("다시 듣는 중")
            openMic()
            restart()
        }
    }

    // MARK: 음성 인식

    /// 음성 인식을 새로 시작한다. 이전 것은 취소하지 않고 마무리만 시켜서, 아직 글자로 못 바꾼 말의 결과도 받는다.
    func restart(_ why: String = "") {
        guard !paused else { return }
        // 마무리 중인 것은 하나만 둔다 (여러 개가 쌓이면 음성 인식이 한동안 멈춘다)
        for f in finishing { f.task?.cancel() }
        finishing.removeAll()
        if let old = current {
            old.request.endAudio()
            old.task?.finish()
            finishing.append(old)
            // 늦은 결과는 보통 1~2초 안에 온다. 2.5초가 지나면 정리한다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self, weak old] in
                guard let self, let old, self.finishing.contains(where: { $0 === old }) else { return }
                old.task?.cancel()
                self.finishing.removeAll { $0 === old }
            }
        }
        nextId += 1
        if !why.isEmpty { log("새로 듣기 #\(nextId) (\(why))") }
        current = nil
        guard let recognizer, recognizer.isAvailable else { log("음성 인식을 지금 쓸 수 없어요. 잠시 뒤 다시 해 볼게요"); return }
        let l = Listen(id: nextId)
        l.request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition  // 소리가 맥 밖으로 나가지 않게
        l.request.shouldReportPartialResults = true
        l.request.contextualStrings = names
        current = l
        l.task = recognizer.recognitionTask(with: l.request) { [weak self, weak l] result, error in
            DispatchQueue.main.async {
                guard let self, let l else { return }
                if let result {
                    if !l.gotResult {
                        l.gotResult = true
                        if Date().timeIntervalSince(l.startedAt) > 8 {
                            log(String(format: "  첫 결과 #%d (시작 뒤 %.1f초)", l.id, Date().timeIntervalSince(l.startedAt)))
                        }
                    }
                    self.heard(l, result.transcriptions.prefix(3).map(\.formattedString))
                }
                if let e = error as NSError?, e.code != 1110, e.code != 216, e.code != 301,
                   Date().timeIntervalSince(self.lastErrorLog[e.code] ?? .distantPast) > 60 {
                    // 1110(아무 말 없음)·216·301(취소)은 늘 생기니 기록하지 않는다. 같은 오류는 1분에 한 번만.
                    self.lastErrorLog[e.code] = Date()
                    log("음성 인식 오류 (\(e.domain) \(e.code): \(e.localizedDescription))")
                }
                if error != nil || result?.isFinal == true {
                    self.finishing.removeAll { $0 === l }
                    if self.current === l { self.restart() }
                }
            }
        }
    }

    /// 지금까지 들린 말(바뀌는 중인 추측들). 이름이 들어 있으면 반응한다.
    ///
    /// 말은 조금씩 늦게 글자로 바뀐다. "희동아 보고 싶어"가 한동안 "희동아 보고"로만 보이기도 한다.
    ///  - 명령어가 다 들렸으면 바로(0.15초) 한다.
    ///  - 이름만 들렸거나 모르는 말이면 1.3초 더 기다린다.
    ///  - 그래도 먼저 반응(갸웃·반기기)했는데 3초 안에 명령어가 이어서 들리면 그 명령을 한다.
    func heard(_ l: Listen, _ alts: [String]) {
        guard let best = alts.first, !best.isEmpty else { return }
        if best != l.lastBest {
            l.lastBest = best
            l.lastChangeAt = Date()
            lastHeard = best
            log("  들림\(l === current ? "" : "(앞)"): \(alts.prefix(3).joined(separator: " / "))")
        }
        guard !paused else { return }
        func compact(_ t: String) -> String { t.replacingOccurrences(of: " ", with: "") }
        func isCommand(_ t: String) -> Bool { let c = compact(t); return Self.commandWords.contains { c.contains($0) } }

        // 1) 이름이 들어 있는 후보에서 이름 뒤의 말
        var nameRest: String?
        for text in alts {
            guard let r = names.compactMap({ text.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) else { continue }
            var rest = String(text[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?~"))
            if let f = rest.first, "아야이가".contains(f) { rest.removeFirst() }  // "희동아"의 "아"
            nameRest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?~"))
            break
        }
        // 2) 명령어: 이름 뒤 말에서 먼저 찾고, 없으면 다른 후보에서 찾는다.
        //    후보끼리 이름과 명령이 갈라져 나오기도 한다 (예: "이동아" / "산책 가자").
        let command: String? = (nameRest.map(isCommand) ?? false) ? nameRest : alts.first(where: isCommand)

        // 먼저 갸웃·반기기를 했는데 곧이어 진짜 명령이 들렸다 ("보고" → "보고 싶어", "희동아" … "점프")
        if let c = command, let f = fallbackAt, Date().timeIntervalSince(f) < 3 {
            fallbackAt = nil
            l.used = true
            log("이어서 들림: \(compact(c))")
            pet.command(c)
            holdUntil = Date().addingTimeInterval(0.5)
            return
        }
        if l.used { return }

        if nameRest != nil, !l.nameSeen {
            l.nameSeen = true
            if nameAt == nil || Date().timeIntervalSince(nameAt!) > 3 { log("이름 들림"); pet.heardName() }
            nameAt = Date()
        }
        // 이 말에서 이름이 들렸거나, 바로 앞(3초 안)에 이름이 들렸고 이번 말에 명령이 있으면 움직인다
        let nameRecent = nameAt.map { Date().timeIntervalSince($0) < 3 } ?? false
        guard l.nameSeen || (nameRecent && command != nil) else { return }

        let said = command ?? nameRest ?? ""
        let known = command != nil
        settle?.cancel()
        let fire = DispatchWorkItem { [weak self, weak l] in
            guard let self, let l, !l.used else { return }
            self.settle = nil
            l.used = true
            self.nameAt = nil
            self.pet.command(said)
            if known {
                self.holdUntil = Date().addingTimeInterval(0.5)
            } else {
                // 말이 아직 덜 들렸을 수 있으니 3초 동안 이어지는 명령을 기다린다
                self.fallbackAt = Date()
                self.holdUntil = Date().addingTimeInterval(3)
            }
        }
        settle = fire
        // 명령어가 들렸으면 바로, 이름만이거나 모르는 말이면 1.3초 더 기다린다
        DispatchQueue.main.asyncAfter(deadline: .now() + (known ? 0.15 : 1.3), execute: fire)
    }

    // MARK: 시험용 — 녹음 파일을 마이크 대신 넣는다 (PETVOICE_DEV=1 일 때만)
    func feed(_ path: String) {
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)) else { log("(시험) 파일을 못 열어요: \(path)"); return }
        let fmt = engine.inputNode.outputFormat(forBus: 0)
        guard let conv = AVAudioConverter(from: file.processingFormat, to: fmt) else { log("(시험) 형식 변환 불가"); return }
        log("(시험) 파일 넣기: \((path as NSString).lastPathComponent)")
        feeding = true
        DispatchQueue.global().async {
            let chunk: AVAudioFrameCount = 4800   // 0.1초씩, 실제 말하는 속도로
            while true {
                guard let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                   frameCapacity: AVAudioFrameCount(Double(chunk) * file.processingFormat.sampleRate / fmt.sampleRate) + 1),
                      (try? file.read(into: inBuf)) != nil, inBuf.frameLength > 0,
                      let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk + 64) else { break }
                var given = false
                conv.convert(to: out, error: nil) { _, status in
                    if given { status.pointee = .noDataNow; return nil }
                    given = true; status.pointee = .haveData; return inBuf
                }
                self.noteLevel(out)
                self.current?.request.append(out)
                Thread.sleep(forTimeInterval: Double(out.frameLength) / fmt.sampleRate)
            }
            DispatchQueue.main.async { self.feeding = false }
        }
    }
}

// MARK: 메뉴 막대 (🐾 아이콘)

final class MenuBar: NSObject, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let pet: Pet, ears: Ears, name: String

    init(pet: Pet, ears: Ears, name: String) {
        self.pet = pet; self.ears = ears; self.name = name
        super.init()
        item.button?.image = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "PetVoice")
        item.button?.toolTip = "PetVoice"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    /// 멈췄거나 허락이 없으면 아이콘을 흐리게
    func refreshIcon() { item.button?.appearsDisabled = ears.state != "듣는 중" }

    // 메뉴를 열 때마다 지금 상태로 다시 만든다
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let listening = ears.state == "듣는 중"
        menu.addItem(label(listening ? "듣는 중 · \"\(name)아\" 하고 불러 주세요" : ears.state))
        menu.addItem(label(pet.board.port != nil ? "보드 연결됨" : "보드 연결 안 됨 · USB 선을 확인해 주세요"))
        if !ears.lastHeard.isEmpty { menu.addItem(label("마지막에 들은 말: \(ears.lastHeard.prefix(28))")) }
        if ears.state.contains("허락") {
            menu.addItem(action("허락하러 가기…", #selector(openPrivacy)))
        }
        menu.addItem(.separator())
        if listening || ears.paused {
            menu.addItem(action(ears.paused ? "다시 듣기" : "듣기 잠시 멈추기", #selector(togglePause)))
        }
        let test = NSMenuItem(title: "시험해 보기", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, said) in [("손", "손"), ("앉아", "앉아"), ("점프", "점프"), ("반기기", "예쁘다"),
                              ("자자", "자자"), ("산책 가자", "산책 가자"), ("보고 싶어", "보고 싶어")] {
            let m = action(title, #selector(tryCommand(_:)))
            m.representedObject = said
            sub.addItem(m)
        }
        test.submenu = sub
        menu.addItem(test)
        menu.addItem(.separator())
        let login = action("로그인할 때 켜기", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(action("기록 보기", #selector(openLog)))
        menu.addItem(.separator())
        menu.addItem(action("PetVoice 끄기", #selector(quit), key: "q"))
    }

    private func label(_ t: String) -> NSMenuItem {
        let m = NSMenuItem(title: t, action: nil, keyEquivalent: ""); m.isEnabled = false; return m
    }
    private func action(_ t: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let m = NSMenuItem(title: t, action: sel, keyEquivalent: key); m.target = self; return m
    }

    @objc func togglePause() { ears.setPaused(!ears.paused) }
    @objc func tryCommand(_ sender: NSMenuItem) {
        guard let said = sender.representedObject as? String else { return }
        log("(메뉴 시험) \(said)")
        pet.command(said)
    }
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister(); log("로그인할 때 켜기: 끔") }
            else { try SMAppService.mainApp.register(); log("로그인할 때 켜기: 켬") }
        } catch { log("로그인할 때 켜기 바꾸기 실패: \(error.localizedDescription)") }
    }
    @objc func openLog() { NSWorkspace.shared.open(logURL) }
    @objc func openPrivacy() {
        let pane = ears.state.contains("마이크") ? "Privacy_Microphone" : "Privacy_SpeechRecognition"
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
    @objc func quit() { log("PetVoice 끔"); NSApp.terminate(nil) }
}

// MARK: 시작

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let cfg = loadConfig()
let pet = Pet(cfg: cfg)
let ears = Ears(pet: pet, names: cfg.names)
let menuBar = MenuBar(pet: pet, ears: ears, name: cfg.names.first ?? "")
ears.onChange = { menuBar.refreshIcon() }
ears.start()

// 시험용: PETVOICE_DEV=1 로 켜면, 알림 "petvoice.say"로 보낸 글자를 이름 뒤에 한 말처럼 처리한다.
if ProcessInfo.processInfo.environment["PETVOICE_DEV"] == "1" {
    DistributedNotificationCenter.default().addObserver(forName: .init("petvoice.say"), object: nil, queue: .main) { n in
        if let s = n.object as? String { log("(시험) \(s)"); pet.command(s) }
    }
    DistributedNotificationCenter.default().addObserver(forName: .init("petvoice.feed"), object: nil, queue: .main) { n in
        if let path = n.object as? String { ears.feed(path) }
    }
    log("시험 모드")
}

app.run()
