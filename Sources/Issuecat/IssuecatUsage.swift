import Foundation
import Security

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
    /// 화면 녹화(IssuecatReplay.swift)에 「문제가 났다」를 알리는 알림 — 녹화 양이 「오류가 난 방문만」이면 이때 앞 30초부터 보냅니다
    public static let troubleNotification = Notification.Name("com.issuecat.trouble")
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
    /// 기기 번호: 처음 한 번 만들어 키체인(이 기기에만, iCloud 동기화 안 함)에 둡니다 — 앱을 지웠다 다시 깔아도, TestFlight 판과 App Store 판을 바꿔도 같은 기기입니다.
    /// 앞 판이 UserDefaults에 둔 번호가 있으면 그 번호를 키체인으로 옮겨 씁니다(같은 사람이 새 사람으로 안 셉니다). 키체인을 못 쓰면 UserDefaults만 씁니다.
    private lazy var deviceId: String = {
        if let saved = DeviceKeychain.read() { UserDefaults.standard.set(saved, forKey: Old.deviceKey); return saved }
        let made = UserDefaults.standard.string(forKey: Old.deviceKey) ?? UUID().uuidString
        UserDefaults.standard.set(made, forKey: Old.deviceKey)
        DeviceKeychain.write(made)
        return made
    }()

    /// 이 앱이 시험판으로 도나 — 묶음의 pre로 보내면 Issuecat이 이 기기를 손님 숫자에서 뺍니다(「우리 팀 포함」으로 다시 봅니다). 정식판(App Store)은 nil.
    ///   "testflight": TestFlight·애플 심사(영수증 sandboxReceipt — TelemetryDeck·PostHog·RevenueCat과 같은 판별) · "dev": Xcode·애드혹 서명(개발 프로필, Sentry와 같은 판별)
    ///   · "simulator". 사내 배포(엔터프라이즈)·Developer ID 앱은 손님이 쓰는 판이라 nil입니다. 문의·신고는 이 값과 상관없이 신고함에 그대로 갑니다.
    ///   맥 전용 앱의 TestFlight 판은 영수증 이름이 같아(receipt) 여기서 못 가립니다 — 애플 심사 기기는 서버가 애플 망으로 가립니다.
    public static let buildKind: String? = {
        #if targetEnvironment(simulator)
        return "simulator"
        #else
        if let kind = provisionKind() { return kind }
        if (Bundle.main as ReceiptURLReading).appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" { return "testflight" }
        return nil
        #endif
    }()

    /// 앱에 든 개발 프로필(embedded.mobileprovision · 맥은 embedded.provisionprofile)로 가른다: App Store·TestFlight 판에는 없다.
    /// 모든 기기에 까는 사내 배포 프로필(ProvisionsAllDevices)은 손님 판이라 nil, 그 밖(개발·애드혹)은 "dev".
    private static func provisionKind() -> String? {
        let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
        guard let data = try? Data(contentsOf: url) else { return nil }
        // 서명 봉투 안의 plist 글만 꺼내 읽는다
        if let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
           let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
           plist["ProvisionsAllDevices"] as? Bool == true { return nil }
        return "dev"
    }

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
            IssuecatUsage.startReplay(origin: origin, installKey: installKey, app: app, userAgent: userAgent)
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

    /// 화면 녹화 파일(IssuecatReplay.swift)이 같은 앱에 있으면 같은 방문 번호로 녹화를 켭니다 — 녹화를 할지·얼마나·무엇을 가릴지는 녹화 파일이
    /// 운영 화면 설정(기록 수집 › 녹화 양·화면 가림)을 받아 따릅니다. 녹화 파일이 없으면 아무 일도 없습니다(두 파일이 서로를 몰라도 컴파일됩니다).
    private static func startReplay(origin: String, installKey: String, app: String, userAgent: String) {
        guard let cls = NSClassFromString("IssuecatReplay") as AnyObject?,
              cls.responds(to: NSSelectorFromString("issuecatAutoStart:")) else { return }
        let visit: @convention(block) () -> NSArray = { let i = IssuecatUsage.shared.ids; return [i.device, i.session] as NSArray }
        let info: NSDictionary = ["origin": origin, "installKey": installKey, "app": app, "userAgent": userAgent, "visit": unsafeBitCast(visit, to: AnyObject.self),
                                  "screen": lastScreen.value]   // configure 바로 뒤에 부른 첫 screen — 녹화가 「녹화하지 않기」 화면을 첫 장부터 압니다
        _ = cls.perform(NSSelectorFromString("issuecatAutoStart:"), with: info)
    }

    /// 문제가 났다고 녹화에 알립니다(녹화 양 「오류가 난 방문만」에서 이 방문을 앞 30초부터 보냅니다). $error·실패한 $api(5xx·인터넷 없음)·실패한 작업은 저절로 알립니다.
    public func trouble() { NotificationCenter.default.post(name: IssuecatUsage.troubleNotification, object: nil) }

    private static func isTrouble(_ name: String, _ props: [String: Any]?) -> Bool {
        switch name {
        case "$error": return true
        case "$op": return props?["phase"] as? String == "fail"
        case "$api":
            if props?["error"] != nil { return true }
            guard let status = (props?["status"] as? NSNumber)?.intValue else { return props?["ok"] as? Bool == false }
            return status == 0 || status >= 500
        default: return false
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
        if IssuecatUsage.isTrouble(name, props) { NotificationCenter.default.post(name: IssuecatUsage.troubleNotification, object: nil) }
    }

    /// 화면이 바뀔 때. 상담창(Issuecat.swift)도 넣었다면 이 이름이 신고의 「앱 화면」으로도 붙습니다(Issuecat.setScreen을 따로 안 불러도 됩니다).
    public func screen(_ path: String, title: String? = nil) {
        IssuecatUsage.lastScreen.value = path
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
        DeviceKeychain.write(deviceId)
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
            if let kind = IssuecatUsage.buildKind { body["pre"] = kind }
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

    /// 기기 번호를 두는 키체인 자리 — 이 기기에서만(ThisDeviceOnly, 백업·iCloud로 다른 기기에 안 감), 처음 잠금을 푼 뒤 읽힘(앱이 뒤에서 켜져도 읽힘)
    private enum DeviceKeychain {
        static var base: [String: Any] {
            var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.issuecat.usage", kSecAttrAccount as String: "device"]
            #if os(macOS)
            q[kSecUseDataProtectionKeychain as String] = true   // 맥도 아이폰과 같은 키체인(허락 창 없음). 서명 권한이 없어 못 쓰면 UserDefaults 번호만 씁니다
            #endif
            return q
        }
        static func read() -> String? {
            var q = base
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data, let v = String(data: data, encoding: .utf8), !v.isEmpty else { return nil }
            return v
        }
        static func write(_ value: String) {
            let data = Data(value.utf8)
            let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            if SecItemUpdate(base as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
                SecItemAdd(base.merging(attrs) { $1 } as CFDictionary, nil)
            }
        }
    }

    /// 마지막 화면 이름(어느 스레드에서나 읽고 씀)
    private static let lastScreen = LockedText()
    private final class LockedText: @unchecked Sendable {
        private let lock = NSLock()
        private var text = ""
        var value: String {
            get { lock.lock(); defer { lock.unlock() }; return text }
            set { lock.lock(); text = newValue; lock.unlock() }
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

/// 영수증 주소(appStoreReceiptURL)는 iOS 18에서 「앞으로 뺄 것」으로 표시됐지만 지금도 맞게 답한다 — 이 길로 읽어 앱 빌드에 경고가 안 뜨게 한다.
/// (대신할 StoreKit 2 AppTransaction은 비동기이고 영수증이 없으면 App Store 로그인 창을 띄울 수 있어 쓰지 않는다)
private protocol ReceiptURLReading { var appStoreReceiptURL: URL? { get } }
extension Bundle: ReceiptURLReading {}
