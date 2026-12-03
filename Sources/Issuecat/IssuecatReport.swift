import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Issuecat 신고 보내기 — 앱 안의 「문제 신고」 단추가 부르는 파일 하나입니다. iOS(UIKit)·macOS(AppKit) 둘 다 됩니다 — 화면 캡처 snapshot(hiding:)도 둘 다(맥은 앞에 있는 창의 내용).
/// 상담창을 앱이 직접 그릴 때만 씁니다 — 보통은 Issuecat.swift의 Issuecat.open() 한 줄입니다. 받는 곳: https://issuecat.com/sdk/IssuecatReport.swift
/// 옛 이름 MunjaekokReport: 앞 판 파일을 이 파일로 바꿔 넣으면 앱의 MunjaekokReport 코드는 고치지 않아도 그대로 돕니다(맨 아래 별칭). 두 파일을 같이 두지는 않습니다.
/// configure는 앱이 켜질 때 한 번 하고 그 뒤에는 읽기만 합니다(Swift 6: @unchecked Sendable).
public final class IssuecatReport: @unchecked Sendable {
    public static let shared = IssuecatReport()

    /// 다시 보내는 것은 이 횟수까지만 합니다(그 뒤에는 포기하고 고객에게 「잠시 뒤 다시 해 주세요」).
    public static let maxRetries = 5

    /// 신고 보내기 결과입니다.
    public struct Outcome {
        /// 201 접수 · 200 이미 받음 · 0 인터넷 없음 · 그 밖에는 서버가 준 HTTP 코드
        public let status: Int
        public let reportId: String
        /// 서버가 몸으로 준 오류 이름(예: "rate_limited"·"quota_exceeded"·"unauthorized"·"domain_mismatch"). 없으면 nil
        public let error: String?
        /// 서버가 기다리라고 한 초(429의 Retry-After). 없으면 nil
        public let retryAfter: Int?
        /// 이 신고의 대화 열쇠 — 운영자 답을 읽고 답장하는 비밀입니다. reportId와 같이 저장합니다(안내 「답 받기」).
        public var threadKey: String? = nil
        /// 그 대화를 보여 주는 웹 화면 주소(접수됐을 때만). 웹뷰·브라우저로 엽니다. 열쇠가 들어 있으니 남에게 보내지 않습니다.
        public var threadUrl: String? = nil

        /// 접수됐습니다(201 또는 200).
        public var accepted: Bool { status == 201 || status == 200 }

        /// 조금 뒤 같은 reportId로 다시 보내 볼 만한가요? 인터넷 없음(0)·서버 오류(5xx)·속도 상한(429 rate_limited)이면 예.
        /// 서비스가 받을 수 있는 신고 수에 닿은 429(quota_exceeded)와 400·401·403·413은 다시 보내도 소용없으니 멈춥니다.
        public var shouldRetry: Bool { status == 0 || status >= 500 || (status == 429 && error != "quota_exceeded") }

        /// 다시 보내기까지 기다릴 초(attempt는 0부터): 서버가 Retry-After를 줬으면 그만큼(최대 20% 더), 없으면 5·15·45·135초… 최대 300초(최대 20% 일찍).
        /// 같은 앱의 고객들이 같은 때 몰리지 않게 조금씩 흩습니다(설치키 하나의 분당 상한을 고객 모두가 나눠 씁니다).
        func retryDelay(attempt: Int) -> TimeInterval {
            if let retryAfter { return Double(retryAfter) * Double.random(in: 1.0...1.2) }
            return min(300, 5 * pow(3.0, Double(max(0, attempt)))) * Double.random(in: 0.8...1.0)
        }

        /// 응답에서 결과를 만듭니다(네트워크 없이 시험하려고 따로 뒀습니다).
        static func of(status: Int, body: Data?, retryAfter: String?, reportId: String, threadKey: String? = nil) -> Outcome {
            let json = body.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            let error = status >= 400 ? json?["error"] as? String : nil
            let accepted = status == 201 || status == 200
            return Outcome(status: status, reportId: reportId, error: error, retryAfter: retryAfter.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) },
                           threadKey: accepted ? (json?["threadKey"] as? String ?? threadKey) : threadKey,
                           threadUrl: accepted ? json?["threadUrl"] as? String : nil)
        }
    }

    private var endpoint: URL?
    private var installKey = ""
    private var app = ""
    private var appVersion = ""
    private var userAgent = ""
    private var visit: (@Sendable () -> (device: String, session: String))?

    /// 앱이 켜질 때 한 번. app은 행동 보내기(IssuecatUsage.swift)와 같은 이름표를 씁니다. visit에 `{ IssuecatUsage.shared.ids }`를 주면
    /// 운영자가 신고에서 이 고객의 신고 전 행동 기록으로 바로 갑니다(행동 보내기를 안 붙였으면 주지 않아도 됩니다).
    /// visit은 send를 부른 스레드에서 불립니다 — 그래서 @Sendable(Swift 6 모드 앱의 @MainActor 안에서 써도 화면 스레드 것으로 굳지 않음).
    public func configure(origin: String, installKey: String, app: String, userAgent: String, appVersion: String = "",
                   visit: (@Sendable () -> (device: String, session: String))? = nil) {
        self.endpoint = URL(string: "\(origin)/v1/ingest/reports")
        self.installKey = installKey
        self.app = app
        self.userAgent = userAgent
        self.appVersion = appVersion
        self.visit = visit
    }

    /// 신고 하나를 보냅니다. screenshot은 JPEG 바이트(400KB 안 — 아래 snapshot()이 맞춰 줍니다), screen은 지금 화면 이름(예: "/checkout").
    /// reportId는 신고마다 한 번만 만듭니다 — 다시 보낼 때 같은 값을 주면 신고가 두 번 생기지 않습니다.
    /// threadKey(대화 열쇠)도 reportId와 같이 한 번만 만들어(newThreadKey()) 다시 보낼 때 같은 값을 줍니다 — 첫 응답을 못 받아도 열쇠를 잃지 않습니다.
    /// done에는 결과(Outcome)가 화면 스레드(main)에서 옵니다 — 바로 화면을 바꿔도 됩니다.
    ///  · accepted(201 접수 · 200 이미 받음): 고객에게 「접수됐어요」
    ///  · shouldRetry(인터넷 없음 0 · 5xx · 429 rate_limited): retryDelay(attempt:)만큼 기다렸다가 같은 reportId로, maxRetries번까지
    ///  · 그 밖에는 멈춥니다: 429 quota_exceeded(서비스가 받을 수 있는 신고 수에 닿았습니다 — 운영자가 신고를 정리해야 합니다) · 401(설치키가 틀립니다) ·
    ///    403(요청에 Origin·Referer가 붙어 등록 도메인과 다릅니다 — domain_mismatch) · 400(글이 비었거나 모양이 틀립니다) · 413(몸이 너무 큽니다)
    /// files: attach(…)가 준 번호들 — 로그·덤프·영상 같은 파일을 신고에 붙입니다(사진·파일 합쳐 10개, 파일 하나 40MB)
    public func send(summary: String, screenshot: Data? = nil, screen: String = "", email: String? = nil, context: [String: String] = [:],
              reportId: String = UUID().uuidString.lowercased(), threadKey: String = IssuecatReport.newThreadKey(), files: [String] = [], done: (@MainActor (Outcome) -> Void)? = nil) {
        guard let endpoint else { let finish = MkSendBox(done); DispatchQueue.main.async { MainActor.assumeIsolated { finish.value?(Outcome(status: 0, reportId: reportId, error: nil, retryAfter: nil, threadKey: threadKey)) } }; return }
        var info: [String: String] = ["app": app, "device": Self.deviceModel(), "os": Self.osName()]
        if !appVersion.isEmpty { info["appVersion"] = appVersion }
        let ctx = info.merging(context) { _, mine in mine }                  // 앱이 정한 값이 먼저입니다
        var environment: [String: Any] = ["userAgent": userAgent, "platform": Self.osName()]
        if let lang = Locale.preferredLanguages.first { environment["language"] = lang }
        #if canImport(UIKit) || canImport(AppKit)
        if let m = Self.screenMetrics() {
            environment["viewport"] = ["width": m.width, "height": m.height]
            environment["screen"] = ["width": m.width, "height": m.height, "pixelRatio": m.scale]
        }
        #endif
        var body: [String: Any] = [
            "installKey": installKey, "reportId": reportId, "threadKey": threadKey, "summary": summary,
            "pageUrl": Self.pageUrl(app: app, screen: screen),                  // 화면 이름 → my-app-ios://checkout
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
            "environment": environment, "context": ctx, "events": [Any](),
        ]
        if let email, !email.isEmpty { body["reporterEmail"] = email }
        if let screenshot { body["attachment"] = ["mime": "image/jpeg", "dataBase64": screenshot.base64EncodedString()] }
        if !files.isEmpty { body["files"] = files }
        if let ids = visit?() { body["visit"] = ["anonId": ids.device, "sessionId": ids.session, "windowId": ids.session] }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(userAgent, forHTTPHeaderField: "user-agent")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let finish = MkSendBox(done)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let http = response as? HTTPURLResponse
            let outcome = MkSendBox(Outcome.of(status: http?.statusCode ?? 0, body: data, retryAfter: http?.value(forHTTPHeaderField: "Retry-After"), reportId: reportId, threadKey: threadKey))
            DispatchQueue.main.async { MainActor.assumeIsolated { finish.value?(outcome.value) } }
        }.resume()
    }

    /// 파일 하나를 먼저 올리고 번호를 받습니다(send의 files에 넣습니다). 몸은 파일 그대로, 이름은 헤더. 종류는 가리지 않습니다.
    /// done에는 번호가 옵니다 — 40MB를 넘으면(413) 또는 실패하면 nil. durationMs는 영상 길이(운영 화면 배지에만 씁니다).
    public func attach(name: String, data: Data, mime: String = "application/octet-stream", durationMs: Int? = nil, done: @escaping @MainActor (String?) -> Void) {
        let finish = MkSendBox(done)                                         // 다른 스레드로 넘기는 상자(Swift 6 모드에서도 같은 꼴로 부릅니다)
        guard let reports = endpoint, let url = URL(string: reports.absoluteString.replacingOccurrences(of: "/v1/ingest/reports", with: "/v1/ingest/files")) else { DispatchQueue.main.async { MainActor.assumeIsolated { finish.value(nil) } }; return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(mime, forHTTPHeaderField: "content-type")
        request.setValue(installKey, forHTTPHeaderField: "x-issuecat-key")
        request.setValue(name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "file", forHTTPHeaderField: "x-issuecat-file")
        if let durationMs { request.setValue(String(durationMs), forHTTPHeaderField: "x-issuecat-duration") }
        request.setValue(userAgent, forHTTPHeaderField: "user-agent")
        URLSession.shared.uploadTask(with: request, from: data) { body, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 201
            let id = ok ? ((try? JSONSerialization.jsonObject(with: body ?? Data())) as? [String: Any])?["fileId"] as? String : nil
            DispatchQueue.main.async { MainActor.assumeIsolated { finish.value(id) } }
        }.resume()
    }

    /// 대화 열쇠 하나를 새로 만듭니다(영문·숫자 64자). 신고마다 한 번.
    public static func newThreadKey() -> String {
        (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// 신고의 pageUrl — 「앱이름표://화면이름」. 주소 앞(scheme)에는 영문 소문자·숫자·`.`·`+`·`-`만 쓸 수 있어서 앱 이름표의 다른 글자(밑줄·공백·대문자)는
    /// `-`·소문자로 바꿉니다. 화면 이름의 한글·공백은 %꼴로 바꿉니다(안 그러면 서버가 주소로 못 읽어 비웁니다). 앱 이름표 그대로는 context의 app에 갑니다.
    public static func pageUrl(app: String, screen: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.+-")
        var scheme = String(app.lowercased().map { c in c.unicodeScalars.allSatisfy(allowed.contains) ? c : "-" })
        scheme = scheme.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if scheme.isEmpty { scheme = "app" } else if !(scheme.first!.isASCII && scheme.first!.isLetter) { scheme = "app-" + scheme }
        var segment = CharacterSet.urlPathAllowed
        segment.remove(charactersIn: "/")
        let path = screen.split(separator: "/").compactMap { String($0).addingPercentEncoding(withAllowedCharacters: segment) }.joined(separator: "/")
        return "\(scheme)://\(path)"
    }

    public static func deviceModel() -> String {                                   // 예: "iPhone17,1", 맥은 "Mac16,10"(시뮬레이터는 흉내 내는 기기 이름)
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        #if os(macOS)
        let key = "hw.model"                                                // 맥의 hw.machine은 CPU 이름(arm64)이라 기기 이름은 hw.model입니다
        #else
        let key = "hw.machine"
        #endif
        var size = 0
        sysctlbyname(key, nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname(key, &buffer, &size, nil, 0)
        return String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    public static func osName() -> String {                                        // 예: "iOS 18.5"
        let v = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
        let name = "iOS"
        #else
        let name = "macOS"
        #endif
        return "\(name) \(v.majorVersion).\(v.minorVersion)"
    }

    #if canImport(UIKit)
    /// 화면 크기(점)·배율. 화면 스레드에서 부르면 지금 값, 다른 스레드면 마지막으로 화면 스레드에서 읽은 값입니다.
    nonisolated(unsafe) private static var lastMetrics: (width: Int, height: Int, scale: Int)?
    private static func screenMetrics() -> (width: Int, height: Int, scale: Int)? {
        if Thread.isMainThread {
            lastMetrics = MainActor.assumeIsolated { (Int(UIScreen.main.bounds.width), Int(UIScreen.main.bounds.height), Int(UIScreen.main.scale)) }
        } else {
            DispatchQueue.main.async { _ = screenMetrics() }
        }
        return lastMetrics
    }

    /// 지금 화면을 JPEG로 담습니다(신고 창이 뜨기 전에 화면 스레드에서 부릅니다). 가릴 뷰(비밀번호·카드 칸 등)는 hiding에 주면 찍는 동안만 숨깁니다.
    /// 400KB를 넘으면 품질과 크기를 줄여 맞춥니다. 담지 못하면 nil — 화면 없이 보냅니다.
    public static func snapshot(hiding: [UIView] = [], maxBytes: Int = 400_000) -> Data? {
        // 화면 일은 화면 스레드에서만 — 다른 스레드에서 불렀으면 화면 스레드로 옮겨 기다립니다(Swift 6 모드에서도 같은 꼴로 부릅니다)
        if !Thread.isMainThread { return DispatchQueue.main.sync { snapshot(hiding: hiding, maxBytes: maxBytes) } }
        let views = MkSendBox(hiding)
        return MainActor.assumeIsolated { snapshotOnMain(hiding: views.value, maxBytes: maxBytes) }
    }

    @MainActor private static func snapshotOnMain(hiding: [UIView], maxBytes: Int) -> Data? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first else { return nil }
        let hidden = hiding.map { ($0, $0.isHidden) }
        hiding.forEach { $0.isHidden = true }
        defer { hidden.forEach { $0.0.isHidden = $0.1 } }
        var scale = min(window.screen.scale, 2)
        for _ in 0..<4 {
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                // true여야 방금 숨긴(hiding) 뷰가 그림에서 빠집니다. false면 숨기기 전 화면이 찍혀 비밀번호·카드 칸이 그대로 실립니다.
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            for quality in [0.7, 0.5, 0.3] as [CGFloat] {
                if let data = image.jpegData(compressionQuality: quality), data.count <= maxBytes { return data }
            }
            scale /= 2
        }
        return nil
    }
    #elseif canImport(AppKit)
    /// 화면 크기(점)·배율. 화면 스레드에서 부르면 지금 값, 다른 스레드면 마지막으로 화면 스레드에서 읽은 값입니다.
    nonisolated(unsafe) private static var lastMetrics: (width: Int, height: Int, scale: Int)?
    private static func screenMetrics() -> (width: Int, height: Int, scale: Int)? {
        if Thread.isMainThread {
            lastMetrics = MainActor.assumeIsolated {
                guard let s = NSApplication.shared.keyWindow?.screen ?? NSScreen.main else { return nil }
                return (Int(s.frame.width), Int(s.frame.height), Int(s.backingScaleFactor))
            }
        } else {
            DispatchQueue.main.async { _ = screenMetrics() }
        }
        return lastMetrics
    }

    /// 지금 앞에 있는 창의 내용을 JPEG로 담습니다(신고 창이 뜨기 전에 화면 스레드에서 부릅니다). 가릴 뷰(비밀번호·카드 칸 등)는 hiding에 주면 찍는 동안만 숨깁니다.
    /// 400KB를 넘으면 품질과 크기를 줄여 맞춥니다. 담지 못하면 nil — 화면 없이 보냅니다.
    public static func snapshot(hiding: [NSView] = [], maxBytes: Int = 400_000) -> Data? {
        if !Thread.isMainThread { return DispatchQueue.main.sync { snapshot(hiding: hiding, maxBytes: maxBytes) } }
        let views = MkSendBox(hiding)
        return MainActor.assumeIsolated { snapshotOnMain(hiding: views.value, maxBytes: maxBytes) }
    }

    @MainActor private static func snapshotOnMain(hiding: [NSView], maxBytes: Int) -> Data? {
        let app = NSApplication.shared
        guard let window = app.keyWindow ?? app.mainWindow, let root = window.contentView, root.bounds.width >= 1, root.bounds.height >= 1 else { return nil }
        let hidden = hiding.map { ($0, $0.isHidden) }
        hiding.forEach { $0.isHidden = true }
        defer { hidden.forEach { $0.0.isHidden = $0.1 } }
        // cacheDisplay는 지금 뷰 상태로 다시 그립니다 — 방금 숨긴(hiding) 뷰는 그림에서 빠집니다
        guard let cached = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return nil }
        root.cacheDisplay(in: root.bounds, to: cached)
        let size = root.bounds.size
        var scale = min(window.backingScaleFactor, 2)
        for _ in 0..<4 {
            let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                             isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            let all = NSRect(origin: .zero, size: size)
            window.backgroundColor.setFill()                // 투명한 곳이 JPEG에서 검게 나오지 않게
            all.fill()
            cached.draw(in: all)
            ctx.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            for quality in [0.7, 0.5, 0.3] as [Double] {
                if let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]), data.count <= maxBytes { return data }
            }
            scale /= 2
        }
        return nil
    }
    #endif
}

/// 값을 다른 스레드로 넘기는 상자 — 넘긴 뒤에는 받은 쪽에서만 씁니다(Swift 6 모드에서도 함수 꼴을 그대로 두려고)
private struct MkSendBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

// MARK: 옛 코드 호환 — 앞 판(옛 이름 Munjaekok) 앱 코드와 섞여도 돌게 하는 이름을 여기 모읍니다.

/// 옛 이름(MunjaekokReport) — 앞 판을 이 파일로 바꿔 넣어도 앱 코드가 그대로 돕니다
public typealias MunjaekokReport = IssuecatReport
