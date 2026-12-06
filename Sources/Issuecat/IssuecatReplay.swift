#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
#if canImport(SwiftUI)
import SwiftUI
#endif

/// Issuecat 앱 화면 녹화 — 화면이 바뀌면 1초에 한 장까지 화면 그림(JPEG)을 찍어 5초마다 보냅니다. 파일 하나를 앱에 넣습니다.
/// iPhone·iPad(UIKit·SwiftUI)와 맥(AppKit·SwiftUI) 둘 다 이 파일 하나로 됩니다 — 맥은 앞에 있는 창의 내용(contentView)을 찍고, 손가락 대신 마우스 누름을 적습니다.
/// 행동 보내기(IssuecatUsage.swift)와 같이 넣으면 IssuecatUsage.configure 한 번으로 녹화도 저절로 시작합니다(같은 방문 번호 — 운영 화면에서 한 방문의 녹화와 한 일이 같이 보입니다).
/// 켜고 끄기·양·가림은 운영 화면 설정(기록 수집 › 「녹화 양」·「화면 가림」)을 앱이 켤 때 받아 따릅니다 — 앱 새 판·심사 없이 바꿉니다(PostHog 모바일 원격 설정과 같은 방식).
///   녹화 양: 모든 방문 · 일부만(비율) · 오류가 난 방문만(문제가 난 순간 30초 앞부터) · 끄기. 「이 화면은 녹화하지 않기」는 화면 이름(screen에 준 이름)으로 맞춥니다.
///   화면 가림: 보통은 비밀번호 칸(iOS isSecureTextEntry, 맥 NSSecureTextField)·비밀번호/카드번호/일회용 코드 칸(textContentType·contentType)·hide(_:)로 준 뷰·
///   SwiftUI .issuecatHide()·「가릴 곳 더하기」에 적은 accessibilityIdentifier를 검게 칠합니다. 엄격이면 글자 칸(UILabel·UITextView·UITextField·SwiftUI Text)을 모두 칠합니다
///   (Sentry 모바일 리플레이 기본값과 같은 목록). 앱 안 웹 화면(WKWebView·SFSafariViewController)은 세기와 상관없이 통째로 칠합니다 — 보여도 되면 maskWebViews = false 또는 show(webView).
///   칠한 곳의 글자는 기기 밖으로 나가지 않습니다.
/// 받는 곳: https://issuecat.com/sdk/IssuecatReplay.swift 옛 이름 MunjaekokReplay: 앞 판 파일을 이 파일로 바꿔 넣으면 앱의 MunjaekokReplay 코드는 고치지 않아도 그대로 돕니다(맨 아래 별칭). 두 파일을 같이 두지는 않습니다.
/// 화면 일은 화면 스레드(@MainActor)에서, 쌓기·보내기는 queue에서만 합니다(Swift 6: @unchecked Sendable).
@objc(IssuecatReplay)
public final class IssuecatReplay: NSObject, @unchecked Sendable {
    public static let shared = IssuecatReplay()
    /// 이 파일의 판 — 설정을 받을 때 서버에 알립니다(패키지는 패키지 판으로 찍습니다)
    public static let sdkVersion = "1.5.2"

    /// 찍는 간격(초). 화면이 안 바뀌면 그 장은 안 보냅니다.
    public var interval: TimeInterval = 1
    /// JPEG 화질(0~1). 낮을수록 작습니다.
    public var quality: CGFloat = 0.3
    /// 앱 안 웹 화면(WKWebView·SFSafariViewController, 맥 WKWebView·WebView)을 통째로 칠합니다(기본 true). 웹뷰 안 글을 녹화에 보여도 되는 앱만 false로 — 하나만 풀려면 show(webView).
    public var maskWebViews: Bool {
        get { mainMaskWeb }
        set { DispatchQueue.main.async { self.mainMaskWeb = newValue } }
    }

    private let queue = DispatchQueue(label: "issuecat.replay")
    private var endpoint: URL?
    private var configURL: URL?
    private var configKey = ""
    private var app = ""
    private var userAgent = ""
    private var visit: @Sendable () -> (device: String, session: String) = { ("", "") }
    private var timer: Timer?
    private var flushTimer: Timer?
    private var pending: [[String: Any]] = []
    private var hold: [[String: Any]] = []                  // 아직 안 보내고 쥔 장(설정을 받기 전·「오류가 난 방문만」의 문제 전) — 마지막 30초 + 그 앞 마지막 한 장
    private var seq = 0
    private var stopped = false
    private var userStopped = false                         // 앱이 stop()을 불렀다 — 설정이 와도 다시 켜지 않습니다
    private var started = false
    private var lastJpeg = Data()
    private var lastSize = CGSize.zero
    private var visitId = ""                                // 쌓인 장의 방문 번호(로그아웃으로 바뀌면 앞 장은 앞 방문으로)
    private var fullVisit = ""                              // 녹화 상한(402)을 받은 방문 — 그 방문 동안은 안 보냅니다
    private var troubled = false                            // 「오류가 난 방문만」: 이 방문에서 문제가 났다(그 뒤로는 바로 보냅니다)
    private var config = Remote.unknown                     // queue에서만
    private var configRetry = 30.0

    // 화면 스레드 쪽 값(capture가 읽습니다)
    private var screenName = ""
    private var mainCfg = Remote.unknown
    private var mainSkipVisit = false                       // 「일부만」에서 빠진 방문 — 찍지 않습니다
    private var mainMaskWeb = true
    private var wasOffPage = false
    #if canImport(UIKit)
    private let hidden = NSHashTable<UIView>.weakObjects()
    private let shown = NSHashTable<UIView>.weakObjects()
    private var touches: TouchWatcher?
    #elseif canImport(AppKit)
    private let hidden = NSHashTable<NSView>.weakObjects()
    private let shown = NSHashTable<NSView>.weakObjects()
    private var clicks: Any?                                // 마우스 누름을 보는 앱 안 감시(NSEvent 로컬 모니터)
    #endif

    /// 운영 화면 설정 한 벌(/v1/ingest/t/<설치키>/config)
    private struct Remote {
        var known: Bool; var on: Bool; var mode: String; var rate: Double; var pages: [String]; var strict: Bool; var hide: Set<String>; var show: Set<String>
        static let unknown = Remote(known: false, on: true, mode: "all", rate: 100, pages: [], strict: false, hide: [], show: [])
        /// 설정 길이 없는 옛 서버: 지금까지처럼 모든 방문
        static let legacy = Remote(known: true, on: true, mode: "all", rate: 100, pages: [], strict: false, hide: [], show: [])
        init(known: Bool, on: Bool, mode: String, rate: Double, pages: [String], strict: Bool, hide: Set<String>, show: Set<String>) {
            self.known = known; self.on = on; self.mode = mode; self.rate = rate; self.pages = pages; self.strict = strict; self.hide = hide; self.show = show
        }
        init?(json: Any?) {
            guard let o = json as? [String: Any], let r = o["replay"] as? [String: Any] else { return nil }
            let m = o["mask"] as? [String: Any] ?? [:]
            known = true
            on = r["on"] as? Bool ?? true
            mode = r["mode"] as? String ?? "all"
            rate = (r["rate"] as? NSNumber)?.doubleValue ?? 100
            pages = (r["pages"] as? [String] ?? []).map(IssuecatReplay.screenKey)
            strict = m["level"] as? String == "strict"
            hide = Set(m["hide"] as? [String] ?? [])
            show = Set(m["show"] as? [String] ?? [])
        }
    }

    /// 앱이 켜질 때 한 번(행동 보내기와 같은 이름표). visit에는 `{ IssuecatUsage.shared.ids }`를 줍니다.
    /// IssuecatUsage.swift를 같이 넣었으면 IssuecatUsage.configure가 이것을 저절로 부릅니다 — 따로 불러도 한 번만 시작합니다.
    /// visit은 녹화 줄(화면 스레드가 아님)에서 불립니다 — 그래서 @Sendable: Swift 6 모드 앱의 @MainActor 안에서 써도 화면 스레드 것으로 굳지 않습니다
    /// (굳으면 다른 줄에서 부를 때 dispatch_assert_queue로 앱이 죽습니다). 화면 상태(뷰·@MainActor 값)는 여기서 읽지 않습니다.
    public func start(origin: String, installKey: String, app: String, userAgent: String,
               visit: @escaping @Sendable () -> (device: String, session: String)) {
        _ = IssuecatReplay.listen
        let base = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        queue.async {
            self.endpoint = URL(string: "\(base)/v1/ingest/t/\(installKey)/r")
            var parts = URLComponents(string: "\(base)/v1/ingest/t/\(installKey)/config")
            parts?.queryItems = [.init(name: "app", value: app), .init(name: "v", value: IssuecatReplay.sdkVersion)]
            self.configURL = parts?.url
            self.configKey = "issuecat.replay.config.\(installKey)"
            self.app = app
            self.userAgent = userAgent
            self.visit = visit
            self.userStopped = false
            let first = !self.started
            self.started = true
            // 지난 실행에 받은 설정을 먼저 씁니다(받기 전에도 끄기·가림을 따르게). 없으면 받을 때까지 찍은 장을 쥐고만 있습니다
            if first, let saved = UserDefaults.standard.data(forKey: self.configKey), let r = Remote(json: try? JSONSerialization.jsonObject(with: saved)) { self.apply(r) }
            self.fetchConfig()
            DispatchQueue.main.async {
                self.timer?.invalidate()
                self.flushTimer?.invalidate()
                self.timer = Timer.scheduledTimer(withTimeInterval: self.interval, repeats: true) { _ in MainActor.assumeIsolated { self.capture() } }
                self.flushTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in self.flush() }
            }
        }
    }

    /// IssuecatUsage.configure가 부르는 길(같은 앱에 이 파일이 있을 때만 — Objective-C 이름으로 찾습니다). info: origin·installKey·app·userAgent·visit(블록)
    @objc public static func issuecatAutoStart(_ info: NSDictionary) {
        guard let origin = info["origin"] as? String, let key = info["installKey"] as? String, let app = info["app"] as? String else { return }
        let ua = info["userAgent"] as? String ?? ""
        var visit: @Sendable () -> (device: String, session: String) = { ("", "") }
        if let obj = info["visit"] {
            let block = MkSendBox(unsafeBitCast(obj as AnyObject, to: (@convention(block) () -> NSArray).self))
            visit = { let a = block.value(); return ((a.firstObject as? String) ?? "", (a.count > 1 ? a[1] as? String : nil) ?? "") }
        }
        if let first = info["screen"] as? String, !first.isEmpty { shared.screen(first) }   // configure 바로 뒤 첫 screen(잠금·로그인 화면)도 「녹화하지 않기」에 맞춥니다
        shared.start(origin: origin, installKey: key, app: app, userAgent: ua, visit: visit)
    }

    /// 녹화를 멈춥니다(다시 켜려면 start). 운영 화면 설정이 켜져 있어도 이 실행 동안은 다시 켜지 않습니다.
    public func stop() {
        queue.async { self.userStopped = true }
        DispatchQueue.main.async { self.timer?.invalidate(); self.timer = nil; self.flushTimer?.invalidate(); self.flushTimer = nil }
        flush()
    }

    /// 지금 화면 이름(행동의 화면 이름과 같게). 녹화 칸 위에 보이고, 「이 화면은 녹화하지 않기」를 이 이름으로 맞춥니다. IssuecatUsage.screen을 쓰면 저절로 옵니다.
    public func screen(_ name: String) { DispatchQueue.main.async { self.screenName = name } }

    /// 문제가 났다고 알립니다(「오류가 난 방문만」 녹화에서 이 방문을 30초 앞부터 보냅니다). IssuecatUsage의 실패한 작업·$error·실패한 $api는 저절로 알립니다.
    public func trouble() {
        queue.async {
            self.roll()
            guard !self.troubled else { return }
            self.troubled = true                    // 설정을 받기 전에 난 문제도 적어 둡니다 — 「오류가 난 방문만」 설정이 오면 그때 보냅니다
            if self.config.known && self.config.mode == "error" { self.releaseHold() }
        }
    }

    /// 행동 보내기(IssuecatUsage.screen)가 알리는 화면 이름과 문제(오류·실패한 요청·실패한 작업)를 듣습니다 — 처음 한 번, 부른 그 자리에서(두 파일이 서로를 몰라도 컴파일됩니다)
    private static let listen: Void = {
        NotificationCenter.default.addObserver(forName: screenNotification, object: nil, queue: nil) { note in
            if let n = note.userInfo?["name"] as? String { shared.screen(n) }
        }
        NotificationCenter.default.addObserver(forName: troubleNotification, object: nil, queue: nil) { _ in shared.trouble() }
    }()
    public static let screenNotification = Notification.Name("com.issuecat.screen")
    public static let troubleNotification = Notification.Name("com.issuecat.trouble")

    /// 화면 이름 → 맞추기 열쇠: 앞에 「/」, 끝의 「/」·「*」 없이, 작은 글자로(웹의 「이 화면은 녹화하지 않기」와 같은 맞추기)
    fileprivate static func screenKey(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        while s.hasSuffix("*") { s.removeLast() }
        while s.count > 1, s.hasSuffix("/") { s.removeLast() }
        if !s.hasPrefix("/") { s = "/" + s }
        return s
    }
    private static func offPage(_ name: String, _ pages: [String]) -> Bool {
        guard !pages.isEmpty, !name.isEmpty else { return false }
        let n = screenKey(name)
        return pages.contains { $0 == "/" || n == $0 || n.hasPrefix($0 + "/") }
    }
    /// 방문 번호 → 0~9999(FNV-1a, 웹 수집기와 같은 셈) — 「일부만」에서 같은 방문은 늘 같은 쪽
    private static func sampledOut(_ r: Remote, _ id: String) -> Bool {
        r.known && r.mode == "sample" && Double(bucket(id)) >= r.rate * 100
    }
    private static func bucket(_ id: String) -> Int {
        var h: UInt32 = 0x811c9dc5
        for u in id.utf16 { h ^= UInt32(u); h = h &* 0x01000193 }
        return Int(h % 10000)
    }

    // MARK: 설정 받기

    private func fetchConfig() {   // queue 안에서만
        guard let url = configURL else { return }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "user-agent")
        request.timeoutInterval = 15
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let body = MkSendBox(data)
            self.queue.async {
                switch status {
                case 200:
                    if let d = body.value, let r = Remote(json: try? JSONSerialization.jsonObject(with: d)) {
                        UserDefaults.standard.set(d, forKey: self.configKey)
                        self.apply(r)
                    } else { self.apply(.legacy) }
                case 401:                                   // 모르는 설치키: 받기도 거절합니다
                    self.stopped = true
                    self.hold.removeAll(); self.pending.removeAll()
                case 404, 405:                              // 설정 길이 없는 옛 서버: 지금까지처럼
                    self.apply(.legacy)
                default:                                    // 인터넷 없음·5xx: 받은 설정이 있으면 그대로, 없으면 쥔 채로 조금 뒤 다시
                    let wait = self.configRetry
                    self.configRetry = min(self.configRetry * 2, 600)
                    self.queue.asyncAfter(deadline: .now() + wait) { if !self.stopped { self.fetchConfig() } }
                }
            }
        }.resume()
    }

    /// 새 설정을 씁니다(queue 안에서만): 쥔 장을 보내거나 버리고, 화면 쪽 값을 맞춥니다
    private func apply(_ r: Remote) {
        config = r
        let now = visit().session
        if now != visitId { roll() }
        let skip = IssuecatReplay.sampledOut(r, visitId)
        if !r.on || skip || userStopped { hold.removeAll(); if !r.on { pending.removeAll() } }
        else if r.mode != "error" || troubled { releaseHold() }
        let cfg = r
        DispatchQueue.main.async { self.mainCfg = cfg; self.mainSkipVisit = skip }
    }

    /// 쥔 장을 보낼 줄로 옮깁니다(앞에 크기 줄을 붙여 재생이 첫 장부터 그려지게)
    private func releaseHold() {   // queue 안에서만
        guard !hold.isEmpty else { return }
        if let shot = hold.first(where: { ($0["type"] as? Int) == 2 }),
           let data = shot["data"] as? [String: Any], let w = (data["wireframes"] as? [[String: Any]])?.first,
           let first = hold.first?["timestamp"] as? Int {
            pending.append(["type": 4, "timestamp": first, "data": ["width": w["width"] ?? 0, "height": w["height"] ?? 0, "href": shot["href"] ?? ""]])
        }
        pending.append(contentsOf: hold.filter { ($0["type"] as? Int) != 4 })
        hold.removeAll()
    }

    // MARK: 찍기

    /// 화면 스레드에서: 지금 찍어도 되나. 설정을 아직 모르면(지난 실행에 받은 값도 없는 첫 실행) 받을 때까지 찍지 않습니다 — 엄격·가릴 이름표·녹화하지 않을 화면을 모른 채 찍지 않게(PostHog와 같음).
    /// 「일부만」에서 빠진 방문이면 방문이 바뀌었는지 녹화 줄에서 다시 봅니다(로그아웃·새 방문은 다시 셉니다).
    @MainActor private func recordingHere() -> Bool {
        guard !stopped, mainCfg.known, mainCfg.on else { return false }
        if mainSkipVisit { queue.async { self.roll() }; return false }
        return true
    }

    #if canImport(UIKit)
    /// 그림에서 검게 칠할 뷰(카드번호·API 키를 보이는 칸·라벨). 뷰가 없어지면 저절로 빠집니다.
    public func hide(_ view: UIView) { let v = MkSendBox(view); DispatchQueue.main.async { self.hidden.add(v.value) } }
    /// 칠하지 않을 뷰(엄격의 글자 칸·웹뷰를 이 뷰와 그 안만 풉니다). 비밀번호 칸·hide로 준 뷰는 그 안에 있어도 칠합니다.
    public func show(_ view: UIView) { let v = MkSendBox(view); DispatchQueue.main.async { self.shown.add(v.value) } }

    @MainActor private func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap { $0.windows }.first { $0.isKeyWindow }
    }

    /// 늘 칠하는 뷰: 비밀번호 칸·비밀번호/카드번호/일회용 코드 내용 종류 칸·hide로 준 뷰·.issuecatHide()·「가릴 곳 더하기」의 이름표
    @MainActor private func isSecret(_ v: UIView) -> Bool {
        if hidden.contains(v) || v is IssuecatMaskMarker { return true }
        if let id = v.accessibilityIdentifier, !id.isEmpty, mainCfg.hide.contains(id) || mainCfg.hide.contains("#" + id) { return true }
        if let f = v as? UITextField {
            if f.isSecureTextEntry { return true }
            if let t = f.textContentType, [.password, .newPassword, .oneTimeCode, .creditCardNumber].contains(t) { return true }
        }
        if let t = v as? UITextView, let c = t.textContentType, [.password, .newPassword, .oneTimeCode, .creditCardNumber].contains(c) { return true }
        return false
    }
    @MainActor private func isText(_ v: UIView) -> Bool {
        v is UILabel || v is UITextView || v is UITextField || IssuecatReplay.textClassNames.contains(NSStringFromClass(type(of: v)))
    }
    /// iOS 26부터 SwiftUI 글자는 뷰 없이 그리기 층(CALayer)으로 그려집니다 — 그 층을 이름으로 찾아 칠합니다(Sentry registerLiquidGlassLayers와 같은 이름, 같은 까닭으로 base64)
    @MainActor private func textLayers(_ layer: CALayer, window: UIWindow, into out: inout [CGRect]) {
        guard #available(iOS 26.0, *), let subs = layer.sublayers else { return }
        for l in subs where !l.isHidden && l.delegate == nil {   // 뷰가 있는 층은 뷰를 돌 때 봅니다
            if IssuecatReplay.textLayerNames.contains(NSStringFromClass(type(of: l))) { out.append(l.convert(l.bounds, to: window.layer)) }
            else { textLayers(l, window: window, into: &out) }
        }
    }
    @MainActor private func isWeb(_ v: UIView) -> Bool {
        IssuecatReplay.webClassNames.contains(where: { name in NSClassFromString(name).map { v.isKind(of: $0) } ?? false })
            || NSStringFromClass(type(of: v)) == "SFSafariView"
    }
    /// 운영 화면 「보일 곳」 이름표 — 엄격의 글자 칠함만 풉니다(원격 설정은 가림을 더하기만, 웹 화면·비밀 칸은 앱 코드만 풉니다 — PostHog와 같은 원칙)
    @MainActor private func remoteShown(_ v: UIView) -> Bool {
        guard let id = v.accessibilityIdentifier, !id.isEmpty else { return false }
        return mainCfg.show.contains(id) || mainCfg.show.contains("#" + id)
    }

    /// 뒤의 칸을 다 덮는 뷰: 투명도 없이 불투명한 바탕색을 칠하는 뷰(시트·전체 화면 모달의 바탕 등). 잣대는 실제로 칠하는 값 — 층 투명도 1, 층 바탕색 알파 1
    /// (뷰 바탕색을 따로 두면 그것도 알파 1). isOpaque는 그리기 힌트라 보지 않습니다 — iOS 시트 뷰는 흰 바탕인데 층 isOpaque가 false입니다.
    /// 모양 마스크(layer.mask·maskView)가 있으면 모양 밖으로 뒤가 보이니 덮개로 치지 않습니다.
    @MainActor private func covers(_ v: UIView) -> Bool {
        let l = v.layer
        guard l.opacity >= 1, l.mask == nil, let lb = l.backgroundColor, lb.alpha >= 1 else { return false }
        if let bg = v.backgroundColor, bg.cgColor.alpha < 1 { return false }
        return true
    }
    /// 돌거나 기울지 않은 변환(늘이기·옮기기만) — 그래야 둘러싼 사각형이 실제 덮는 자리와 같습니다
    private static func straight(_ t: CATransform3D) -> Bool {
        guard CATransform3DIsAffine(t) else { return false }
        let a = CATransform3DGetAffineTransform(t)
        return a.b == 0 && a.c == 0
    }

    /// 칠할 자리(창 좌표) — 뒤에서 앞 순서(그려지는 순서)로 돌며 칠할 칸과 덮는 뷰를 모으고, 앞에 놓인 뷰가 덮은 칸은 지웁니다.
    /// 앞에 뜬 시트·전체 화면 모달이 덮은 아래 화면의 가림 칸이 시트 위에 찍히지 않게 합니다(Sentry SentryUIRedactBuilder의 clipOut과 같은 방식).
    /// 덮개는 멈춰 있는 뷰만 칩니다: 자기나 위 뷰가 움직이는 중(애니메이션)이거나 돌거나 기울어 있으면 덮개로 치지 않습니다 —
    /// 시트가 올라오는 동안 그림과 자리가 어긋나 아래 칸이 덜 가려지지 않게(그 짧은 동안은 앞 판처럼 더 칠합니다).
    /// 자리는 모델 층으로 잽니다. 움직이는 중인 층(presentation)은 앱의 잘못된 애니메이션 값에서 ObjC 예외를 던질 수 있어(sentry-cocoa 이슈 7810번) 읽지 않습니다.
    @MainActor private func maskRects(in window: UIWindow) -> [CGRect] {
        var regions: [MkMaskRegion] = []
        let full = window.bounds
        // open: 앱 코드 show(그 안 모두) · textOpen: 거기에 운영 화면 「보일 곳」(글자만) · clip: 위 뷰가 잘라 내는 자리(clipsToBounds)
        // solid: 위 뷰가 모두 투명도 없음 · steady: 위 뷰가 모두 멈춰 있고 돌거나 기울지 않음 · round: 잘라 내는 위 뷰의 가장 큰 둥근 모서리
        func walk(_ v: UIView, clip: CGRect, round: CGFloat, solid: Bool, steady: Bool, open: Bool, textOpen: Bool) {
            let moving = !(v.layer.animationKeys()?.isEmpty ?? true)
            if v.isHidden || (v.alpha < 0.01 && !moving) { return }   // 흐려지며 사라지는 중이면 아직 보입니다
            let frame = v.convert(v.bounds, to: window)
            func mask(_ r: CGRect) { let c = r.intersection(clip); if !c.isNull, !c.isEmpty { regions.append(.mask(c)) } }
            if isSecret(v) { mask(frame); return }
            let opened = open || shown.contains(v)
            let textOpened = opened || textOpen || remoteShown(v)
            if mainMaskWeb && !opened && isWeb(v) { mask(frame); return }
            if mainCfg.strict && !textOpened && isText(v) { mask(frame); return }
            let solidHere = solid && v.alpha >= 1
            let steadyHere = steady && !moving && IssuecatReplay.straight(v.layer.transform)
            if solidHere && steadyHere && covers(v) {
                // 둥근 모서리(자기 것이나 잘라 내는 위 뷰의 것 — 시트 윗모서리 등)는 모서리 틈으로 뒤가 보이니 모서리를 뺀 두 사각형만 덮개로 칩니다
                let r = min(max(v.layer.cornerRadius, round), frame.width / 2, frame.height / 2)
                if r <= 0, frame.intersection(clip).contains(full) { regions.removeAll() }   // 창 전체를 덮으면 앞서 모은 칸은 모두 가려졌습니다
                else {
                    for part in (r > 0 ? [frame.insetBy(dx: r, dy: 0), frame.insetBy(dx: 0, dy: r)] : [frame]) {
                        let c = part.intersection(clip)
                        if !c.isNull, !c.isEmpty { regions.append(.cover(c)) }
                    }
                }
            }
            let inner = v.clipsToBounds ? clip.intersection(frame) : clip
            let innerRound = v.clipsToBounds ? max(round, v.layer.cornerRadius) : round
            if !inner.isNull, !inner.isEmpty {
                // 형제는 zPosition, 같으면 놓인 순서대로 그려집니다(Core Animation과 같은 순서)
                let subs = v.subviews.enumerated().sorted { a, b in
                    a.element.layer.zPosition == b.element.layer.zPosition ? a.offset < b.offset : a.element.layer.zPosition < b.element.layer.zPosition
                }
                let childSteady = steadyHere && CATransform3DIsIdentity(v.layer.sublayerTransform)
                for (_, s) in subs { walk(s, clip: inner, round: innerRound, solid: solidHere, steady: childSteady, open: opened, textOpen: textOpened) }
            }
            // iOS 26 글자 층은 자식 뷰 앞에 그려질 수 있어 맨 앞으로 칩니다(덮개에 지워지지 않게)
            if mainCfg.strict && !textOpened { var ls: [CGRect] = []; textLayers(v.layer, window: window, into: &ls); ls.forEach(mask) }
        }
        walk(window, clip: full, round: 0, solid: true, steady: true, open: false, textOpen: false)
        return mkVisibleMasks(regions)
    }

    /// 화면 스레드에서 한 장. 앞 장과 같으면 안 보냅니다.
    @MainActor private func capture() {
        guard recordingHere(), UIApplication.shared.applicationState == .active, let window = keyWindow() else { return }
        if touches == nil || touches?.view !== window {
            let w = TouchWatcher { began, p in MainActor.assumeIsolated { if self.recordingHere(), !IssuecatReplay.offPage(self.screenName, self.mainCfg.pages) { self.touch(began, p) } } }
            window.addGestureRecognizer(w)
            touches = w
        }
        let name = screenName
        if IssuecatReplay.offPage(name, mainCfg.pages) { wasOffPage = true; return }   // 녹화하지 않을 화면: 찍지 않습니다
        let fresh = wasOffPage
        wasOffPage = false
        let size = window.bounds.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1                                    // 1점 = 1화소(선례와 같게)
        let masks = maskRects(in: window)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            UIColor.black.setFill()
            for r in masks { ctx.fill(r) }
        }
        let t = Int(Date().timeIntervalSince1970 * 1000)
        let q = quality
        let shot = MkSendBox(image)
        queue.async {
            let image = shot.value
            self.roll()
            if fresh { self.lastJpeg = Data() }
            guard let jpeg = image.jpegData(compressionQuality: q) else { return }
            self.keep(jpeg, size: size, t: t, name: name)
        }
    }
    #elseif canImport(AppKit)
    /// 그림에서 검게 칠할 뷰(카드번호·API 키를 보이는 칸·라벨). 뷰가 없어지면 저절로 빠집니다.
    public func hide(_ view: NSView) { let v = MkSendBox(view); DispatchQueue.main.async { self.hidden.add(v.value) } }
    /// 칠하지 않을 뷰(엄격의 글자 칸·웹뷰를 이 뷰와 그 안만 풉니다). 비밀번호 칸·hide로 준 뷰는 그 안에 있어도 칠합니다.
    public func show(_ view: NSView) { let v = MkSendBox(view); DispatchQueue.main.async { self.shown.add(v.value) } }

    /// 찍을 창: 앞에 있는(키) 창, 없으면 주 창. 앱이 숨었거나 창이 가려져 안 보이면 찍지 않습니다.
    @MainActor private func keyWindow() -> NSWindow? {
        let app = NSApplication.shared
        guard !app.isHidden, let w = app.keyWindow ?? app.mainWindow, w.isVisible, w.occlusionState.contains(.visible) else { return nil }
        return w
    }

    /// 늘 칠하는 뷰: 비밀번호 칸(NSSecureTextField)·비밀번호/일회용 코드 내용 종류 칸·hide로 준 뷰·.issuecatHide()·「가릴 곳 더하기」의 이름표
    @MainActor private func isSecret(_ v: NSView) -> Bool {
        if hidden.contains(v) || v is NSSecureTextField || v is IssuecatMaskMarker { return true }
        let id = v.accessibilityIdentifier()
        if !id.isEmpty, mainCfg.hide.contains(id) || mainCfg.hide.contains("#" + id) { return true }
        if #available(macOS 11.0, *) {
            let secret: [NSTextContentType] = [.password, .oneTimeCode]
            if let f = v as? NSTextField, let t = f.contentType, secret.contains(t) { return true }
            if let f = v as? NSTextView, let t = f.contentType, secret.contains(t) { return true }
        }
        return false
    }
    @MainActor private func isText(_ v: NSView) -> Bool {
        v is NSTextField || v is NSTextView || IssuecatReplay.textClassNames.contains(NSStringFromClass(type(of: v)))
    }
    @MainActor private func isWeb(_ v: NSView) -> Bool {
        IssuecatReplay.webClassNames.contains(where: { name in NSClassFromString(name).map { v.isKind(of: $0) } ?? false })
    }
    /// 운영 화면 「보일 곳」 이름표 — 엄격의 글자 칠함만 풉니다(원격 설정은 가림을 더하기만)
    @MainActor private func remoteShown(_ v: NSView) -> Bool {
        let id = v.accessibilityIdentifier()
        return !id.isEmpty && (mainCfg.show.contains(id) || mainCfg.show.contains("#" + id))
    }

    /// 칠할 자리(root 좌표, 위가 0) — 뒤에서 앞 순서로 돌며 앞에 놓인 불투명한 뷰(isOpaque)가 덮은 칸은 지웁니다(iOS와 같은 방식).
    @MainActor private func maskRects(in root: NSView) -> [CGRect] {
        var regions: [MkMaskRegion] = []
        let full = CGRect(origin: .zero, size: root.bounds.size)
        let flip = { (v: NSView) -> CGRect in
            let r = v.convert(v.bounds, to: root)
            return root.isFlipped ? r : CGRect(x: r.minX, y: root.bounds.height - r.maxY, width: r.width, height: r.height)
        }
        func walk(_ v: NSView, clip: CGRect, solid: Bool, open: Bool, textOpen: Bool) {   // open: 앱 코드 show(그 안 모두) · textOpen: 거기에 운영 화면 「보일 곳」(글자만)
            if v.isHidden || v.alphaValue < 0.01 { return }
            let frame = flip(v)
            func mask(_ r: CGRect) { let c = r.intersection(clip); if !c.isNull, !c.isEmpty { regions.append(.mask(c)) } }
            if isSecret(v) { mask(frame); return }
            let opened = open || shown.contains(v)
            let textOpened = opened || textOpen || remoteShown(v)
            if mainMaskWeb && !opened && isWeb(v) { mask(frame); return }
            if mainCfg.strict && !textOpened && isText(v) { mask(frame); return }
            let solidHere = solid && v.alphaValue >= 1
            if solidHere && v.isOpaque {
                let c = frame.intersection(clip)
                if c.contains(full) { regions.removeAll() }
                else if !c.isNull, !c.isEmpty { regions.append(.cover(c)) }
            }
            let clips: Bool = { if #available(macOS 14.0, *) { return v.clipsToBounds }; return true }()   // macOS 14 앞은 늘 잘라 냅니다
            let inner = clips ? clip.intersection(frame) : clip
            if inner.isNull || inner.isEmpty { return }
            for s in v.subviews { walk(s, clip: inner, solid: solidHere, open: opened, textOpen: textOpened) }   // 뒤에서 앞 순서
        }
        walk(root, clip: full, solid: true, open: false, textOpen: false)
        return mkVisibleMasks(regions)
    }

    /// 화면 스레드에서 한 장(창 내용, 1점 = 1화소). 앞 장과 같으면 안 보냅니다.
    @MainActor private func capture() {
        guard recordingHere(), let window = keyWindow(), let root = window.contentView else { return }
        if clicks == nil {
            // 앱 안의 마우스 누름만 봅니다(다른 앱의 입력은 보지 않습니다). 사건은 그대로 앱에 넘깁니다.
            clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                MainActor.assumeIsolated { self.click(event) }
                return event
            }
        }
        let name = screenName
        if IssuecatReplay.offPage(name, mainCfg.pages) { wasOffPage = true; return }   // 녹화하지 않을 화면: 찍지 않습니다
        let fresh = wasOffPage
        wasOffPage = false
        let size = root.bounds.size
        let w = Int(size.width.rounded()), h = Int(size.height.rounded())
        guard w > 0, h > 0, let cached = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: cached)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        rep.size = size
        let masks = maskRects(in: root)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let all = NSRect(origin: .zero, size: size)
        window.backgroundColor.setFill()                    // 투명한 곳이 JPEG에서 검게 나오지 않게 창 바탕색을 먼저 깝니다
        all.fill()
        cached.draw(in: all)
        NSColor.black.setFill()
        for r in masks { NSRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height).fill() }   // 그림 좌표는 아래가 0
        ctx.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let t = Int(Date().timeIntervalSince1970 * 1000)
        let q = quality
        let shot = MkSendBox(rep)
        queue.async {
            self.roll()
            if fresh { self.lastJpeg = Data() }
            guard let jpeg = shot.value.representation(using: .jpeg, properties: [.compressionFactor: q]) else { return }
            self.keep(jpeg, size: size, t: t, name: name)
        }
    }

    /// 마우스 누름·뗌을 녹화 그림 위 자리(창 내용 기준, 위가 0)로 적습니다 — 재생에서 손가락 누름과 같은 표시로 보입니다.
    @MainActor private func click(_ event: NSEvent) {
        guard recordingHere(), !IssuecatReplay.offPage(screenName, mainCfg.pages),
              let window = event.window, window === keyWindow(), let root = window.contentView else { return }
        let p = root.convert(event.locationInWindow, from: nil)
        let y = root.isFlipped ? p.y : root.bounds.height - p.y
        guard p.x >= 0, y >= 0, p.x <= root.bounds.width, y <= root.bounds.height else { return }
        touch(event.type == .leftMouseDown, CGPoint(x: p.x, y: y))
    }
    #endif

    /// 엄격에서 칠하는 글자 뷰 중 이름으로만 아는 것 — Sentry(sentry-cocoa SentryUIRedactBuilder)와 같은 목록.
    /// SwiftUI Text(iOS 18 앞 판의 그리기 뷰 이름은 앱 심사가 잘못 걸지 않게 base64로 둡니다 — Sentry와 같은 까닭) · React Native 글자 뷰
    private static let textClassNames: Set<String> = {
        var s: Set<String> = ["SwiftUI.CGDrawingView", "RCTTextView", "RCTParagraphComponentView"]
        if let d = Data(base64Encoded: "X1R0Q09DVjdTd2lmdFVJMTFEaXNwbGF5TGlzdDExVmlld1VwZGF0ZXI4UGxhdGZvcm0xM0NHRHJhd2luZ1ZpZXc="), let n = String(data: d, encoding: .utf8) { s.insert(n) }
        return s
    }()
    /// iOS 26 SwiftUI 글자 그리기 층(_TtC7SwiftUIP33_863CCF9D49B535DAEB1C7D61BEE53B5914CGDrawingLayer)
    private static let textLayerNames: Set<String> = {
        guard let d = Data(base64Encoded: "X1R0QzdTd2lmdFVJUDMzXzg2M0NDRjlENDlCNTM1REFFQjFDN0Q2MUJFRTUzQjU5MTRDR0RyYXdpbmdMYXllcg=="), let n = String(data: d, encoding: .utf8) else { return [] }
        return [n]
    }()
    /// 늘 칠하는 웹 화면 뷰(Sentry와 같은 목록) — 클래스를 이름으로 찾아 WebKit을 따로 넣지 않아도 됩니다
    private static let webClassNames = ["WKWebView", "UIWebView", "WebView"]

    /// 찍은 한 장을 쌓습니다(queue 안에서만). 앞 장과 같으면 버리고, 크기가 바뀌었으면 크기 줄을 먼저 쌓습니다.
    /// 설정을 받기 전과 「오류가 난 방문만」의 문제 전에는 보내지 않고 쥡니다.
    private func keep(_ jpeg: Data, size: CGSize, t: Int, name: String) {
        guard config.on || !config.known, !userStopped else { return }
        if IssuecatReplay.sampledOut(config, visitId) { return }
        if jpeg == lastJpeg && size == lastSize { return }  // 화면이 안 바뀌었습니다
        var out: [[String: Any]] = []
        if size != lastSize {
            out.append(["type": 4, "timestamp": t, "data": ["width": size.width, "height": size.height, "href": name]])
        }
        lastJpeg = jpeg
        lastSize = size
        out.append(["type": 2, "timestamp": t, "href": name, "data": ["wireframes": [[
            "id": 1, "x": 0, "y": 0, "width": size.width, "height": size.height, "type": "screenshot",
            "base64": "data:image/jpeg;base64," + jpeg.base64EncodedString(),
        ]]]])
        add(out, t: t)
    }

    /// 보낼 줄이나 쥔 줄에 더합니다(queue 안에서만). 쥔 줄은 마지막 30초와 그 앞의 마지막 한 장만 둡니다(Sentry 「오류가 난 방문만」 버퍼와 같은 방식).
    private func add(_ events: [[String: Any]], t: Int) {
        if config.known && (config.mode != "error" || troubled) { pending.append(contentsOf: events); return }
        hold.append(contentsOf: events)
        let cut = t - 30_000
        if let idx = hold.firstIndex(where: { ($0["timestamp"] as? Int ?? 0) >= cut }), idx > 0 {
            let lastShot = hold[..<idx].last(where: { ($0["type"] as? Int) == 2 })
            hold.removeFirst(idx)
            if let lastShot { hold.insert(lastShot, at: 0) }
        }
    }

    private func touch(_ began: Bool, _ p: CGPoint) {
        let t = Int(Date().timeIntervalSince1970 * 1000)
        queue.async {
            guard self.config.on || !self.config.known, !self.userStopped else { return }
            self.roll()
            self.add([["type": 3, "timestamp": t, "data": ["source": 2, "type": began ? 7 : 9, "id": 0, "x": p.x, "y": p.y]]], t: t)
        }
    }

    /// 쌓인 장을 보냅니다(5초마다 저절로, 앱이 뒤로 갈 때 불러도 됩니다).
    public func flush() {
        queue.async {
            guard !self.stopped, !self.pending.isEmpty else { return }
            let events = self.pending
            self.pending.removeAll()
            self.post(events, seq: self.seq, session: self.visitId)
            self.seq += 1                                   // 조각 순번: 같은 순번을 다시 보내도 한 번만 저장됩니다
        }
    }

    /// 방문이 바뀌었으면(로그아웃) 쌓인 장은 앞 방문으로 보내고, 새 방문은 순번 0·첫 장부터 다시 찍습니다. queue 안에서만 부릅니다.
    private func roll() {
        let now = visit().session
        guard now != visitId else { return }
        if !pending.isEmpty, !visitId.isEmpty { post(pending, seq: seq, session: visitId) }
        pending.removeAll()
        hold.removeAll()
        seq = 0
        troubled = false
        lastJpeg = Data()
        lastSize = .zero
        visitId = now
        let skip = IssuecatReplay.sampledOut(config, now)
        DispatchQueue.main.async { self.mainSkipVisit = skip }
    }

    private func post(_ events: [[String: Any]], seq: Int, session: String) {
        guard let endpoint, !session.isEmpty, session != fullVisit, var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return }
        let times = events.compactMap { $0["timestamp"] as? Int }
        parts.queryItems = [
            .init(name: "s", value: session), .init(name: "w", value: session), .init(name: "q", value: String(seq)),
            .init(name: "a", value: String(times.min() ?? 0)), .init(name: "b", value: String(times.max() ?? 0)),
            .init(name: "app", value: app),
        ]
        guard let url = parts.url else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(userAgent, forHTTPHeaderField: "user-agent")
        request.httpBody = try? JSONSerialization.data(withJSONObject: events.map { e in var x = e; x.removeValue(forKey: "href"); return x })
        let sent = MkSendBox(events)
        URLSession.shared.dataTask(with: request) { _, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            self.queue.async {
                switch status {
                case 401, 403:                              // 모르는 설치키·꺼진 서비스: 더 보내도 같습니다
                    self.stopped = true
                    self.pending.removeAll()
                    self.hold.removeAll()
                    DispatchQueue.main.async { self.timer?.invalidate() }
                case 402:                                   // 이달 녹화 상한: 이 방문 동안은 녹화를 보내지 않습니다(다음 방문은 다시 해 봅니다)
                    self.fullVisit = session
                    if self.visitId == session { self.pending.removeAll() }
                case 200..<300, 400, 413:                   // 받았거나, 이 조각은 받을 수 없어서 버립니다
                    break
                default:                                    // 인터넷 없음·408·429·5xx: 10초 뒤 같은 순번으로 다시
                    self.queue.asyncAfter(deadline: .now() + 10) { if !self.stopped { self.post(sent.value, seq: seq, session: session) } }
                }
            }
        }.resume()
    }
}

/// 칠할 칸 고르기의 한 줄 — 칠할 칸, 또는 그 뒤를 덮는 불투명한 뷰의 자리
private enum MkMaskRegion { case mask(CGRect), cover(CGRect) }

/// 뒤에서 앞 순서로 모은 줄을 앞에서부터 보며, 앞에 놓인 덮개가 가린 칸은 지우고 걸친 칸은 보이는 조각만 남깁니다.
private func mkVisibleMasks(_ regions: [MkMaskRegion]) -> [CGRect] {
    public var covers: [CGRect] = []
    public var out: [CGRect] = []
    for r in regions.reversed() {
        switch r {
        case .cover(let c): covers.append(c)
        case .mask(let m):
            var pieces = [m]
            for c in covers where !pieces.isEmpty { pieces = pieces.flatMap { mkSubtract($0, c) } }
            out += pieces.map { $0.integral }   // 소수점 가장자리가 반만 칠해져 비치지 않게 바깥 정수로
        }
    }
    return out
}

/// 사각형 r에서 c와 겹친 곳을 뺀 조각(위·아래·왼·오른, 많아야 넷)
private func mkSubtract(_ r: CGRect, _ c: CGRect) -> [CGRect] {
    public let i = r.intersection(c)
    if i.isNull || i.isEmpty { return [r] }
    public var out: [CGRect] = []
    if i.minY > r.minY { out.append(CGRect(x: r.minX, y: r.minY, width: r.width, height: i.minY - r.minY)) }
    if i.maxY < r.maxY { out.append(CGRect(x: r.minX, y: i.maxY, width: r.width, height: r.maxY - i.maxY)) }
    if i.minX > r.minX { out.append(CGRect(x: r.minX, y: i.minY, width: i.minX - r.minX, height: i.height)) }
    if i.maxX < r.maxX { out.append(CGRect(x: i.maxX, y: i.minY, width: r.maxX - i.maxX, height: i.height)) }
    return out
}

/// 값을 다른 스레드로 넘기는 상자 — 넘긴 뒤에는 받은 쪽에서만 씁니다(Swift 6 모드에서도 함수 꼴을 그대로 두려고)
private struct MkSendBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

#if canImport(UIKit)
/// .issuecatHide()가 SwiftUI 뷰 위에 까는 빈 뷰 — 녹화가 이 자리를 늘 칠합니다(Sentry .sentryReplayMask()와 같은 방식)
private final class IssuecatMaskMarker: UIView {}

/// 손가락이 닿고 뗀 자리만 적는 손짓 인식기 — 아무 손짓도 가로채지 않습니다(늘 「실패」로 끝납니다).
private final class TouchWatcher: UIGestureRecognizer {
    private let onTouch: (Bool, CGPoint) -> Void
    public init(_ onTouch: @escaping (Bool, CGPoint) -> Void) {
        self.onTouch = onTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let t = touches.first { onTouch(true, t.location(in: view)) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let t = touches.first { onTouch(false, t.location(in: view)) }
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

#if canImport(SwiftUI)
private struct IssuecatHideView: UIViewRepresentable {
    public func makeUIView(context: Context) -> IssuecatMaskMarker { let v = IssuecatMaskMarker(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear; return v }
    public func updateUIView(_ uiView: IssuecatMaskMarker, context: Context) {}
}
#endif
#elseif canImport(AppKit)
/// .issuecatHide()가 SwiftUI 뷰 위에 까는 빈 뷰 — 녹화가 이 자리를 늘 칠합니다
private final class IssuecatMaskMarker: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

#if canImport(SwiftUI)
private struct IssuecatHideView: NSViewRepresentable {
    public func makeNSView(context: Context) -> IssuecatMaskMarker { IssuecatMaskMarker() }
    public func updateNSView(_ nsView: IssuecatMaskMarker, context: Context) {}
}
#endif
#endif

#if canImport(SwiftUI) && (canImport(UIKit) || canImport(AppKit))
extension View {
    /// 이 SwiftUI 뷰를 녹화에서 늘 검게 칠합니다(보통·엄격 모두) — 카드번호·API 키처럼 보이면 안 되는 곳에.
    public func issuecatHide() -> some View { overlay(IssuecatHideView().allowsHitTesting(false)) }
}
#endif

// MARK: 옛 코드 호환 — 앞 판(옛 이름 Munjaekok) 앱 코드와 섞여도 돌게 하는 이름을 여기 모읍니다.

/// 옛 이름(MunjaekokReplay) — 앞 판을 이 파일로 바꿔 넣어도 앱 코드가 그대로 돕니다
public typealias MunjaekokReplay = IssuecatReplay
