#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Issuecat 앱 화면 녹화 — 화면이 바뀌면 1초에 한 장까지 화면 그림(JPEG)을 찍어 5초마다 보냅니다. 파일 하나를 앱에 넣습니다.
/// iPhone·iPad(UIKit·SwiftUI)와 맥(AppKit·SwiftUI) 둘 다 이 파일 하나로 됩니다 — 맥은 앞에 있는 창의 내용(contentView)을 찍고, 손가락 대신 마우스 누름을 적습니다.
/// 행동 보내기(IssuecatUsage.swift)와 같은 방문 번호로 보내야 운영 화면에서 한 방문의 녹화와 한 일이 같이 보입니다.
/// 비밀번호 칸(iOS isSecureTextEntry, 맥 NSSecureTextField)과 비밀번호·카드번호·일회용 코드 칸(textContentType·contentType)은 저절로, 그 밖에 가릴 뷰(카드번호·API 키를 보이는 라벨 등)는
/// hide(_:)로 주면 그림을 만들 때 검게 칠합니다 — 그 글자는 기기 밖으로 나가지 않습니다.
/// 받는 곳: https://issuecat.com/sdk/IssuecatReplay.swift 옛 이름 MunjaekokReplay: 앞 판 파일을 이 파일로 바꿔 넣으면 앱의 MunjaekokReplay 코드는 고치지 않아도 그대로 돕니다(맨 아래 별칭). 두 파일을 같이 두지는 않습니다.
/// 화면 일은 화면 스레드(@MainActor)에서, 쌓기·보내기는 queue에서만 합니다(Swift 6: @unchecked Sendable).
public final class IssuecatReplay: NSObject, @unchecked Sendable {
    public static let shared = IssuecatReplay()

    /// 찍는 간격(초). 화면이 안 바뀌면 그 장은 안 보냅니다.
    public var interval: TimeInterval = 1
    /// JPEG 화질(0~1). 낮을수록 작습니다.
    public var quality: CGFloat = 0.3

    private let queue = DispatchQueue(label: "issuecat.replay")
    private var endpoint: URL?
    private var app = ""
    private var userAgent = ""
    private var visit: @Sendable () -> (device: String, session: String) = { ("", "") }
    private var timer: Timer?
    private var flushTimer: Timer?
    private var pending: [[String: Any]] = []
    private var seq = 0
    private var stopped = false
    private var lastJpeg = Data()
    private var lastSize = CGSize.zero
    private var screenName = ""
    private var visitId = ""                                // 쌓인 장의 방문 번호(로그아웃으로 바뀌면 앞 장은 앞 방문으로)
    private var fullVisit = ""                              // 녹화 상한(402)을 받은 방문 — 그 방문 동안은 안 보냅니다
    #if canImport(UIKit)
    private let hidden = NSHashTable<UIView>.weakObjects()
    private var touches: TouchWatcher?
    #elseif canImport(AppKit)
    private let hidden = NSHashTable<NSView>.weakObjects()
    private var clicks: Any?                                // 마우스 누름을 보는 앱 안 감시(NSEvent 로컬 모니터)
    #endif

    /// 앱이 켜질 때 한 번(행동 보내기와 같은 이름표). visit에는 `{ IssuecatUsage.shared.ids }`를 줍니다.
    /// visit은 녹화 줄(화면 스레드가 아님)에서 불립니다 — 그래서 @Sendable: Swift 6 모드 앱의 @MainActor 안에서 써도 화면 스레드 것으로 굳지 않습니다
    /// (굳으면 다른 줄에서 부를 때 dispatch_assert_queue로 앱이 죽습니다). 화면 상태(뷰·@MainActor 값)는 여기서 읽지 않습니다.
    public func start(origin: String, installKey: String, app: String, userAgent: String,
               visit: @escaping @Sendable () -> (device: String, session: String)) {
        endpoint = URL(string: "\(origin)/v1/ingest/t/\(installKey)/r")
        self.app = app
        self.userAgent = userAgent
        self.visit = visit
        DispatchQueue.main.async {
            self.timer?.invalidate()
            self.flushTimer?.invalidate()
            self.timer = Timer.scheduledTimer(withTimeInterval: self.interval, repeats: true) { _ in MainActor.assumeIsolated { self.capture() } }
            self.flushTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in self.flush() }
        }
    }

    /// 녹화를 멈춥니다(다시 켜려면 start).
    public func stop() {
        DispatchQueue.main.async { self.timer?.invalidate(); self.timer = nil; self.flushTimer?.invalidate(); self.flushTimer = nil }
        flush()
    }

    /// 지금 화면 이름(행동의 화면 이름과 같게). 녹화 칸 위에 보입니다.
    public func screen(_ name: String) { DispatchQueue.main.async { self.screenName = name } }

    #if canImport(UIKit)
    /// 그림에서 검게 칠할 뷰(카드번호·API 키를 보이는 칸·라벨). 뷰가 없어지면 저절로 빠집니다.
    public func hide(_ view: UIView) { let v = MkSendBox(view); DispatchQueue.main.async { self.hidden.add(v.value) } }

    @MainActor private func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap { $0.windows }.first { $0.isKeyWindow }
    }

    /// 가릴 뷰: 비밀번호 칸·비밀번호/카드번호/일회용 코드 내용 종류 칸·hide로 준 뷰
    @MainActor private func shouldHide(_ v: UIView) -> Bool {
        if hidden.contains(v) { return true }
        if let f = v as? UITextField {
            if f.isSecureTextEntry { return true }
            if let t = f.textContentType, [.password, .newPassword, .oneTimeCode, .creditCardNumber].contains(t) { return true }
        }
        if let t = v as? UITextView, let c = t.textContentType, [.password, .newPassword, .oneTimeCode, .creditCardNumber].contains(c) { return true }
        return false
    }

    @MainActor private func hiddenRects(in window: UIWindow) -> [CGRect] {
        var out: [CGRect] = []
        var stack: [UIView] = [window]
        while let v = stack.popLast() {
            if v.isHidden || v.alpha < 0.01 { continue }
            if shouldHide(v) { out.append(v.convert(v.bounds, to: window)); continue }
            stack.append(contentsOf: v.subviews)
        }
        return out
    }

    /// 화면 스레드에서 한 장. 앞 장과 같으면 안 보냅니다.
    @MainActor private func capture() {
        guard !stopped, UIApplication.shared.applicationState == .active, let window = keyWindow() else { return }
        if touches == nil || touches?.view !== window {
            let w = TouchWatcher { began, p in self.touch(began, p) }
            window.addGestureRecognizer(w)
            touches = w
        }
        let size = window.bounds.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1                                    // 1점 = 1화소(선례와 같게)
        let masks = hiddenRects(in: window)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            UIColor.black.setFill()
            for r in masks { ctx.fill(r) }
        }
        let t = Int(Date().timeIntervalSince1970 * 1000)
        let name = screenName
        let q = quality
        let shot = MkSendBox(image)
        queue.async {
            let image = shot.value
            self.roll()
            guard let jpeg = image.jpegData(compressionQuality: q) else { return }
            self.keep(jpeg, size: size, t: t, name: name)
        }
    }
    #elseif canImport(AppKit)
    /// 그림에서 검게 칠할 뷰(카드번호·API 키를 보이는 칸·라벨). 뷰가 없어지면 저절로 빠집니다.
    public func hide(_ view: NSView) { let v = MkSendBox(view); DispatchQueue.main.async { self.hidden.add(v.value) } }

    /// 찍을 창: 앞에 있는(키) 창, 없으면 주 창. 앱이 숨었거나 창이 가려져 안 보이면 찍지 않습니다.
    @MainActor private func keyWindow() -> NSWindow? {
        let app = NSApplication.shared
        guard !app.isHidden, let w = app.keyWindow ?? app.mainWindow, w.isVisible, w.occlusionState.contains(.visible) else { return nil }
        return w
    }

    /// 가릴 뷰: 비밀번호 칸(NSSecureTextField)·비밀번호/일회용 코드 내용 종류 칸·hide로 준 뷰
    @MainActor private func shouldHide(_ v: NSView) -> Bool {
        if hidden.contains(v) || v is NSSecureTextField { return true }
        if #available(macOS 11.0, *) {
            let secret: [NSTextContentType] = [.password, .oneTimeCode]
            if let f = v as? NSTextField, let t = f.contentType, secret.contains(t) { return true }
            if let f = v as? NSTextView, let t = f.contentType, secret.contains(t) { return true }
        }
        return false
    }

    /// 가릴 칸의 자리(root 좌표, 위가 0)
    @MainActor private func hiddenRects(in root: NSView) -> [CGRect] {
        var out: [CGRect] = []
        var stack: [NSView] = [root]
        while let v = stack.popLast() {
            if v.isHidden || v.alphaValue < 0.01 { continue }
            if shouldHide(v) {
                let r = v.convert(v.bounds, to: root)
                out.append(root.isFlipped ? r : CGRect(x: r.minX, y: root.bounds.height - r.maxY, width: r.width, height: r.height))
                continue
            }
            stack.append(contentsOf: v.subviews)
        }
        return out
    }

    /// 화면 스레드에서 한 장(창 내용, 1점 = 1화소). 앞 장과 같으면 안 보냅니다.
    @MainActor private func capture() {
        guard !stopped, let window = keyWindow(), let root = window.contentView else { return }
        if clicks == nil {
            // 앱 안의 마우스 누름만 봅니다(다른 앱의 입력은 보지 않습니다). 사건은 그대로 앱에 넘깁니다.
            clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                MainActor.assumeIsolated { self.click(event) }
                return event
            }
        }
        let size = root.bounds.size
        let w = Int(size.width.rounded()), h = Int(size.height.rounded())
        guard w > 0, h > 0, let cached = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: cached)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        rep.size = size
        let masks = hiddenRects(in: root)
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
        let name = screenName
        let q = quality
        let shot = MkSendBox(rep)
        queue.async {
            self.roll()
            guard let jpeg = shot.value.representation(using: .jpeg, properties: [.compressionFactor: q]) else { return }
            self.keep(jpeg, size: size, t: t, name: name)
        }
    }

    /// 마우스 누름·뗌을 녹화 그림 위 자리(창 내용 기준, 위가 0)로 적습니다 — 재생에서 손가락 누름과 같은 표시로 보입니다.
    @MainActor private func click(_ event: NSEvent) {
        guard !stopped, let window = event.window, window === keyWindow(), let root = window.contentView else { return }
        let p = root.convert(event.locationInWindow, from: nil)
        let y = root.isFlipped ? p.y : root.bounds.height - p.y
        guard p.x >= 0, y >= 0, p.x <= root.bounds.width, y <= root.bounds.height else { return }
        touch(event.type == .leftMouseDown, CGPoint(x: p.x, y: y))
    }
    #endif

    /// 찍은 한 장을 쌓습니다(queue 안에서만). 앞 장과 같으면 버리고, 크기가 바뀌었으면 크기 줄을 먼저 쌓습니다.
    private func keep(_ jpeg: Data, size: CGSize, t: Int, name: String) {
        if jpeg == lastJpeg && size == lastSize { return }  // 화면이 안 바뀌었습니다
        if size != lastSize {
            pending.append(["type": 4, "timestamp": t, "data": ["width": size.width, "height": size.height, "href": name]])
        }
        lastJpeg = jpeg
        lastSize = size
        pending.append(["type": 2, "timestamp": t, "data": ["wireframes": [[
            "id": 1, "x": 0, "y": 0, "width": size.width, "height": size.height, "type": "screenshot",
            "base64": "data:image/jpeg;base64," + jpeg.base64EncodedString(),
        ]]]])
    }

    private func touch(_ began: Bool, _ p: CGPoint) {
        let t = Int(Date().timeIntervalSince1970 * 1000)
        queue.async {
            self.roll()
            self.pending.append(["type": 3, "timestamp": t, "data": ["source": 2, "type": began ? 7 : 9, "id": 0, "x": p.x, "y": p.y]])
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
        seq = 0
        lastJpeg = Data()
        lastSize = .zero
        visitId = now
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
        request.httpBody = try? JSONSerialization.data(withJSONObject: events)
        let sent = MkSendBox(events)
        URLSession.shared.dataTask(with: request) { _, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            self.queue.async {
                switch status {
                case 401, 403:                              // 모르는 설치키·꺼진 서비스: 더 보내도 같습니다
                    self.stopped = true
                    self.pending.removeAll()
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

/// 값을 다른 스레드로 넘기는 상자 — 넘긴 뒤에는 받은 쪽에서만 씁니다(Swift 6 모드에서도 함수 꼴을 그대로 두려고)
private struct MkSendBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

#if canImport(UIKit)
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
#endif

// MARK: 옛 코드 호환 — 앞 판(옛 이름 Munjaekok) 앱 코드와 섞여도 돌게 하는 이름을 여기 모읍니다.

/// 옛 이름(MunjaekokReplay) — 앞 판을 이 파일로 바꿔 넣어도 앱 코드가 그대로 돕니다
public typealias MunjaekokReplay = IssuecatReplay
