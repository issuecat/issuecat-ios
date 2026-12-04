import Foundation

/// Issuecat 이용 기록 보내기 — Foundation만 써서 iOS·macOS 둘 다 됩니다. 파일 하나를 앱에 넣습니다.
/// 받는 곳: https://issuecat.com/sdk/IssuecatUsage.swift · 안내: https://issuecat.com/install/mobile/ios.md
/// 옛 이름 Munjaekok: 앞 판 파일을 이 파일로 바꿔 넣으면 앱의 Munjaekok 코드는 고치지 않아도 그대로 돕니다(맨 아래 「옛 코드 호환」).
/// 옛 파일(Munjaekok.swift)은 지웁니다 — 같이 두면 Xcode가 「ambiguous」·「invalid redeclaration」으로 멈춥니다.
/// 상담창(Issuecat.swift)도 넣었다면 Issuecat.identify·Issuecat.reset 한 번으로 여기도 같이 바뀝니다(이 파일의 identify·reset을 따로 안 불러도 됩니다).
/// 모든 상태는 queue 안에서만 바꿉니다 — 그래서 여러 스레드에서 불러도 됩니다(Swift 6: @unchecked Sendable).
public final class IssuecatUsage: @unchecked Sendable {
    public static let shared = IssuecatUsage()

    /// 상담창 SDK(Issuecat.swift)가 로그인·로그아웃 때 보내는 알림 — 두 파일이 서로를 몰라도(하나만 넣어도) 컴파일됩니다.
    /// 앞 판 상담창 파일이 보내는 옛 이름(Old.userNotification)도 같이 듭니다 — 둘 다 와도 같은 사람은 한 번만 셉니다.
    public static let userNotification = Notification.Name("com.issuecat.user")
    /// 상담창 SDK(Issuecat.swift)에 지금 화면 이름을 알리는 알림 — 신고의 「앱 화면」
    public static let screenNotification = Notification.Name("com.issuecat.screen")
    private var test = false
    private var listening = false

    private let queue = DispatchQueue(label: "issuecat")
    private var endpoint: URL?
    private var app = ""
    private var userAgent = ""
    private var userId: String?
    private var stopped = false
    private var pending: [[String: Any]] = IssuecatUsage.loadPending()   // 못 보낸 줄은 기기에 남아 앱을 다시 켜도 보냅니다
    private static let pendingKey = Old.pendingKey
    private var sessionId = UUID().uuidString          // 앱을 켤 때마다 새 방문
    private lazy var deviceId: String = {              // 기기 번호: 처음 한 번 만들어 저장
        let key = Old.deviceKey
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let made = UUID().uuidString
        UserDefaults.standard.set(made, forKey: key)
        return made
    }()

    /// 앱이 켜질 때 한 번. userAgent는 앱 이름이 든 값(okhttp·curl 같은 기본 이름표는 로봇으로 셉니다).
    /// test: true면 이 기기의 행동·녹화가 설치 확인 시험 기록으로 갑니다 — 고객 숫자에 안 섞이고 check의 test로 셉니다. 개발 판에서만 켭니다(예: #if DEBUG).
    /// 상담창 SDK를 Issuecat.configure(…, test: true)로 열었으면 여기는 안 켜도 같이 시험입니다.
    public func configure(origin: String, installKey: String, app: String, userAgent: String, test: Bool = false) {
        queue.async {
            self.endpoint = URL(string: "\(origin)/v1/ingest/t/\(installKey)/e")
            self.app = app
            self.userAgent = userAgent
            self.test = test
            guard !self.listening else { return }
            self.listening = true
            // 상담창 SDK가 이 실행에서 먼저 로그인을 알렸으면 지금 그 사람을 집습니다(지난 실행에 적힌 것은 안 집습니다 — pid로 가름)
            if let u = UserDefaults.standard.dictionary(forKey: Old.userKey),
               (u["pid"] as? Int) == Int(ProcessInfo.processInfo.processIdentifier), let id = u["id"] as? String {
                self.identifyInQueue(id, email: u["email"] as? String, name: u["name"] as? String)
            }
            for name in [IssuecatUsage.userNotification, Old.userNotification] {
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                    let u = note.userInfo as? [String: String]
                    IssuecatUsage.shared.queue.async {
                        if let id = u?["id"] { IssuecatUsage.shared.identifyInQueue(id, email: u?["email"], name: u?["name"]) } else { IssuecatUsage.shared.resetInQueue() }
                    }
                }
            }
        }
    }

    /// 행동 하나를 쌓습니다. path는 화면 이름(예: "/home").
    public func track(_ name: String, path: String = "", props: [String: Any]? = nil) {
        let x = MkSendBox(props)
        queue.async { self.push(name, path, x.value) }
    }

    private func push(_ name: String, _ path: String, _ props: [String: Any]?) {   // queue 안에서만 부릅니다
        guard !stopped else { return }
        var event: [String: Any] = [
            "n": name,
            "t": Int(Date().timeIntervalSince1970 * 1000),
            "p": path,
            "i": UUID().uuidString,                // 행동 번호: 같은 번호를 다시 보내도 한 번만 저장됩니다
            "s": sessionId,                        // 줄마다 그때의 방문·기기와
            "a": deviceId,
            "u": userId.map { $0 as Any } ?? NSNull(),   // 사람 — 로그아웃·다음 실행 뒤에 보내도 그대로입니다
        ]
        if let props, JSONSerialization.isValidJSONObject(props) { event["x"] = props }
        pending.append(event)
        savePending()
    }

    /// 화면이 바뀔 때. 상담창(Issuecat.swift)도 넣었다면 이 이름이 신고의 「앱 화면」으로도 붙습니다(Issuecat.setScreen을 따로 안 불러도 됩니다).
    public func screen(_ path: String, title: String? = nil) {
        track("$pageview", path: path, props: title.map { ["title": $0] })
        NotificationCenter.default.post(name: IssuecatUsage.screenNotification, object: nil, userInfo: ["name": path])
    }

    /// 오래 걸리는 작업(영상 만들기·파일 내보내기 등)의 시작·단계·실패·끝남을 남깁니다($op). 같은 단계 실패와, 정한 시간(기본 30분, timeoutMs) 동안
    /// 신호가 없는 「끝나지 않은 작업」이 숨은 문제에 들어갑니다(서버 요청이 모두 200이어도). 단계를 알리는 동안은 오래 걸려도 정상입니다.
    /// 같은 이름의 작업을 나란히 돌리면 key로 가릅니다(같은 기기·이름·key는 방문을 넘어 한 작업으로 이어 봅니다).
    public func startOperation(_ name: String, key: String? = nil, timeoutMs: Int? = nil, path: String = "") {
        operation("start", name, key: key, timeoutMs: timeoutMs, path: path)
    }
    public func operationStep(_ name: String, step: String, key: String? = nil, path: String = "") {
        operation("step", name, key: key, step: step, path: path)
    }
    /// step을 안 주면 마지막으로 알린 단계에서 실패한 것으로 셉니다. reason은 "error"·"abandoned"·"other"
    public func failOperation(_ name: String, step: String? = nil, message: String? = nil, reason: String? = nil, key: String? = nil, path: String = "") {
        operation("fail", name, key: key, step: step, message: message, reason: reason, path: path)
    }
    public func succeedOperation(_ name: String, key: String? = nil, path: String = "") {
        operation("ok", name, key: key, path: path)
    }
    private func operation(_ phase: String, _ name: String, key: String? = nil, step: String? = nil, message: String? = nil, reason: String? = nil, timeoutMs: Int? = nil, path: String) {
        var p: [String: Any] = ["op": String(name.prefix(80)), "phase": phase]
        if let key, !key.isEmpty { p["key"] = String(key.prefix(128)) }
        if let step, !step.isEmpty { p["step"] = String(step.prefix(80)) }
        if let message, !message.isEmpty { p["message"] = String(message.prefix(300)) }
        if let reason, !reason.isEmpty { p["reason"] = reason }
        if let timeoutMs, timeoutMs > 0 { p["timeout_ms"] = timeoutMs }
        track("$op", path: path, props: p)
    }

    /// 로그인한 사람을 알립니다. 이 뒤에 쌓는 줄의 u에 실립니다.
    /// 같은 사람을 다시 알리면 건너뜁니다(상담창 SDK와 둘 다 불러도 $identify는 한 번).
    public func identify(_ id: String, email: String? = nil, name: String? = nil) {
        queue.async { self.identifyInQueue(id, email: email, name: name) }
    }

    private func identifyInQueue(_ id: String, email: String?, name: String?) {   // queue 안에서만 부릅니다
        guard userId != id else { return }
        userId = id
        var traits: [String: Any] = ["user_id": id]
        if let email { traits["email"] = email }
        if let name { traits["name"] = name }
        push("$identify", "", traits)
    }

    /// 로그아웃: 웹과 같이 새 고객(새 기기 번호·새 방문)으로 시작합니다. 앞 사람의 쌓인 줄은 그 사람·방문 그대로 나갑니다
    /// 이미 로그아웃한 뒤면 건너뜁니다(상담창 SDK와 둘 다 불러도 새 기기 번호는 한 번).
    public func reset() {
        queue.async { self.resetInQueue() }
    }

    private func resetInQueue() {   // queue 안에서만 부릅니다
        guard userId != nil else { return }
        push("$logout", "", nil)          // 로그아웃 줄은 나가는 사람·방문으로 남습니다
        userId = nil
        sessionId = UUID().uuidString
        deviceId = UUID().uuidString
        UserDefaults.standard.set(deviceId, forKey: Old.deviceKey)
    }

    /// 상담창 SDK가 이 실행에서 시험 표시를 켰나(지난 실행에 적힌 것은 안 집습니다 — pid로 가름)
    private static func linkedTestOn() -> Bool {
        guard let t = UserDefaults.standard.dictionary(forKey: Old.testKey) else { return false }
        return (t["pid"] as? Int) == Int(ProcessInfo.processInfo.processIdentifier) && (t["on"] as? Bool) == true
    }

    private static func loadPending() -> [[String: Any]] {
        guard let data = UserDefaults.standard.data(forKey: pendingKey),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list
    }
    private func savePending() {   // queue 안에서만 부릅니다
        UserDefaults.standard.set(try? JSONSerialization.data(withJSONObject: pending), forKey: IssuecatUsage.pendingKey)
    }

    /// 이 기기·이 방문의 번호입니다. 신고 보내기(IssuecatReport.swift)에 `visit: { IssuecatUsage.shared.ids }`로 주면
    /// 운영자가 신고에서 이 방문의 신고 전 행동으로 바로 갑니다.
    public var ids: (device: String, session: String) { queue.sync { (deviceId, sessionId) } }   // queue에서 읽는다 — 녹화·신고 줄이 아무 때나 불러도 reset과 겹치지 않게

    /// 쌓인 행동을 보냅니다. done에는 응답 코드가 옵니다(0은 인터넷 없음, nil은 보낼 것 없음).
    /// done은 보내기 줄(화면 스레드가 아님)에서 불립니다 — 그래서 @Sendable. 화면을 바꾸려면 그 안에서 DispatchQueue.main.async로 넘깁니다.
    public func flush(done: (@Sendable (Int?) -> Void)? = nil) {
        let finish = MkSendBox(done)
        queue.async {
            guard !self.stopped, let endpoint = self.endpoint, !self.pending.isEmpty else { finish.value?(nil); return }
            let batch = Array(self.pending.prefix(500))
            self.pending.removeFirst(batch.count)
            self.savePending()
            var body: [String: Any] = [
                "v": 1, "app": self.app, "a": self.deviceId, "s": self.sessionId, "w": self.sessionId,
                "u": self.userId.map { $0 as Any } ?? NSNull(),
                "sent": Int(Date().timeIntervalSince1970 * 1000),
                "e": batch,
            ]
            if self.test || IssuecatUsage.linkedTestOn() { body["test"] = true }
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.setValue(self.userAgent, forHTTPHeaderField: "user-agent")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            let sent = MkSendBox(batch)
            URLSession.shared.dataTask(with: request) { _, response, _ in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                self.queue.async {
                    switch status {
                    case 401, 403:                     // 모르는 설치키·꺼진 서비스: 더 보내도 같습니다
                        self.stopped = true
                        self.pending.removeAll()
                        self.savePending()
                    case 200..<300, 400, 413:          // 성공, 또는 이 묶음은 받을 수 없어서 버립니다
                        break
                    default:                           // 인터넷 없음·408·429·5xx: 나중에 다시
                        self.pending.insert(contentsOf: sent.value, at: 0)   // 같은 행동 번호 그대로 — 두 번 가도 한 번만 저장됩니다
                        self.savePending()
                    }
                    finish.value?(status)
                }
            }.resume()
        }
    }

    /// 값을 queue로 넘기는 상자 — 넘긴 뒤에는 queue 안에서만 씁니다(Swift 6 모드에서도 함수 꼴을 그대로 두려고)
    private struct MkSendBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
}

// MARK: 옛 코드 호환 — 앞 판(옛 이름 Cuelen·문제콕) 앱 코드·파일과 섞여도 돌게 하는 이름을 여기 모읍니다.

/// 옛 이름(Munjaekok) — 앞 판을 이 파일로 바꿔 넣어도 앱 코드가 그대로 돕니다
public typealias Munjaekok = IssuecatUsage

extension IssuecatUsage {
    /// 옛 이름들. 저장 자리 이름은 앞 판이 쓰던 값 그대로입니다 — 바꾸면 기기 번호·못 보낸 줄·상담창과 나누는 로그인 상태를 잃습니다.
    fileprivate enum Old {
        /// 앞 판 상담창 파일(Cuelen.swift)이 보내는 로그인 알림
        static let userNotification = Notification.Name("net.hiniki.cuelen.user")
        /// 상담창 SDK와 나누는 자리: 지금 로그인 상태, configure(test: true)가 이 실행에서 적는 시험 표시
        static let userKey = "cuelen.user"
        static let testKey = "cuelen.test"
        /// 이 파일의 저장 자리: 못 보낸 줄·기기 번호
        static let pendingKey = "munjaekok.pending"
        static let deviceKey = "munjaekok.device"
    }
    /// 앞 판 이름(cuelenUserNotification)으로 알림을 듣던 앱 코드가 그대로 돌게
    public static let cuelenUserNotification = Old.userNotification
}
