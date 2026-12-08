// Issuecat 문의 창 — Swift Package(https://github.com/issuecat/issuecat-ios)로 넣고 한 줄로 엽니다. (iOS 15+, UIKit·SwiftUI 둘 다)
//
//   Issuecat.configure(installKey: "INSTALL_KEY")      // 앱이 켜질 때 한 번
//   Issuecat.open()                                     // 「문의하기」 단추에서
//
// 흔들어 신고(기본 켬): 휴대폰을 흔들면 화면 아래에 작은 시트가 먼저 뜹니다(스레드 Threads 앱 방식) — 제목·짧은 설명·「문제 신고하기」 단추·「흔들어서 문제 신고」 스위치.
//   단추를 눌러야 신고 창(open(kind: "report"))이 흔든 순간의 화면 그림을 싣고 열립니다. 스위치를 끄면 이 기기에 저장해 앱을 다시 켜도 흔들어도 안 뜹니다(Issuecat.shakeToReport).
//   기기에서는 가속도로 0.25초 넘게 계속 흔들었는지 봅니다(안드로이드·Sentry 안드로이드와 같은 Square Seismic 기준 — 살짝 움직인 것은 안 뜸, 권한 없음).
//   iOS 시스템 흔들기(motionShake)에 기대지 않아, 손쉬운 사용의 「흔들어서 실행 취소」를 끈 기기·글을 쓰는 중(키보드)에도 뜹니다 —
//   글을 쓰다 흔들어 iOS 「실행 취소」 창이 뜨면 그 창을 두고 시트는 안 띄웁니다(두 창이 겹치지 않게).
//   가속도계가 없는 시뮬레이터는 시스템 흔들기만이라 Device › Shake에서도 뜹니다. 앱 전체에서 끄려면 configure(…, shake: false).
// 앱이 넘기는 닫힘: onUnread·onPushReady는 화면 스레드에서 부릅니다(@MainActor) — 그 안에서 뷰를 바로 바꿔도 됩니다.
//
// 화면(첫 화면·문의하기·문제 신고하기, 서비스 이름·색, 지난 문의, 답장)은 Issuecat이 웹에서 그대로 줍니다 — 운영 화면에서 바꾸면 앱을 다시 내지 않아도 바뀝니다.
// 이 파일은 그 화면을 화면 전체 웹뷰로 띄우고, 앱 화면 그림·대화 열쇠·안 읽은 답 수·푸시 토큰·망이 끊겨 못 보낸 문의만 주고받습니다.
// 사진 붙이기: 화면의 클립 단추를 누르면 이 파일이 iOS 사진 고르기(PHPickerViewController — 앱 권한이 필요 없음)를 띄웁니다. 한 번에 10장까지.
//   「사진 찍기」 줄은 앱 Info.plist에 NSCameraUsageDescription이 있을 때만 보입니다 — 없으면 그 줄이 없어 앱이 닫히지 않습니다(따로 할 일 없음).
//   웹뷰 기본 고르기는 쓰지 않습니다: 그 메뉴는 카메라 허락 글을 보지 않고 「사진 찍기」를 넣어, 글이 없는 앱에서 누르면 iOS가 앱을 닫습니다.
// 받는 곳: https://issuecat.com/sdk/Issuecat.swift · 안내: https://issuecat.com/install/mobile/ios.md
// 보낼 곳: configure에 baseURL을 빼면 Issuecat 운영 주소(https://issuecat.com)로 보냅니다 — 시험 서버·자기 서버를 쓰면 baseURL을 꼭 적으세요(위 주소들도 운영 주소 기준).
// 이용 기록(IssuecatUsage.swift)도 넣었다면 Issuecat.identify·Issuecat.reset 한 번으로 그쪽도 같이 바뀝니다.
// 옛 이름 Cuelen: 앞 판 Cuelen.swift를 이 파일로 바꿔 넣으면 앱의 Cuelen.configure·Cuelen.open 같은 코드는 고치지 않아도 그대로 돕니다(맨 아래 「옛 코드 호환」).
// 옛 파일(Cuelen.swift)은 지워요 — 같이 두면 Xcode가 「ambiguous」·「invalid redeclaration」으로 멈춰요.
// Swift 5·6 언어 모드 둘 다 됩니다. 공개 함수는 어느 스레드에서 불러도 되고, 안에서는 화면 스레드(MainActor)에서만 일합니다.
import CoreMotion
import CryptoKit
import Foundation
import PhotosUI
import Security
import SwiftUI
import UIKit
import WebKit

public enum Issuecat {
    public static let version = "1.5.3"

    // MARK: 공개 API

    /// 설치키와 주소. 앱이 켜질 때 한 번. app은 운영 화면 「받은 곳」에 보일 앱 이름표(없으면 번들 id).
    /// capture: false면 문의에 앱 화면 그림을 싣지 않고 화면의 「지금 화면」 줄도 감춥니다(자기 창이 없는 앱 등). 사진 붙이기는 그대로.
    /// test: true면 이 앱이 보내는 문의가 신고함에 「시험」으로 들어갑니다 — 운영자 알림·손님 숫자에 안 섞입니다. 설치를 확인하는 동안만 켜고 내놓을 판에서는 뺍니다(예: #if DEBUG).
    /// 이용 기록(IssuecatUsage.swift)도 넣었다면 그쪽 행동·녹화도 같이 시험 기록으로 갑니다(check의 test).
    /// accent: 문의 창 강조색(앱 색, 예 "#0b6ef6"). accentDark: 어두운 화면에서만 쓸 색. 안 주면 운영 화면 서비스 설정의 색입니다.
    /// locale: 창의 말("ko"·"en"). 안 주면 앱이 지금 쓰는 말(Bundle.main.preferredLocalizations — 앱에 그 말의 지역화가 있어야 고릅니다).
    ///   글만 한국어이고 지역화(ko.lproj)가 없는 앱은 영어로 고를 수 있으니 locale: "ko"를 줍니다.
    /// shake: 흔들어 신고(기본 true) — 휴대폰을 흔들면 아래 시트가 뜨고, 그 안의 「문제 신고하기」로 신고 창이 열립니다. false면 흔들어도 아무것도 안 뜹니다(open()은 그대로).
    ///   시트의 「흔들어서 문제 신고」 스위치는 앱을 쓰는 사람이 이 기기에서만 끄는 것입니다(Issuecat.shakeToReport) — 앱 설정 화면에 같은 스위치를 둘 수 있습니다.
    /// shakeOffHint: 그 스위치를 끌 때 시트에 보일 한 줄 — 앱에서 신고하는 다른 길을 적습니다(예: "설정 › 고객센터 › 문제 신고에서 알릴 수 있어요").
    ///   안 주면 「이제 흔들어도 이 창이 뜨지 않아요. 문제는 앱의 문의하기에서도 신고할 수 있어요.」(영어 화면은 영어로)
    public static func configure(installKey: String, baseURL: URL = URL(string: "https://issuecat.com")!, app: String? = nil, capture: Bool = true, test: Bool = false, accent: String? = nil, accentDark: String? = nil, locale: String? = nil, shake: Bool = true, shakeOffHint: String? = nil) {
        onMain {
            state.installKey = installKey
            state.baseURL = baseURL
            state.app = app ?? Bundle.main.bundleIdentifier
            state.capture = capture
            state.test = test
            state.accent = accent
            state.accentDark = accentDark
            state.locale = locale
            state.shake = shake
            state.shakeOffHint = shakeOffHint
            if shake { ShakeHook.install() }
            ShakeMeter.sync()
            // 이용 기록(IssuecatUsage.swift)에 시험 표시를 알린다 — 이 실행의 pid와 함께(지난 실행 값은 그쪽이 안 집는다)
            UserDefaults.standard.set(["on": test, "pid": Int(ProcessInfo.processInfo.processIdentifier)], forKey: Issuecat.Old.testKey)
            state.startForegroundWatch()
            state.carryAnon()   // configure 전에 identify한 사람
            state.syncPerson()
            state.flushOutbox()
        }
    }

    /// 손님 정보(선택) — 운영 화면 「신고자」에 보입니다. 로그아웃은 reset().
    /// 이용 기록(IssuecatUsage.swift)을 같은 앱에 넣었으면 그쪽 identify도 같이 됩니다 — 따로 안 불러도 됩니다(둘 다 불러도 한 번만 셉니다).
    /// 대화 열쇠는 사람마다 따로 둡니다 — 로그아웃(reset)을 못 부른 채(세션 만료 등) 다른 사람이 identify돼도 그 사람 것만 보입니다.
    /// 로그인 전에 보낸 문의는 identify한 사람의 것으로 이어집니다(지난 문의·새 답 수·운영 화면 신고자).
    /// hash(선택): 내 서버가 서비스 비밀 키로 만든 확인 값(HMAC-SHA256(id)의 16진수). 주면 그 사람이 다른 기기(웹·다른 폰·데스크톱)에서 보낸 문의도
    ///   이 기기의 지난 문의·새 답 수에 이어집니다. 비밀 키는 앱에 넣지 않습니다 — 로그인할 때 내 서버에서 받은 값을 그대로 넘깁니다.
    /// avatar(선택): 회원 사진 주소(https). 운영 화면 얼굴 자리에 그 사진이 보입니다 — 없으면 이름 머리글자. company(선택): 회사 이름 — 고객 정보 칸에 「회사」로.
    public static func identify(id: String, name: String? = nil, email: String? = nil, hash: String? = nil, avatar: String? = nil, company: String? = nil) {
        onMain {
            let changed = state.user?["id"] != id
            state.user = ["id": id, "name": name, "email": email, "hash": hash, "avatar": avatar, "company": company].compactMapValues { $0 }
            state.carryAnon()
            state.syncPerson()
            let saved = state.allThreads().map { ["reportId": $0.reportId, "threadKey": $0.threadKey] }
            state.screen?.send(["type": "config", "user": state.user ?? [:], "context": state.contextJSON(), "threads": saved])
            state.announceUser()
            if changed { state.refreshUnread() }
        }
    }

    /// 흔들어 신고를 이 기기에서 켜 둘지(기본 true) — 앱을 쓰는 사람이 흔들면 뜨는 시트의 스위치로 바꾸는 값이고, 기기에 저장돼 앱을 다시 켜도 그대로입니다.
    /// 앱 설정 화면에 「흔들어서 문제 신고」 스위치를 두려면 이 값을 읽고 씁니다. configure(shake: false)면 이 값과 상관없이 흔들어도 안 뜹니다.
    public static var shakeToReport: Bool {
        get { !UserDefaults.standard.bool(forKey: shakeOffKey) }
        set {
            UserDefaults.standard.set(!newValue, forKey: shakeOffKey)
            onMain { ShakeMeter.sync() }   // 껐으면 가속도도 멈춘다
        }
    }
    fileprivate static let shakeOffKey = "issuecat.shake.off"

    /// 로그아웃 때: 손님 정보·이 기기의 대화 열쇠·안 읽은 수를 지우고, 푸시 토큰을 이 서비스의 대화에서 뺍니다 — 다음 사람에게 앞사람 대화가 보이지 않게.
    /// 이용 기록(IssuecatUsage.swift)을 같은 앱에 넣었으면 그쪽 reset도 같이 됩니다.
    public static func reset() {
        onMain { state.reset() }
    }

    /// 예전에 직접 그린 화면(IssuecatReport 등)으로 받은 대화 열쇠를 넘깁니다 — 「지난 문의」에 이어 보입니다. 쥔 푸시 토큰도 겁니다.
    public static func importThreads(_ threads: [(reportId: String, threadKey: String)]) {
        let list = threads.map { SavedThread(reportId: $0.reportId, threadKey: $0.threadKey) }
        onMain {
            for t in list.reversed() {
                state.store.add(t)
                state.attachPush(reportId: t.reportId, threadKey: t.threadKey)
            }
            state.refreshUnread()
        }
    }

    /// 지금 보이는 앱 화면 이름(선택, 예 "/settings"·"결제") — 신고에 「앱 화면」으로 붙습니다(Sentry setCurrentScreen과 같은 자리).
    /// 안 불러도 됩니다: 신고 창을 열 때 보이던 화면(UIViewController, SwiftUI는 그 화면 타입 이름)을 SDK가 저절로 붙입니다.
    /// 이용 기록(IssuecatUsage.swift)의 screen(_:)을 부르는 앱은 그 이름이 저절로 여기로 옵니다. nil이면 다시 저절로 잡습니다.
    public static func setScreen(_ name: String?) {
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        onMain { state.givenScreen = (n?.isEmpty ?? true) ? nil : String(n!.prefix(200)) }
    }

    /// 지금 이름이 name일 때만 지운다(.issuecatScreen이 화면을 떠날 때)
    static func clearScreen(ifStill name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        onMain { if state.givenScreen == String(n.prefix(200)) { state.givenScreen = nil } }
    }

    /// 신고에 같이 실을 앱 정보(선택) — 앱 판·OS·기기·언어·앱 화면은 SDK가 넣습니다. 글자만, 웹 위젯 context와 같은 한도.
    public static func setContext(_ context: [String: String]) {
        onMain {
            state.extraContext = context
            state.screen?.send(["type": "config", "context": state.contextJSON()])
        }
    }

    /// 문의 창을 엽니다. thread: 답 알림을 눌렀을 때 그 신고 번호(푸시의 threadId)를 주면 그 대화가 바로 열립니다.
    public static func open(thread: String? = nil) {
        onMain { state.open(thread: thread, kind: nil) }
    }

    /// 문의 창을 그 갈래로 바로 엽니다: kind "inquiry"(문의하기 — 운영자와 대화) · "report"(문제 신고하기 — 지금 화면부터).
    /// 운영자가 꺼 둔 갈래를 부르면 켜진 갈래로 열립니다. 그냥 open()은 첫 화면(손님이 고름)입니다. 창이 이미 열려 있으면 그 갈래로 옮깁니다.
    public static func open(kind: String) {
        onMain { state.open(thread: nil, kind: kind) }
    }

    /// 지난 문의부터 엽니다: view "threads" — 앱 메뉴 「내 문의」에서. 지난 문의가 없으면 첫 화면입니다. 창이 이미 열려 있으면 그 자리로 옮깁니다.
    public static func open(view: String) {
        onMain { state.open(thread: nil, kind: nil, view: view) }
    }

    /// 안 읽은 답 수. 창이 열려 있으면 바뀔 때마다, 닫혀 있으면 앱이 앞에 있는 동안 서버에 물어 부릅니다(15초에서 2분까지 점점 느리게, 앞으로 올 때 바로 — 지금 값도 한 번).
    /// 늘 화면 스레드(MainActor)에서 부릅니다 — 그 안에서 배지 같은 뷰를 바로 바꿔도 됩니다(Swift 6 모드에서도 컴파일러가 그렇게 압니다).
    public static func onUnread(_ callback: @escaping @MainActor (Int) -> Void) {
        onMain {
            state.unreadCallback = callback
            state.refreshUnread()
        }
    }

    /// 답 푸시 토큰(APNs 16진수면 platform "apns", Firebase로 받으면 "fcm"). 쥐고 있다가 보낸 문의마다 겁니다.
    /// 운영자가 서비스 설정 「앱 고객에게 푸시」에 그 열쇠를 아직 안 올렸으면 서버가 ready:false로 답합니다(등록은 됨, 푸시는 안 감) —
    /// 그때 onPushReady에 false가 오고, 이 앱에서 한 번 콘솔에 「[Issuecat] 푸시 열쇠가 아직 없어요」를 찍습니다.
    public static func registerPush(token: String, platform: String = "apns") {
        onMain {
            state.pushToken = (token, platform)
            for t in state.allThreads() { state.attachPush(reportId: t.reportId, threadKey: t.threadKey) }
        }
    }

    /// (선택) 토큰을 대화에 걸 때마다 서버 답: true = 푸시 준비됨, false = 운영자가 그 종류(apns·fcm)의 푸시 열쇠를 아직 안 올림.
    /// 늘 화면 스레드(MainActor)에서 부릅니다.
    public static func onPushReady(_ callback: @escaping @MainActor (Bool) -> Void) {
        onMain { state.pushReadyCallback = callback }
    }

    /// APNs 기기 토큰(Data)을 registerPush에 줄 16진수 글로.
    public static func hex(_ deviceToken: Data) -> String { deviceToken.map { String(format: "%02x", $0) }.joined() }

    /// 받은 푸시가 Issuecat 답이면 그 신고 번호 — Issuecat.open(thread:)에 줍니다.
    public static func threadId(fromPush userInfo: [AnyHashable: Any]) -> String? {
        ((userInfo["issuecat"] ?? userInfo[oldPushMark]) as? String) == "reply" ? userInfo["threadId"] as? String : nil
    }

    // MARK: 안

    @MainActor private static let state = State()
    private static func onMain(_ f: @escaping @MainActor () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated { f() } } else { let b = SendBox(f); DispatchQueue.main.async { MainActor.assumeIsolated { b.value() } } }
    }

    /// 값을 화면 스레드로 넘기는 상자 — 넘긴 뒤에는 화면 스레드에서만 씁니다(Swift 6 모드에서도 공개 함수 꼴을 그대로 두려고)
    fileprivate struct SendBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

    /// 이용 기록(IssuecatUsage.swift)과 로그인을 잇는 알림 이름 — 두 파일이 서로를 몰라도(하나만 넣어도) 컴파일됩니다.
    /// 로그인: userInfo = ["id", "name"?, "email"?], 로그아웃: userInfo 없음. 지금 로그인 상태는 UserDefaults의 Old.userKey 자리(이 실행에서 쓴 것만 — "pid"로 가름).
    fileprivate static let userNotification = Notification.Name("com.issuecat.user")
    /// 이용 기록(IssuecatUsage.swift)의 screen(_:)이 보내는 화면 이름 알림 — userInfo ["name": 화면 이름]
    fileprivate static let screenNotification = Notification.Name("com.issuecat.screen")
    /// 문의 화면과 주고받는 다리 이름과 메시지 표시 칸
    fileprivate static let bridgeName = "IssuecatBridge"
    fileprivate static let messageMark = "issuecat"
    /// 앱 → 화면: 화면의 window.issuecatReceive로. 없으면(앞 판 화면) 옛 이름 window.Cuelen.receive로 — 있는 것 하나에만 보낸다
    fileprivate static func receiveJS(_ json: String) -> String {
        "(window.issuecatReceive||(window.\(Old.screenObject)&&window.\(Old.screenObject).receive)||function(){})(\(json))"
    }

    fileprivate struct SavedThread: Codable { let reportId: String; let threadKey: String }

    /// 대화 열쇠는 Keychain에 둡니다 — 앱을 지웠다 다시 깔아도 남아 「지난 문의」가 이어집니다(UserDefaults는 지우면 사라짐).
    fileprivate struct ThreadStore {
        let account: String
        private let service = Issuecat.Old.threadsService
        func threads() -> [SavedThread] {
            var q = base()
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: AnyObject?
            // Keychain을 못 쓰는 앱(서명 권한 없음 등)은 UserDefaults 사본으로 — 그때는 앱을 지우면 사라진다
            let data = SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : UserDefaults.standard.data(forKey: "\(service).\(account)")
            return data.flatMap { try? JSONDecoder().decode([SavedThread].self, from: $0) } ?? []
        }
        func add(_ t: SavedThread) {
            var list = threads().filter { $0.reportId != t.reportId }
            list.insert(t, at: 0)
            guard let data = try? JSONEncoder().encode(Array(list.prefix(200))) else { return }
            UserDefaults.standard.set(data, forKey: "\(service).\(account)")
            let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
            if SecItemUpdate(base() as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
                var q = base()
                attrs.forEach { q[$0.key] = $0.value }
                SecItemAdd(q as CFDictionary, nil)
            }
        }
        func clear() {
            SecItemDelete(base() as CFDictionary)
            UserDefaults.standard.removeObject(forKey: "\(service).\(account)")
        }
        private func base() -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        }
    }

    @MainActor fileprivate final class State {
        var installKey = ""
        var baseURL = URL(string: "https://issuecat.com")!
        var app: String?
        var user: [String: String]?
        var extraContext: [String: String] = [:]
        /// 앱이 알린 화면 이름(setScreen·이용 기록의 screen) — 있으면 이것, 없으면 보이는 화면에서 저절로
        var givenScreen: String?
        var unreadCallback: (@MainActor (Int) -> Void)?
        var pushReadyCallback: (@MainActor (Bool) -> Void)?
        private var warnedNotReady = false
        var pushToken: (token: String, provider: String)?
        var capture = true
        var test = false
        var accent: String?
        var accentDark: String?
        var locale: String?
        var shake = true
        var shakeOffHint: String?
        var lastShake = Date.distantPast
        /// 키보드가 떠 있나 — 글을 쓰는 중에 흔들면 iOS가 「실행 취소」 창을 띄울 수 있어, 그때는 잠깐 기다려 그 창이 떴는지 본다(두 창이 겹치지 않게)
        var keyboardUp = false
        weak var screen: ScreenController?
        weak var sheet: ShakeSheet?
        private var watching = false
        /// 다른 기기에서 보낸 대화(확인 값으로 서버가 다시 만들어 준 열쇠)는 메모리에만 — Keychain에 남기지 않고 앱이 켜질 때·앞에 올 때 다시 받는다
        private var personThreads: [SavedThread] = []
        private var personAccount = ""
        /// 이 기기에서 보낸 대화(Keychain) + 받은 대화(메모리)
        func allThreads() -> [SavedThread] {
            let own = store.threads()
            guard personAccount == who, !personThreads.isEmpty else { return own }
            let ids = Set(own.map { $0.reportId })
            return own + personThreads.filter { !ids.contains($0.reportId) }
        }
        /// 받은 대화를 메모리에 더한다(열쇠가 바뀌었으면 새 값으로) — 새로 더한 것만 true
        @discardableResult func rememberPerson(_ r: String, _ k: String) -> Bool {
            if personAccount != who { personThreads = []; personAccount = who }
            if store.threads().contains(where: { $0.reportId == r }) { return false }
            if let i = personThreads.firstIndex(where: { $0.reportId == r }) {
                if personThreads[i].threadKey != k { personThreads[i] = SavedThread(reportId: r, threadKey: k) }
                return false
            }
            personThreads.append(SavedThread(reportId: r, threadKey: k))
            return true
        }
        /// 대화 열쇠 자리: 로그인한 사람마다 따로(설치키 + 아이디 해시), 로그인 없이 쓰는 앱은 설치키 하나
        var who: String {
            guard let id = user?["id"] else { return installKey }
            let h = SHA256.hash(data: Data("\(installKey):\(id)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            return "\(installKey):u:\(h)"
        }
        var store: ThreadStore { ThreadStore(account: who) }

        /// 로그인하면 이 기기의 익명 대화를 그 사람에게(Intercom 리드 → 사용자·Chatwoot setUser처럼): 로그인 없이 보낸 대화(설치키 자리)를
        /// 그 사람 자리로 옮기고 설치키 자리는 비운다 — 한 번 사람에게 간 대화는 익명 자리로 돌아가지 않아 로그아웃 뒤·다음 사람에게는 안 보인다.
        /// 앞 판(사람 구분 없이 설치키 자리 하나)이 남긴 목록도 이 길로 처음 identify하는 사람(앱이 되살린 로그인)에게 간다.
        /// 서버에도 「이 대화들은 이 사람」을 알린다(운영 화면 신고자) — 못 알렸으면 다음 identify 때 다시.
        /// identify를 안 쓰는 앱은 설치키 자리를 지금처럼 이 기기의 목록으로 쓴다.
        func carryAnon() {
            guard let u = user, !installKey.isEmpty else { return }
            let anon = ThreadStore(account: installKey)
            let list = anon.threads()
            let pendingKey = Issuecat.Old.threadsMovedPrefix + who
            if !list.isEmpty {
                for t in list.reversed() { store.add(t) }
                // 그 사람 자리에서 다 읽힐 때만 익명 자리를 비운다 — 못 썼으면 그대로 두고 다음 identify 때 다시
                let have = Set(store.threads().map { $0.reportId })
                guard list.allSatisfy({ have.contains($0.reportId) }) else { return }
                anon.clear()
                UserDefaults.standard.set(true, forKey: pendingKey)
            }
            guard UserDefaults.standard.bool(forKey: pendingKey) else { return }
            let mine = store.threads().prefix(50).map { ["reportId": $0.reportId, "threadKey": $0.threadKey] }
            post("/v1/ingest/threads/claim", ["installKey": installKey, "user": u, "threads": Array(mine)]) { obj in
                if obj?["ok"] as? Bool == true { UserDefaults.standard.removeObject(forKey: pendingKey) }
            }
        }

        /// 기기 사이 잇기: identify에 확인 값(hash)이 있으면 그 사람의 모든 문의(다른 기기에서 보낸 것 포함)를 받아 이 기기 목록에 더한다.
        /// 이 기기가 쥔 대화는 그 사람에게 이어 다른 기기에서도 보이게 한다. 확인 값이 틀리면(401) 아무것도 안 바뀐다 — 이 기기 목록만.
        func syncPerson() {
            guard let u = user, let id = u["id"], let hash = u["hash"], !installKey.isEmpty else { return }
            let account = who
            let mine = store.threads().prefix(50).map { ["reportId": $0.reportId, "threadKey": $0.threadKey] }
            post("/v1/ingest/threads/mine", ["installKey": installKey, "user": ["id": id, "hash": hash], "threads": Array(mine)]) { obj in
                guard account == self.who, let list = obj?["threads"] as? [[String: Any]] else { return }
                var added = false
                for t in list.reversed() {
                    guard let r = t["reportId"] as? String, let k = t["threadKey"] as? String, !r.isEmpty, !k.isEmpty else { continue }
                    if self.rememberPerson(r, k) {
                        self.attachPush(reportId: r, threadKey: k)
                        added = true
                    }
                }
                if added { self.refreshUnread() }
            }
        }

        func startForegroundWatch() {
            guard !watching else { return }
            watching = true
            // 이용 기록(IssuecatUsage.swift)의 screen(_:)이 알리는 화면 이름 — 두 파일이 서로를 몰라도(하나만 넣어도) 컴파일됩니다
            NotificationCenter.default.addObserver(forName: Issuecat.screenNotification, object: nil, queue: .main) { note in
                let name = note.userInfo?["name"] as? String
                MainActor.assumeIsolated { Issuecat.state.givenScreen = (name?.isEmpty ?? true) ? nil : String(name!.prefix(200)) }
            }
            NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    Issuecat.state.refreshUnread()
                    Issuecat.state.flushOutbox()
                    Issuecat.state.syncPerson()   // 다른 기기에서 그사이 보낸 문의
                    ShakeMeter.sync()
                }
            }
            NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Issuecat.state.keyboardUp = true }
            }
            NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Issuecat.state.keyboardUp = false }
            }
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Issuecat.state.stopPolling(); ShakeMeter.stop() }   // 뒤에 있는 동안 가속도는 안 받는다
            }
        }

        /// 이용 기록 쪽에 지금 로그인 상태를 알린다(같은 사람·이미 로그아웃이면 그쪽이 건너뜀)
        func announceUser() {
            // 확인 값(hash)은 이용 기록 쪽에 넘기지 않는다 — 문의 창만 쓴다
            let shared = user?.filter { $0.key != "hash" }
            if let u = shared {
                var saved: [String: Any] = u
                saved["pid"] = Int(ProcessInfo.processInfo.processIdentifier)
                UserDefaults.standard.set(saved, forKey: Issuecat.Old.userKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Issuecat.Old.userKey)
            }
            NotificationCenter.default.post(name: Issuecat.userNotification, object: nil, userInfo: shared)
            NotificationCenter.default.post(name: Issuecat.Old.userNotification, object: nil, userInfo: shared)   // 앞 판 이용 기록 파일이 듣는 이름(새 판은 둘 다 듣고 같은 사람은 한 번만 셉니다)
        }

        func reset() {
            personThreads = []                          // 다른 기기에서 받은 열쇠(메모리)
            store.clear()                               // 로그아웃하는 사람의 대화 열쇠
            ThreadStore(account: installKey).clear()    // 로그인 없이 보낸 것도(앞 판과 같이 이 기기에서 지운다)
            user = nil
            announceUser()
            if let p = pushToken { post("/v1/ingest/threads/push/remove", ["installKey": installKey, "token": p.token]) { _ in } }
            // 화면이 제 저장소(localStorage)에 둔 대화 목록도 지운다 — 남기면 다음 사람에게 보인다
            let host = baseURL.host ?? ""
            WKWebsiteDataStore.default().fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
                let mine = records.filter { $0.displayName == host || host.hasSuffix($0.displayName) }
                MainActor.assumeIsolated {
                    WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: mine) {}
                }
            }
            screen?.dismiss(animated: false)
            unreadCallback?(0)
        }

        func contextJSON() -> [String: String] {
            var c: [String: String] = [:]
            if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String { c["appVersion"] = v }
            c["os"] = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
            var sys = utsname()
            uname(&sys)
            let machine = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            c["device"] = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
            // 앱의 말(Sentry device.locale과 같은 값) — 상담창(WebView)의 말·사용자 에이전트가 아니라 앱 쪽 값을 운영 화면이 먼저 보인다
            c["locale"] = (Locale.current.identifier.split(separator: "@").first.map(String.init) ?? "").replacingOccurrences(of: "_", with: "-")   // ko-KR(BCP 47 — 안드로이드·RN과 같은 꼴)
            // 신고 직전 앱 화면: 앱이 알린 이름, 없으면 보이는 화면의 이름(Sentry app.view_names·Instabug Current View와 같은 순서)
            if let s = givenScreen ?? Self.contentController().flatMap({ Self.screenLabel($0) ?? Self.screenTitle($0) }) { c["screen"] = s }
            extraContext.forEach { c[$0.key] = $0.value }
            return c
        }

        func cfg(thread: String?, kind: String? = nil) -> [String: Any] {
            var o: [String: Any] = ["v": 1, "sdk": "swift/\(Issuecat.version)", "context": contextJSON()]
            if let a = app { o["app"] = a }
            if !capture { o["capture"] = false }
            if test { o["test"] = true }
            if let u = user { o["user"] = u }
            let saved = allThreads()
            if !saved.isEmpty { o["threads"] = saved.map { ["reportId": $0.reportId, "threadKey": $0.threadKey] } }
            if let t = thread { o["thread"] = t }
            if let k = kind { o["kind"] = k }
            o["pick"] = true   // 사진 고르기는 이 파일이(pick-photos → photos)
            if let a = accentJSON() { o["accent"] = a }
            // 창의 말: 앱이 정한 값, 없으면 앱이 지금 고른 지역화(휴대폰 언어가 아니라 앱이 실제로 돌고 있는 말)
            if let l = locale ?? Bundle.main.preferredLocalizations.first(where: { $0 != "Base" }) ?? Bundle.main.developmentLocalization { o["locale"] = l }
            return o
        }

        /// 앱 색: 한 색이면 글 하나(두 판 같은 색), 어두운 색이 있으면 { light, dark }
        func accentJSON() -> Any? {
            if let d = accentDark {
                var o: [String: String] = ["dark": d]
                if let a = accent { o["light"] = a }
                return o
            }
            return accent
        }

        /// shot: 흔든 순간 찍어 둔 앱 화면(시트가 덮기 전) — 없으면 지금 화면을 찍는다
        func open(thread: String?, kind: String?, view: String? = nil, shot preShot: String? = nil) {
            guard !installKey.isEmpty else { assertionFailure("Issuecat.configure(installKey:)를 먼저 부르세요"); return }
            if let s = screen {
                // 이미 열려 있으면(빠르게 두 번 눌러도 창은 하나) 그 자리로 옮긴다
                if let t = thread { s.send(["type": "config", "threads": cfg(thread: nil)["threads"] ?? [], "thread": t]) }
                else if let k = kind { s.send(["type": "config", "kind": k]) }
                else if let v = view { s.send(["type": "config", "view": v]) }
                return
            }
            guard let top = Self.topController() else { return }
            let shot = capture ? (preShot ?? Self.snapshot(top.view.window)) : nil   // 문의 창이 덮기 전의 앱 화면
            var c = cfg(thread: thread, kind: kind)
            if let v = view { c["view"] = v }
            let json = (try? JSONSerialization.data(withJSONObject: c)) ?? Data()
            var comps = URLComponents(url: baseURL.appendingPathComponent("inquiry"), resolvingAgainstBaseURL: false)!
            comps.queryItems = [URLQueryItem(name: "k", value: installKey)]
            comps.fragment = "cfg=" + json.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            let vc = ScreenController(url: comps.url!, shot: shot, origin: baseURL)
            #if DEBUG
            // 개발 빌드에서 한 번 알린다(Apptentive WebVewController.swift:89-100, BSD-3 방식 — 다만 멈추지 않고 글만): 카메라 허락 글이 없으면 「사진 찍기」 줄을 감춘다
            if !Self.warnedCamera, Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") == nil {
                Self.warnedCamera = true
                print("[Issuecat] Info.plist에 NSCameraUsageDescription이 없어 문의 창 사진 고르기에 「사진 찍기」 줄을 감춥니다(사진 보관함은 그대로). 카메라로 찍게 하려면 그 키를 넣으세요.")
            }
            #endif
            screen = vc
            stopPolling()
            top.present(vc, animated: true)
        }

        // 화면 → 앱
        func handle(_ m: [String: Any], from vc: ScreenController) {
            switch m["type"] as? String {
            case "capture-request":
                let id = m["id"] as? String ?? ""
                if let jpeg = vc.shot { vc.send(["type": "capture", "id": id, "jpeg": jpeg]) } else { vc.send(["type": "capture", "id": id, "none": true]) }
            case "sent":
                if let r = m["reportId"] as? String, let k = m["threadKey"] as? String {
                    store.add(SavedThread(reportId: r, threadKey: k))
                    attachPush(reportId: r, threadKey: k)
                }
            case "threads":
                // 창이 받아 온 대화(다른 기기에서 보낸 것·옛 길의 것) — 쥐어 두면 창이 닫혀 있을 때도 새 답 수에 든다.
                // 다른 기기에서 보낸 것(from "person")은 메모리에만, 옛 길의 것은 Keychain에
                let person = m["from"] as? String == "person"
                for t in (m["threads"] as? [[String: Any]] ?? []).reversed() {
                    guard let r = t["reportId"] as? String, let k = t["threadKey"] as? String, !r.isEmpty, !k.isEmpty else { continue }
                    if person {
                        if rememberPerson(r, k) { attachPush(reportId: r, threadKey: k) }
                    } else if !store.threads().contains(where: { $0.reportId == r }) {
                        store.add(SavedThread(reportId: r, threadKey: k))
                        attachPush(reportId: r, threadKey: k)
                    }
                }
            case "unread":
                if let n = (m["count"] as? NSNumber)?.intValue { unreadCallback?(n) }
            case "close":
                vc.dismiss(animated: true)
            case "queued":
                // 망이 끊겨 못 보낸 문의·답장(요청 그대로) — 앱이 앞에 올 때 대신 보낸다
                if let id = m["id"] as? String, let path = m["path"] as? String, let body = m["body"] as? String, path.hasPrefix("/v1/ingest/") {
                    outbox.add(Pending(id: id, path: path, body: body, who: who))   // 쓴 사람 — 보낸 뒤 받은 대화 열쇠를 그 사람 자리에
                }
            case "dequeued":
                if let id = m["id"] as? String { outbox.remove(id) }
            case "pick-photos":
                // 클립 단추: 네이티브 고르기 → 고른 그림(JPEG base64)을 화면에. 고르지 않으면 빈 목록
                let id = m["id"] as? String ?? ""
                let max = (m["max"] as? NSNumber)?.intValue ?? Issuecat.maxPhotos
                vc.pickPhotos(max: max, multiple: true) { [weak vc] jpegs in
                    vc?.send(["type": "photos", "id": id, "jpegs": jpegs.map { $0.base64EncodedString() }])
                }
            case "open-url":
                // 창 아래 Issuecat 표시 등: 문의 창 안에서 넘어가지 않게 바깥 브라우저로
                if let s = m["url"] as? String, let u = URL(string: s), u.scheme == "https" || u.scheme == "http" { UIApplication.shared.open(u) }
            default:
                break
            }
        }

        // 두었다 보내기: 화면이 망 문제로 못 보낸 요청을 UserDefaults에 두고, 앱이 앞에 올 때(창이 닫혀 있으면) 오래된 것부터 보낸다.
        // 같은 신고·답장 번호라 화면이 먼저 보냈어도 서버는 한 번만 받는다. 다시 보내도 안 받는 것(4xx, 408·429 빼고)은 버린다.
        fileprivate struct Pending: Codable { let id: String; let path: String; let body: String; var who: String? = nil }
        fileprivate struct Outbox {
            let account: String
            private var key: String { Issuecat.Old.outboxPrefix + account }
            func all() -> [Pending] { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Pending].self, from: $0) } ?? [] }
            func save(_ l: [Pending]) {
                if l.isEmpty { UserDefaults.standard.removeObject(forKey: key) } else if let d = try? JSONEncoder().encode(l) { UserDefaults.standard.set(d, forKey: key) }
            }
            func add(_ p: Pending) { save(all().filter { $0.id != p.id } + [p]) }
            func remove(_ id: String) { save(all().filter { $0.id != id }) }
        }
        var outbox: Outbox { Outbox(account: installKey) }
        private var flushing = false

        func flushOutbox() {
            guard !flushing, screen == nil, !installKey.isEmpty, let p = outbox.all().first else { return }
            flushing = true
            var req = URLRequest(url: URL(string: p.path, relativeTo: baseURL)!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = Data(p.body.utf8)
            req.timeoutInterval = 30
            URLSession.shared.dataTask(with: req) { data, res, err in
                let code = (res as? HTTPURLResponse)?.statusCode ?? 0
                let failed = err != nil
                DispatchQueue.main.async {
                    let obj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                    self.flushing = false
                    if failed || code == 0 || code >= 500 || code == 408 || code == 429 { return } // 망·서버 사정: 다음에 앞에 올 때
                    self.outbox.remove(p.id)
                    if (200..<300).contains(code), p.path == "/v1/ingest/reports",
                       let sent = (try? JSONSerialization.jsonObject(with: Data(p.body.utf8))) as? [String: Any], let r = sent["reportId"] as? String,
                       let k = (obj?["threadKey"] as? String) ?? (sent["threadKey"] as? String) {
                        let owner = ThreadStore(account: p.who ?? self.who)
                        owner.add(SavedThread(reportId: r, threadKey: k))
                        if owner.account == self.who { self.attachPush(reportId: r, threadKey: k) }
                    }
                    self.flushOutbox()
                }
            }.resume()
        }

        func attachPush(reportId: String, threadKey: String) {
            guard let p = pushToken else { return }
            let id = reportId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? reportId
            post("/v1/ingest/threads/\(id)/push", ["installKey": installKey, "threadKey": threadKey, "provider": p.provider, "token": p.token]) { obj in
                guard let ready = obj?["ready"] as? Bool else { return }
                if !ready && !self.warnedNotReady {
                    self.warnedNotReady = true
                    print("[Issuecat] 푸시 열쇠가 아직 없어요(ready:false) — 토큰은 등록됐지만 답 푸시는 안 가요. 운영자가 「설정」 → 「알림」 탭 → 「앱 고객 푸시」 → 「앱 고객에게 푸시」에 \(p.provider == "fcm" ? "FCM 서비스 계정" : "APNs 키(.p8)")를 올리면 가요.")
                }
                self.pushReadyCallback?(ready)
            }
        }

        /// 닫혀 있을 때의 안 읽은 수: 저장한 열쇠로 묻는다. 앱이 앞에 있는 동안은 푸시가 없어도 새 답을 알아채게
        /// 15초에서 시작해 바뀐 게 없으면 두 배씩 2분까지 늘려 다시 묻는다(앞으로 올 때·창을 닫을 때·답이 오면 15초로). 뒤로 가면 멈춘다.
        private var pollTimer: Timer?
        private var pollGap: TimeInterval = 15
        private var lastTotal: Int?
        func refreshUnread(fromTimer: Bool = false) {
            if !fromTimer { pollGap = 15 }
            guard let cb = unreadCallback, !installKey.isEmpty, screen == nil else { stopPolling(); return }
            let saved = allThreads()
            if saved.isEmpty { stopPolling(); cb(0); return }
            let list = saved.prefix(50).map { ["reportId": $0.reportId, "threadKey": $0.threadKey] }
            post("/v1/ingest/threads/unread", ["installKey": installKey, "threads": list]) { obj in
                let n = (obj?["total"] as? NSNumber)?.intValue
                if let n = n { cb(n) }
                if let n = n, let was = self.lastTotal, n != was { self.pollGap = 15 } else if fromTimer { self.pollGap = min(self.pollGap * 2, 120) }
                if let n = n { self.lastTotal = n }
                self.schedulePoll()
            }
        }
        func stopPolling() {
            pollTimer?.invalidate()
            pollTimer = nil
        }
        private func schedulePoll() {
            stopPolling()
            guard unreadCallback != nil, screen == nil, UIApplication.shared.applicationState != .background else { return }
            pollTimer = Timer.scheduledTimer(withTimeInterval: pollGap, repeats: false) { _ in
                MainActor.assumeIsolated { Issuecat.state.refreshUnread(fromTimer: true) }
            }
        }

        private func post(_ path: String, _ body: [String: Any], done: @escaping @MainActor ([String: Any]?) -> Void) {
            var req = URLRequest(url: URL(string: path, relativeTo: baseURL)!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            let finish = SendBox(done)
            URLSession.shared.dataTask(with: req) { data, _, _ in
                DispatchQueue.main.async {
                    let obj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                    MainActor.assumeIsolated { finish.value(obj) }
                }
            }.resume()
        }

        static var warnedCamera = false

        static func topController() -> UIViewController? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let windows = (scenes.filter { $0.activationState == .foregroundActive } + scenes.filter { $0.activationState != .foregroundActive }).flatMap { $0.windows }
            var top = (windows.first(where: { $0.isKeyWindow }) ?? windows.first)?.rootViewController
            while let p = top?.presentedViewController { top = p }
            return top
        }

        /// 사람이 보고 있는 앱 화면(Sentry relevantViewControllers 순정): 띄운 창(경고 창·우리 문의 창·흔들기 시트 빼고) → 내비게이션·탭·나눔·쪽 넘김 화면의 보이는 칸
        static func contentController() -> UIViewController? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let windows = (scenes.filter { $0.activationState == .foregroundActive } + scenes.filter { $0.activationState != .foregroundActive }).flatMap { $0.windows }
            var vc = (windows.first(where: { $0.isKeyWindow }) ?? windows.first)?.rootViewController
            while let c = vc {
                if let p = c.presentedViewController, !(p is UIAlertController), !(p is ScreenController), !(p is ShakeSheet), !p.isBeingDismissed { vc = p; continue }
                if let n = c as? UINavigationController, let t = n.topViewController { vc = t; continue }
                if let t = c as? UITabBarController, let s = t.selectedViewController { vc = s; continue }
                if let s = c as? UISplitViewController, let l = s.viewControllers.last { vc = l; continue }
                if let g = c as? UIPageViewController, let f = g.viewControllers?.first { vc = f; continue }
                // SwiftUI NavigationStack·TabView는 맨 바깥 화면(UIHostingController) 안의 자식 내비게이션·탭 화면이다 — 그 안으로(Sentry relevantChild)
                if let inner = c.children.first(where: { $0 is UINavigationController || $0 is UITabBarController }) { vc = inner; continue }
                return c
            }
            return nil
        }

        /// 화면 타입 이름. 모듈까지 쓴 이름(String(reflecting:) — 「SwiftUI.UIHostingController<SwiftUI.ModifiedContent<MyApp.SettingsView, …>>」)에서
        /// 시스템 모듈(SwiftUI·UIKit 등)과 「_」로 시작하는 타입을 걷고 처음 나오는 앱 타입(SettingsView). UIKit 화면은 그 클래스 이름.
        /// 앱 타입이 없으면(UIHostingController<AnyView> 등) 이름을 붙이지 않는다 — 뜻 없는 이름보다 빈칸이 낫다.
        static func screenLabel(_ vc: UIViewController) -> String? {
            // private 타입의 「(unknown context at $1a2b).」는 걷는다 — 「MyApp.(unknown context at $1a2b).Foo」 → 「MyApp.Foo」
            let raw = String(reflecting: type(of: vc)).replacingOccurrences(of: #"\(unknown context at \$[0-9a-fA-F]+\)\."#, with: "", options: .regularExpression)
            let system: Set<String> = ["Swift", "SwiftUI", "SwiftUICore", "UIKit", "UIKitCore", "Foundation", "Combine", "Observation", "_Concurrency"]
            for token in raw.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }) {
                let parts = token.split(separator: ".").map(String.init)
                guard let name = parts.last, !name.isEmpty, !name.hasPrefix("_") else { continue }
                if parts.count > 1, system.contains(parts[0]) || parts[0].hasPrefix("_") { continue }
                if parts.count == 1, name.hasPrefix("UI") || name.hasPrefix("NS") { continue }   // 모듈 없이 온 시스템 클래스(Objective-C)
                return name
            }
            return nil
        }

        /// 타입 이름이 없는 화면(SwiftUI 안쪽 화면)은 화면 제목 — SwiftUI .navigationTitle("설정")이 여기로 온다
        static func screenTitle(_ vc: UIViewController) -> String? {
            let t = (vc.navigationItem.title ?? vc.title)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t?.isEmpty ?? true) ? nil : String(t!.prefix(200))
        }

        /// 지금 앱 화면 → JPEG base64(긴 변 1600px 안, 품질 0.7)
        static func snapshot(_ window: UIWindow?) -> String? {
            guard let w = window, w.bounds.width > 0 else { return nil }
            let scale = min(w.screen.scale, 1600 / max(w.bounds.width, w.bounds.height))
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            let img = UIGraphicsImageRenderer(bounds: w.bounds, format: format).image { _ in
                w.drawHierarchy(in: w.bounds, afterScreenUpdates: false)
            }
            return img.jpegData(compressionQuality: 0.7)?.base64EncodedString()
        }
    }

    /// 화면 전체 웹뷰. 색·글·배치는 웹 화면이 정한다 — 여기는 다리와 닫기뿐.
    /// 한 글에 붙는 그림 수 — Intercom 메신저 「up to 10 images or files at once」 등 공개 값(서버·화면과 같은 값)
    fileprivate static let maxPhotos = 10
    /// 「사진 찍기」를 메뉴에 넣어도 되나: 카메라가 있고 앱 Info.plist에 카메라 허락 글이 있을 때만(없으면 카메라에 닿는 순간 iOS가 앱을 닫는다 — Apple 문서 「Otherwise, the system terminates your app.」)
    @MainActor fileprivate static var cameraUsable: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil && UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    fileprivate final class ScreenController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler, WKUIDelegate, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let url: URL
        let shot: String?
        let origin: URL
        private var web: WKWebView!

        init(url: URL, shot: String?, origin: URL) {
            self.url = url; self.shot = shot; self.origin = origin
            super.init(nibName: nil, bundle: nil)
            // 아래에서 반쯤 올라오는 시트 — 손잡이를 위로 끌면 화면 전체(medium → large), 아래로 끌면 닫힌다(viewDidDisappear가 정리)
            modalPresentationStyle = .pageSheet
            if let sheet = sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.selectedDetentIdentifier = .medium
                sheet.prefersGrabberVisible = true
                // 크기는 손잡이로 — 대화 목록은 웹 안쪽 칸이 스크롤해서, 시트가 웹뷰의 세로 끌기를 가져가면 목록 대신 시트가 움직인다
                sheet.prefersScrollingExpandsWhenScrolledToEdge = false
                sheet.prefersEdgeAttachedInCompactHeight = true
            }
        }
        required init?(coder: NSCoder) { nil }

        override func loadView() {
            let conf = WKWebViewConfiguration()
            conf.websiteDataStore = .default()
            for name in [Issuecat.bridgeName, Issuecat.Old.bridgeName] { conf.userContentController.add(WeakHandler(self), name: name) }
            web = WKWebView(frame: .zero, configuration: conf)
            web.navigationDelegate = self
            web.uiDelegate = self   // iOS 18.4+: 화면의 파일 고르기도 아래 고르기로(runOpenPanel)
            web.isOpaque = false
            web.backgroundColor = .systemBackground
            // 안전 영역·키보드는 화면(viewport-fit=cover, env(safe-area-inset-*), visualViewport)이 맡는다
            web.scrollView.contentInsetAdjustmentBehavior = .never
            web.scrollView.bounces = false
            web.allowsBackForwardNavigationGestures = false
            if #available(iOS 16.4, *) { web.isInspectable = true }
            view = web
            Self.hideFormBar(web)
        }

        /// 키보드 위 「↑ ↓ 완료」 띠(웹뷰의 입력 보조 막대)를 이 웹뷰에서만 뺀다 — 앱 채팅 입력창처럼 키보드 바로 위에 입력창이 붙는다.
        /// 이 웹뷰의 글 받는 판 하나만 그 막대가 없는 하위 클래스로 바꾼다(앱의 다른 웹뷰는 그대로). 판 이름이 바뀐 iOS에서는 아무 일도 안 한다(막대가 그대로 보일 뿐).
        static func hideFormBar(_ web: WKWebView) {
            guard let content = web.scrollView.subviews.first(where: { NSStringFromClass(type(of: $0)).hasPrefix("WKContent") }) else { return }
            let base: AnyClass = type(of: content)
            let name = "IssuecatNoFormBar_" + NSStringFromClass(base)
            var cls: AnyClass? = NSClassFromString(name)
            if cls == nil, let made = objc_allocateClassPair(base, name, 0) {
                let none: @convention(block) (AnyObject) -> AnyObject? = { _ in nil }
                class_addMethod(made, #selector(getter: UIResponder.inputAccessoryView), imp_implementationWithBlock(none), "@@:")
                objc_registerClassPair(made)
                cls = made
            }
            if let c = cls { object_setClass(content, c) }
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            web.load(URLRequest(url: url))
            // 글을 쓰려고 키보드가 뜨면 화면 전체로(반 높이에서는 입력칸이 키보드에 묻힌다)
            // 셀렉터 관찰자는 이 화면 객체가 메모리에서 없어질 때 저절로 떨어진다(iOS 9+) — 따로 뗄 것 없음
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        }
        @objc private func keyboardWillShow() {
            guard let sheet = sheetPresentationController, sheet.selectedDetentIdentifier != .large else { return }
            sheet.animateChanges { sheet.selectedDetentIdentifier = .large }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if presentingViewController == nil || isBeingDismissed {
                for name in [Issuecat.bridgeName, Issuecat.Old.bridgeName] { web.configuration.userContentController.removeScriptMessageHandler(forName: name) }
                if Issuecat.state.screen === self { Issuecat.state.screen = nil; Issuecat.state.flushOutbox(); Issuecat.state.refreshUnread() }
            }
        }

        func send(_ m: [String: Any]) {
            guard let data = try? JSONSerialization.data(withJSONObject: m), let s = String(data: data, encoding: .utf8) else { return }
            loadViewIfNeeded()   // 막 띄운 창(아직 화면을 안 만든 때)에 보내도 죽지 않게
            guard let web else { return }
            web.evaluateJavaScript(Issuecat.receiveJS(s), completionHandler: nil)
        }

        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard [Issuecat.bridgeName, Issuecat.Old.bridgeName].contains(message.name), let m = message.body as? [String: Any],
                  m[Issuecat.messageMark] != nil || m[Issuecat.Old.messageMark] != nil else { return }
            Issuecat.state.handle(m, from: self)
        }

        // 우리 주소 밖으로 가는 고리(답 속 링크 등)와 새 창(target=_blank — 웹뷰가 새 창을 안 만들어 그냥 두면 아무 일도 없다)은 Safari로. 창은 그대로.
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let u = a.request.url else { return decisionHandler(.cancel) }
            let ours = u.scheme == "about" || u.scheme == "data" || (u.host == origin.host && u.port == origin.port)
            if ours && a.targetFrame != nil { return decisionHandler(.allow) }
            if a.targetFrame?.isMainFrame != false, ["http", "https", "mailto", "tel"].contains(u.scheme ?? "") { UIApplication.shared.open(u) }
            decisionHandler(.cancel)
        }

        // 망이 없거나 서버가 안 받으면: 흰 화면에 갇히지 않게 한 줄과 닫기·다시 시도
        func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { showOffline() }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) {
            if (e as NSError).code != NSURLErrorCancelled { showOffline() }
        }
        func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
            // 404(모르는 열쇠)는 화면이 한 줄 안내를 그린다. 5xx는 우리 안내로.
            if let h = r.response as? HTTPURLResponse, h.statusCode >= 500, r.isForMainFrame { decisionHandler(.cancel); showOffline(); return }
            decisionHandler(.allow)
        }
        func webViewWebContentProcessDidTerminate(_ w: WKWebView) { w.reload() }

        // MARK: 사진 고르기
        // 메뉴는 WebKit 자신의 파일 고르기 메뉴(WKFileUploadPanel.mm:757-778 · 957-980, BSD-2-Clause, WebKit/WebKit@2e84a82)를 본으로 —
        // 「사진 보관함」(PHPicker, selectionLimit은 여러 장이면 0 대신 남은 칸 수)·「사진 찍기」(카메라)·취소. 다른 점 하나: 카메라 줄은 Issuecat.cameraUsable일 때만
        // (조건식은 Deskwoot MediaPresenting.swift:25-40, MIT의 꼴). 「파일」 줄은 뺐다 — 문의 화면이 받는 것은 그림뿐이다.
        // 화면 → 다리(pick-photos)로 부르는 길은 공개 본보기가 없어 직접 짰다. iOS 18.4+에서 화면이 파일 입력을 직접 열어도(runOpenPanel) 같은 고르기를 쓴다.
        private var pickDone: (([Data]) -> Void)?

        func pickPhotos(max: Int, multiple: Bool, done: @escaping ([Data]) -> Void) {
            pickDone?([])   // 앞 물음은 빈 목록으로 끝낸다
            pickDone = done
            let limit = multiple ? Swift.max(1, Swift.min(max, Issuecat.maxPhotos)) : 1
            guard Issuecat.cameraUsable else { return showLibrary(limit) }
            let ko = Issuecat.korean
            let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
            sheet.addAction(UIAlertAction(title: ko ? "사진 보관함" : "Photo Library", style: .default) { [weak self] _ in self?.showLibrary(limit) })
            sheet.addAction(UIAlertAction(title: ko ? "사진 찍기" : "Take Photo", style: .default) { [weak self] _ in self?.showCamera() })
            sheet.addAction(UIAlertAction(title: ko ? "취소" : "Cancel", style: .cancel) { [weak self] _ in self?.finishPick([]) })
            if let pop = sheet.popoverPresentationController {
                pop.sourceView = view
                pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
            }
            present(sheet, animated: true)
        }

        private func finishPick(_ list: [Data]) {
            let d = pickDone
            pickDone = nil
            d?(list)
        }

        private func showLibrary(_ limit: Int) {
            var conf = PHPickerConfiguration()
            conf.filter = .images
            conf.selectionLimit = limit
            if #available(iOS 15, *) { conf.selection = .ordered }
            let picker = PHPickerViewController(configuration: conf)
            picker.delegate = self
            present(picker, animated: true)
        }

        private func showCamera() {
            let cam = UIImagePickerController()
            cam.sourceType = .camera
            cam.mediaTypes = ["public.image"]
            cam.delegate = self
            present(cam, animated: true)
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            let providers = results.map { SendBox($0.itemProvider) }
            if providers.isEmpty { return finishPick([]) }
            // 고른 차례대로: 장마다 UIImage로 읽어 JPEG(긴 변 1600, 화면이 다시 줄인다). 못 읽은 장은 빠진다.
            let box = Collected(count: providers.count)
            let group = DispatchGroup()
            for (i, p) in providers.enumerated() {
                guard p.value.canLoadObject(ofClass: UIImage.self) else { continue }
                group.enter()
                p.value.loadObject(ofClass: UIImage.self) { obj, _ in
                    box.set(i, (obj as? UIImage).flatMap(Issuecat.jpeg))
                    group.leave()
                }
            }
            group.notify(queue: .main) { [weak self] in
                MainActor.assumeIsolated { self?.finishPick(box.list()) }
            }
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            picker.dismiss(animated: true)
            finishPick([(info[.originalImage] as? UIImage).flatMap(Issuecat.jpeg)].compactMap { $0 })
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
            finishPick([])
        }

        // iOS 18.4+: 화면이 파일 입력을 직접 열 때(앞 판 서버 등) 웹뷰 기본 메뉴 대신 위 고르기 — 고른 그림을 임시 파일로 넘긴다
        @available(iOS 18.4, *)
        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
            pickPhotos(max: Issuecat.maxPhotos, multiple: parameters.allowsMultipleSelection) { list in
                if list.isEmpty { return completionHandler(nil) }
                let dir = FileManager.default.temporaryDirectory
                let urls = list.compactMap { d -> URL? in
                    let u = dir.appendingPathComponent("issuecat-\(UUID().uuidString).jpg")
                    return (try? d.write(to: u)) != nil ? u : nil
                }
                completionHandler(urls)
            }
        }

        private func showOffline() {
            let ko = (Locale.preferredLanguages.first ?? "").hasPrefix("ko")
            let msg = ko ? "연결할 수 없어요. 인터넷 연결을 확인하고 다시 열어 주세요." : "Can't connect. Check your connection and try again."
            let html = """
            <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="color-scheme" content="light dark">
            <body style="margin:0;height:100vh;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:14px;padding:24px;box-sizing:border-box;font:15px -apple-system,sans-serif;text-align:center">
            <p style="margin:0;line-height:1.6">\(msg)</p>
            <div style="display:flex;gap:10px"><button onclick="location.replace('\(url.absoluteString)')" style="font:inherit;height:44px;padding:0 20px;border-radius:22px">\(ko ? "다시 시도" : "Retry")</button>
            <button onclick="webkit.messageHandlers.\(Issuecat.bridgeName).postMessage({\(Issuecat.messageMark):1,type:'close'})" style="font:inherit;height:44px;padding:0 20px;border-radius:22px">\(ko ? "닫기" : "Close")</button></div></body>
            """
            web.loadHTMLString(html, baseURL: URL(string: "about:blank"))
            Issuecat.state.handle([Issuecat.messageMark: 1, "type": "error", "code": "load_failed"], from: self)
        }
    }

    /// 화면 말이 한국어인가(고르기 메뉴 글): 앱이 준 locale, 없으면 앱이 지금 쓰는 말
    @MainActor fileprivate static var korean: Bool {
        (state.locale ?? Bundle.main.preferredLocalizations.first(where: { $0 != "Base" }) ?? Bundle.main.developmentLocalization ?? "").hasPrefix("ko")
    }

    /// 고른 그림 → JPEG(긴 변 1600 안, 품질 0.8 — 화면이 같은 규칙으로 다시 줄인다). 투명한 곳은 흰 바탕
    fileprivate static func jpeg(_ img: UIImage) -> Data? {
        let long = Swift.max(img.size.width, img.size.height)
        guard long > 0 else { return nil }
        let k = Swift.min(1, 1600 / long)
        let size = CGSize(width: Swift.max(1, (img.size.width * k).rounded()), height: Swift.max(1, (img.size.height * k).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let out = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        return out.jpegData(compressionQuality: 0.8)
    }

    /// 여러 스레드에서 오는 고른 그림을 차례 자리에 모은다
    fileprivate final class Collected: @unchecked Sendable {
        private var items: [Data?]
        private let lock = NSLock()
        init(count: Int) { items = Array(repeating: nil, count: count) }
        func set(_ i: Int, _ d: Data?) { lock.lock(); items[i] = d; lock.unlock() }
        func list() -> [Data] { lock.lock(); defer { lock.unlock() }; return items.compactMap { $0 } }
    }

    /// WKUserContentController가 화면을 붙잡지 않게
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ t: WKScriptMessageHandler) { target = t }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.userContentController(c, didReceive: m) }
    }
}

// MARK: 흔들어 신고 — UIWindow의 motionEnded를 한 번 바꿔 끼워(react-native-shake·Instabug·Sentry와 같은 길) 시스템 흔들기를 받는다.
// 원래 motionEnded(앱·다른 라이브러리 것)는 늘 먼저 그대로 부른다. shake: false거나 앱 쓰는 사람이 스위치를 껐으면 받기만 하고 아무것도 안 띄운다.
// 흔들면 바로 신고 창이 아니라 아래 시트(ShakeSheet)부터 — 스레드(Threads) 앱의 「Report a technical problem」 시트 방식.

extension Issuecat {
    /// 흔들기 한 번. 기기에서는 가속도 판정(ShakeMeter)이 부르고, 가속도계가 없으면(시뮬레이터) 시스템 흔들기(motionShake)가 부른다.
    /// 시스템 흔들기는 손쉬운 사용 「흔들어서 실행 취소」를 끄면 오지 않고 글을 쓰는 중에는 입력칸이 먼저 가져가서,
    /// 가속도계가 있는 기기에서는 그것을 기다리지 않는다 — 안드로이드 판·Sentry 안드로이드(SentryShakeDetector)와 같은 길.
    @MainActor fileprivate static func shook(fromSystem: Bool) {
        if fromSystem, ShakeMeter.available { return }                      // 기기: 가속도 판정이 이미 맡는다(같은 흔들기를 두 번 세지 않게)
        guard state.shake, shakeToReport, !state.installKey.isEmpty, state.screen == nil, state.sheet == nil else { return }
        let now = Date()
        guard now.timeIntervalSince(state.lastShake) >= 1 else { return }   // 1초에 한 번
        state.lastShake = now
        guard let top = State.topController() else { return }
        // 신고에 실을 그림은 흔든 순간의 앱 화면 — 시트가 덮기 전에 찍어 둔다
        let shot = state.capture ? State.snapshot(top.view.window) : nil
        // 글을 쓰는 중이고 iOS가 「실행 취소」 창을 띄울 수 있으면(앱이 흔들어 고치기를 켜 두고, 손쉬운 사용에서 안 껐을 때) 그 창이 뜨는지 보고 띄운다.
        // 그 창은 흔들기가 끝날 때 뜨고 가속도 판정은 흔드는 중에 나므로, 흔들림이 멎을 때까지 기다린 뒤에 본다.
        guard state.keyboardUp, UIAccessibility.isShakeToUndoEnabled, UIApplication.shared.applicationSupportsShakeToEdit else {
            if state.keyboardUp { State.topController()?.view.window?.endEditing(true) }   // 키보드를 내리고(쓰던 글은 그대로) 시트
            return present(shot)
        }
        afterShakeSettles(waited: 0) {
            guard state.shake, shakeToReport, state.screen == nil, state.sheet == nil,
                  UIApplication.shared.applicationState == .active, !alertShowing() else { return }
            State.topController()?.view.window?.endEditing(true)
            present(shot)
        }
    }

    /// 흔들림이 0.3초 멎은 뒤 0.4초 더 기다려(실행 취소 창이 뜰 틈) 부른다. 3초 넘게 흔들어도 그때 부른다.
    @MainActor private static func afterShakeSettles(waited: Double, _ then: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            MainActor.assumeIsolated {
                if ShakeMeter.quietFor() < 0.3, waited < 3 { return afterShakeSettles(waited: waited + 0.2, then) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated { then() } }
            }
        }
    }

    /// 앞에 있는 장면의 어느 창에든 경고 창(실행 취소 창 등)이 떠 있나
    @MainActor private static func alertShowing() -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.filter { $0.activationState == .foregroundActive }
        for w in scenes.flatMap({ $0.windows }) {
            var vc = w.rootViewController
            while let c = vc { if c is UIAlertController { return true }; vc = c.presentedViewController }
        }
        return false
    }

    @MainActor private static func present(_ shot: String?) {
        guard let top = State.topController() else { return }
        let sheet = ShakeSheet(shot: shot)
        state.sheet = sheet
        top.present(sheet, animated: true)
    }

    /// 앱 색(#rgb·#rrggbb) → UIColor. 어두운 색이 따로 있으면 화면 밝기에 따라 바뀌는 색
    @MainActor fileprivate static func accentColor() -> UIColor? {
        func parse(_ s: String?) -> UIColor? {
            guard var h = s?.trimmingCharacters(in: .whitespaces), h.hasPrefix("#") else { return nil }
            h.removeFirst()
            if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
            guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
            return UIColor(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
        }
        let light = parse(state.accent), dark = parse(state.accentDark)
        guard let any = light ?? dark else { return nil }
        guard let d = dark else { return any }
        return UIColor { $0.userInterfaceStyle == .dark ? d : (light ?? d) }
    }

    /// 흔들면 뜨는 아래 시트: 제목·짧은 설명·「문제 신고하기」(눌러야 신고 창)·「흔들어서 문제 신고」 스위치(끄면 이 기기에 저장)·끌 때 다른 길 한 줄.
    /// 꼴은 스레드(Threads) 앱의 흔들기 시트, 그리기는 iOS 기본 시트(UISheetPresentationController — 손잡이·아래로 쓸어 닫기·어두운 화면을 시스템이 맡음).
    fileprivate final class ShakeSheet: UIViewController {
        let shot: String?
        private let hint = UILabel()
        private let stack = UIStackView()

        init(shot: String?) {
            self.shot = shot
            super.init(nibName: nil, bundle: nil)
            modalPresentationStyle = .pageSheet
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .systemBackground
            let ko = Issuecat.korean

            let title = UILabel()
            title.text = ko ? "앱에 문제가 있나요?" : "Something not working?"
            title.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
            title.adjustsFontForContentSizeCategory = true
            title.numberOfLines = 0
            title.textAlignment = .center

            let body = UILabel()
            body.text = ko ? "지금 화면과 함께 알려 주시면 확인해서 고칠게요." : "Tell us with a picture of this screen and we'll look into it."
            body.font = .preferredFont(forTextStyle: .subheadline)
            body.adjustsFontForContentSizeCategory = true
            body.textColor = .secondaryLabel
            body.numberOfLines = 0
            body.textAlignment = .center

            var conf = UIButton.Configuration.filled()
            conf.title = ko ? "문제 신고하기" : "Report a problem"
            conf.cornerStyle = .large
            conf.buttonSize = .large
            if let c = Issuecat.accentColor() { conf.baseBackgroundColor = c }
            let report = UIButton(configuration: conf, primaryAction: UIAction { [weak self] _ in self?.go("report") })
            report.accessibilityIdentifier = "issuecat-shake-report"
            report.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true

            // 스레드 시트의 「악용·스팸 신고는 여기 아님」 줄 자리: 이 창은 문제 신고, 궁금한 점·요청은 문의하기(Issuecat은 두 갈래를 나눈다)
            var askConf = UIButton.Configuration.plain()
            askConf.title = ko ? "궁금한 점이나 요청은 문의하기로 ›" : "Questions or requests? Contact us ›"
            askConf.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
                var a = a
                a.font = UIFont.preferredFont(forTextStyle: .footnote)
                return a
            }
            askConf.baseForegroundColor = .secondaryLabel
            let ask = UIButton(configuration: askConf, primaryAction: UIAction { [weak self] _ in self?.go("inquiry") })
            ask.accessibilityIdentifier = "issuecat-shake-inquiry"

            let label = UILabel()
            label.text = ko ? "흔들어서 문제 신고" : "Shake phone to report a problem"
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            let toggle = UISwitch()
            toggle.isOn = Issuecat.shakeToReport
            toggle.accessibilityLabel = label.text
            toggle.accessibilityIdentifier = "issuecat-shake-toggle"
            if let c = Issuecat.accentColor() { toggle.onTintColor = c }
            toggle.addAction(UIAction { [weak self, weak toggle] _ in self?.toggled(toggle?.isOn ?? true) }, for: .valueChanged)
            let row = UIStackView(arrangedSubviews: [label, toggle])
            row.alignment = .center
            row.spacing = 12

            hint.text = Issuecat.state.shakeOffHint ?? (ko ? "이제 흔들어도 이 창이 뜨지 않아요. 문제는 앱의 문의하기에서도 신고할 수 있어요." : "Shaking won't open this anymore. You can still report a problem from the app's contact menu.")
            hint.font = .preferredFont(forTextStyle: .footnote)
            hint.adjustsFontForContentSizeCategory = true
            hint.textColor = .secondaryLabel
            hint.numberOfLines = 0
            hint.isHidden = toggle.isOn
            hint.accessibilityIdentifier = "issuecat-shake-hint"

            let line = UIView()
            line.backgroundColor = .separator
            line.heightAnchor.constraint(equalToConstant: 1 / max(1, UIScreen.main.scale)).isActive = true

            for v in [title, body, report, ask, line, row, hint] { stack.addArrangedSubview(v) }
            stack.axis = .vertical
            stack.spacing = 12
            stack.setCustomSpacing(6, after: title)
            stack.setCustomSpacing(20, after: body)
            stack.setCustomSpacing(4, after: report)
            stack.setCustomSpacing(12, after: ask)
            stack.setCustomSpacing(14, after: line)
            stack.setCustomSpacing(6, after: row)
            stack.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(stack)
            let g = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 32),
                stack.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -24),
            ])

            if let sheet = sheetPresentationController {
                sheet.prefersGrabberVisible = true
                if #available(iOS 16.0, *) {
                    // 내용 높이만큼(글자 크기·끌 때 한 줄이 바뀌면 다시 잰다)
                    sheet.detents = [.custom(identifier: .init("issuecat.shake")) { [weak self] ctx in
                        guard let self else { return nil }
                        return min(ctx.maximumDetentValue, self.fittingHeight())
                    }]
                } else {
                    sheet.detents = [.medium()]
                }
            }
            // 아이패드(넓은 화면)는 가운데 뜨는 시트라 높이 단계가 안 먹는다 — 내용 크기를 알린다
            preferredContentSize = CGSize(width: 440, height: fittingHeight(width: 440 - 48) + 20)
        }

        /// 시트 높이: 위 여백 + 내용 + 아래 여백(안전 영역은 시스템이 더한다)
        private func fittingHeight(width given: CGFloat? = nil) -> CGFloat {
            let width = given ?? max(200, view.bounds.width - 48)
            let h = stack.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            return 32 + h + 20
        }

        private func toggled(_ on: Bool) {
            Issuecat.shakeToReport = on
            UIView.animate(withDuration: 0.2) { self.hint.isHidden = on; self.stack.layoutIfNeeded() }
            if #available(iOS 16.0, *), let sheet = sheetPresentationController {
                sheet.animateChanges { sheet.invalidateDetents() }
            }
        }

        /// 「문제 신고하기」→ 신고 갈래, 「문의하기로」→ 문의 갈래. 시트가 다 내려간 뒤 흔든 순간의 그림을 싣고 연다
        private var leaving = false
        private func go(_ kind: String) {
            // 빠르게 두 번 눌러도 신고 창은 한 번만 연다(두 번째 열기가 아직 준비 전인 창에 말을 보내 앱이 죽었다 — 12/03 시뮬레이터)
            guard !leaving else { return }
            leaving = true
            let shot = self.shot
            dismiss(animated: true) {
                MainActor.assumeIsolated { Issuecat.state.open(thread: nil, kind: kind, shot: shot) }
            }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if Issuecat.state.sheet === self { Issuecat.state.sheet = nil }
        }
    }
}

/// 기기에서 흔들기를 가속도로 판정한다 — 시스템 흔들기(motionShake)는 살짝 흔들어도 오고,
/// 「흔들어서 실행 취소」를 끄거나 글을 쓰는 중이면 아예 안 와서, 가속도가 정말 흔든 꼴이면 그것만으로 시트를 띄운다.
/// 판정은 Square Seismic ShakeDetector(Apache-2.0, square/seismic 1.0.3 library/src/main/java/com/squareup/seismic/ShakeDetector.java:21-226) 그대로 —
/// sentry-java SentryShakeDetector(MIT)와 이 파일의 Kotlin 판도 같은 값: 0.25~0.5초 동안 표본의 3/4 이상이 13 m/s²(중력 포함, Seismic MEDIUM)를 넘어야.
/// 고친 곳: CoreMotion 가속도(g 단위 → m/s²), 초당 50번, 앱이 앞에 있고 흔들어 신고가 켜졌을 때만. 가속도에는 권한이 필요 없다.
/// 가속도계가 없으면(시뮬레이터) 시스템 흔들기만 본다 — Device › Shake 시험이 그대로 된다.
extension Issuecat {
    @MainActor fileprivate enum ShakeMeter {
        static let motion = CMMotionManager()
        private static var samples: [(t: TimeInterval, on: Bool)] = []
        private static var accelerating = 0
        /// 마지막으로 기준을 넘은 표본의 시각(가속도 시계, 부팅 뒤 초)
        private static var lastLoud: TimeInterval = 0
        private static var lastSample: TimeInterval = 0
        private static let threshold = 13.0, window = 0.5, minSamples = 4

        /// 지금 받아야 하나에 맞춰 켜고 끈다(configure·스위치·앞으로 올 때)
        static func sync() {
            guard motion.isAccelerometerAvailable else { return }
            let want = Issuecat.state.shake && Issuecat.shakeToReport && !Issuecat.state.installKey.isEmpty && UIApplication.shared.applicationState != .background
            if !want { return stop() }
            guard !motion.isAccelerometerActive else { return }
            motion.accelerometerUpdateInterval = 1.0 / 50
            motion.startAccelerometerUpdates(to: .main) { data, _ in
                guard let d = data else { return }
                let t = d.timestamp, a = d.acceleration
                MainActor.assumeIsolated { add(t, (a.x * a.x + a.y * a.y + a.z * a.z) * 9.80665 * 9.80665) }
            }
        }

        static func stop() {
            if motion.isAccelerometerActive { motion.stopAccelerometerUpdates() }
            samples.removeAll()
            accelerating = 0
        }

        private static func add(_ t: TimeInterval, _ magnitude2: Double) {
            let on = magnitude2 > threshold * threshold
            lastSample = t
            if on { lastLoud = t }
            samples.append((t, on))
            if on { accelerating += 1 }
            // 0.5초보다 오래된 표본은 버리되 4개는 남긴다
            while samples.count > minSamples, t - samples[0].t > window { if samples.removeFirst().on { accelerating -= 1 } }
            let n = samples.count
            guard n >= minSamples, t - samples[0].t >= window / 2, accelerating >= (n >> 1) + (n >> 2) else { return }
            samples.removeAll()
            accelerating = 0
            Issuecat.shook(fromSystem: false)
        }

        /// 흔들림이 멎은 지 몇 초(가속도를 안 받고 있으면 아주 큰 값)
        static func quietFor() -> TimeInterval { motion.isAccelerometerActive ? lastSample - lastLoud : .infinity }

        /// 가속도계가 있나(시뮬레이터는 없음 — 그때는 시스템 흔들기로 뜬다)
        static var available: Bool { motion.isAccelerometerAvailable }
    }
}

// UIWindow.motionEnded 바꿔 끼우기 — sentry-cocoa 9.36.0 SentryShakeDetector(MIT, getsentry/sentry-cocoa)를 옮겨 고침.
// 원래 구현은 꼭 원래 이름(motionEnded:withEvent:)으로 부른다: UIResponder 기본 구현은 받은 이름을 그대로 다음 응답자(UIApplication)에게
// 넘기므로, 바꾼 이름으로 부르면 앱이 그 이름을 몰라 죽는다(12/03 iOS 26.5 시뮬레이터에서 흔들자 doesNotRecognizeSelector로 죽음).
@MainActor private enum ShakeHook {
    static var installed = false
    nonisolated(unsafe) static var original: IMP?
    static func install() {
        guard !installed else { return }
        let cls: AnyClass = UIWindow.self
        let selector = #selector(UIResponder.motionEnded(_:with:))
        guard let inherited = class_getInstanceMethod(cls, selector) else { return }
        // UIWindow가 물려받기만 했으면 UIWindow에 먼저 더해, UIResponder 전체가 아니라 UIWindow 것만 바꾼다
        class_addMethod(cls, selector, method_getImplementation(inherited), method_getTypeEncoding(inherited))
        guard let own = class_getInstanceMethod(cls, selector) else { return }
        let block: @convention(block) (UIWindow, UIEvent.EventSubtype, UIEvent?) -> Void = { window, motion, event in
            if let original = ShakeHook.original {
                typealias MotionEnded = @convention(c) (AnyObject, Selector, UIEvent.EventSubtype, UIEvent?) -> Void
                unsafeBitCast(original, to: MotionEnded.self)(window, selector, motion, event)
            }
            if motion == .motionShake { MainActor.assumeIsolated { Issuecat.shook(fromSystem: true) } }
        }
        original = method_setImplementation(own, imp_implementationWithBlock(block))
        installed = true
    }
}

// MARK: 옛 코드 호환 — 앞 판(옛 이름 Cuelen·문제콕) 앱 코드·파일과 섞여도 돌게 하는 이름을 여기 모읍니다.

/// 앞 판 서버가 보낸 답 푸시의 표시 칸 이름 — 그 칸으로 온 푸시도 받는다
fileprivate let oldPushMark = "munjaekok"

/// SwiftUI 화면에 한 줄로 「앱 화면」 이름을 답니다 — 이 화면이 보일 때 Issuecat.setScreen(name)(Datadog .trackRUMView(name:)과 같은 꼴).
///   SettingsView().issuecatScreen("/settings")
/// SwiftUI 화면은 타입 이름이 밖에서 안 보여 SDK가 저절로 잡는 것은 화면 제목(.navigationTitle)까지입니다.
public extension View {
    func issuecatScreen(_ name: String) -> some View {
        onAppear { Issuecat.setScreen(name) }
            // 이 화면을 떠나 이름 없는 화면으로 돌아가면 다시 저절로 잡는다(다음 화면이 이미 제 이름을 달았으면 그대로)
            .onDisappear { Issuecat.clearScreen(ifStill: name) }
    }
}

/// 옛 이름(Cuelen) — 이미 붙은 앱의 Cuelen.… 코드가 그대로 돈다
public typealias Cuelen = Issuecat

extension Issuecat {
    /// 옛 이름들. 저장 자리 이름은 앞 판이 쓰던 값 그대로입니다 — 바꾸면 저장한 대화 열쇠·못 보낸 문의·로그인 상태를 잃어요.
    fileprivate enum Old {
        /// 앞 판 이용 기록 파일이 듣는 로그인 알림 — 새 이름과 같이 보낸다
        static let userNotification = Notification.Name("net.hiniki.cuelen.user")
        /// 앞 판 문의 화면이 찾던 다리 이름·메시지 칸·받는 곳 — 다리는 둘 다 걸고, 메시지는 어느 칸이든 받는다
        static let bridgeName = "CuelenBridge"
        static let messageMark = "cuelen"
        static let screenObject = "Cuelen"
        /// 저장 자리(UserDefaults·Keychain). userKey·testKey는 이용 기록 파일과 나누는 자리
        static let userKey = "cuelen.user"
        static let testKey = "cuelen.test"
        static let threadsService = "cuelen.threads"
        static let threadsMovedPrefix = "cuelen.threads.moved."
        static let outboxPrefix = "cuelen.outbox."
    }
}
