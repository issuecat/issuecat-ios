import Foundation

/// 받는 곳: https://issuecat.com/sdk/IssuecatPush.swift 옛 이름 MunjaekokPush: 앞 판 파일을 이 파일로 바꿔 넣으면 앱의 MunjaekokPush 코드는 고치지 않아도 그대로 돕니다(맨 아래 별칭). 두 파일을 같이 두지는 않습니다.
/// 상담창을 앱이 직접 그릴 때만 씁니다 — 보통은 Issuecat.swift 한 파일이 이 일을 합니다.
/// IssueChat 답 푸시 — 운영자가 답하면 IssueChat이 내 앱으로 「답이 왔어요」 푸시를 보냅니다. 앱은 기기 토큰을 대화에 등록하기만 합니다.
/// 서비스 설정 「앱 고객에게 푸시」에 내 APNs 키(.p8)를 먼저 올립니다. 주소·설치키는 IssuecatInbox의 값을 같이 씁니다.
public enum IssuecatPush {
    public struct Registered: Decodable {
        public let ready: Bool             // false면 이 서비스에 그 종류의 열쇠가 아직 없습니다(등록은 됐습니다)
    }

    /// APNs 기기 토큰(Data)을 16진수 글로 — didRegisterForRemoteNotificationsWithDeviceToken에서 받은 값
    public static func hex(_ deviceToken: Data) -> String {
        deviceToken.map { String(format: "%02x", $0) }.joined()
    }

    /// 이 기기를 대화들에 등록합니다. 신고를 보낸 뒤, 그리고 토큰을 새로 받을 때마다(앱이 켜질 때) 저장한 대화 모두로 부릅니다.
    /// provider: 네이티브 APNs 토큰이면 "apns", iOS도 Firebase로 받는 앱의 FCM 토큰이면 "fcm".
    @discardableResult
    public static func register(token: String, provider: String = "apns", threads: [(reportId: String, threadKey: String)]) async throws -> Bool {
        var ready = false
        for t in threads {
            let r: Registered = try await post(path: "/v1/ingest/threads/\(escape(t.reportId))/push",
                body: ["installKey": IssuecatInbox.installKey, "threadKey": t.threadKey, "provider": provider, "token": token])
            ready = r.ready
        }
        return ready
    }

    /// 이 기기를 이 서비스의 모든 대화에서 뺍니다(로그아웃·알림 끄기).
    public static func unregister(token: String) async throws {
        struct Removed: Decodable { let removed: Int }
        let _: Removed = try await post(path: "/v1/ingest/threads/push/remove", body: ["installKey": IssuecatInbox.installKey, "token": token])
    }

    /// 받은 푸시가 IssueChat 답 푸시인가 — 내 앱의 다른 푸시와 가를 때
    public static func isIssuecatPush(_ userInfo: [AnyHashable: Any]) -> Bool {
        ((userInfo["issuecat"] ?? userInfo[oldPushMark]) as? String) == "reply"
    }

    /// 누르면 열 대화 화면 주소(SFSafariViewController·웹뷰로 엽니다). threadId는 신고 번호입니다 — 직접 그리는 앱은 그 번호로 IssuecatInbox.thread를 부릅니다.
    public static func threadUrl(_ userInfo: [AnyHashable: Any]) -> URL? {
        guard isIssuecatPush(userInfo), let s = userInfo["threadUrl"] as? String else { return nil }
        return URL(string: s)
    }
    public static func threadId(_ userInfo: [AnyHashable: Any]) -> String? {
        isIssuecatPush(userInfo) ? userInfo["threadId"] as? String : nil
    }

    private static func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }

    private static func post<T: Decodable>(path: String, body: [String: String]) async throws -> T {
        var request = URLRequest(url: URL(string: "\(IssuecatInbox.origin)\(path)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(IssuecatInbox.userAgent, forHTTPHeaderField: "user-agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // 404: 열쇠·번호가 틀렸거나 신고가 지워졌습니다 — 그 대화는 목록에서 뺍니다 · 400: 토큰 꼴이 틀립니다
        guard (200..<300).contains(status) else { throw IssuecatInbox.Failure.status(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: 옛 코드 호환 — 앞 판(옛 이름 Munjaekok) 앱 코드와 섞여도 돌게 하는 이름을 여기 모읍니다.

/// 앞 판 서버가 보낸 답 푸시의 표시 칸 이름 — 그 칸으로 온 푸시도 받습니다
fileprivate let oldPushMark = "munjaekok"

/// 옛 이름(MunjaekokPush) — 앞 판을 이 파일로 바꿔 넣어도 앱 코드가 그대로 돕니다
public typealias MunjaekokPush = IssuecatPush
extension IssuecatPush {
    public static func isMunjaekokPush(_ userInfo: [AnyHashable: Any]) -> Bool { isIssuecatPush(userInfo) }
}
