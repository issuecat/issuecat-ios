import Foundation

/// 받는 곳: https://issuecat.com/sdk/IssuecatInbox.swift 옛 이름 MunjaekokInbox: 앞 판 파일을 이 파일로 바꿔 넣으면 앱의 MunjaekokInbox 코드는 고치지 않아도 그대로 돕니다(맨 아래 별칭). 두 파일을 같이 두지는 않습니다.
/// 상담창을 앱이 직접 그릴 때만 씁니다 — 보통은 Issuecat.swift 한 파일이 이 일을 합니다.
/// IssueChat 답 받기 — 앱이 보낸 신고의 운영자 답을 읽고, 답장하고, 새 답 수를 묻습니다. Foundation만 씁니다(iOS·macOS).
/// 신고를 보낼 때 받은(또는 만든) reportId·threadKey를 앱 저장소에 두고 여기에 넘깁니다. threadKey는 그 대화 하나만 여는 비밀입니다.
public enum IssuecatInbox {
    public nonisolated(unsafe) static var origin = ""       // 앱이 켜질 때 한 번 정하고 읽기만 합니다(Swift 6 모드에서도 됩니다)
    public nonisolated(unsafe) static var installKey = ""
    public nonisolated(unsafe) static var userAgent = ""

    public struct Message: Decodable {
        public let id: String
        public let author: String          // "operator"(운영자) · "user"(고객)
        public let body: String
        public let createdAt: String       // ISO 시각
    }
    public struct Thread: Decodable {
        public let reportId: String
        public let summary: String
        public let status: String          // "new" 접수됨 · "open" 확인 중 · "resolved" 해결됨
        public let messages: [Message]
        public let unread: Int             // 이번에 열기 전까지 안 읽은 운영자 답 수(열면 읽은 것이 됩니다)
    }
    public struct Unread: Decodable {
        public let unread: [String: Int]   // reportId → 안 읽은 운영자 답 수(열쇠가 틀린 신고는 빠집니다)
        public let total: Int
    }
    public enum Failure: Error { case status(Int), noData }

    /// 대화 한 개를 읽습니다. 읽으면 그 대화의 새 답 수가 0이 됩니다. 404면 열쇠·번호가 틀렸거나 신고가 지워졌습니다.
    public static func thread(reportId: String, threadKey: String) async throws -> Thread {
        let path = reportId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? reportId
        var request = URLRequest(url: URL(string: "\(origin)/v1/ingest/threads/\(path)")!)
        request.setValue(installKey, forHTTPHeaderField: "x-issuecat-key")
        request.setValue(threadKey, forHTTPHeaderField: "x-issuecat-thread")
        return try JSONDecoder().decode(Thread.self, from: try await call(request))
    }

    /// 고객 답장을 보냅니다. messageId는 글마다 한 번 만들어 다시 보낼 때 같은 값을 줍니다(두 번 안 쌓입니다).
    public static func reply(reportId: String, threadKey: String, text: String, messageId: String = UUID().uuidString) async throws {
        let path = reportId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? reportId
        var request = URLRequest(url: URL(string: "\(origin)/v1/ingest/threads/\(path)/messages")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["installKey": installKey, "threadKey": threadKey, "body": text, "messageId": messageId])
        _ = try await call(request)
    }

    /// 여러 신고의 새 답 수를 한 번에 묻습니다(읽음으로 바꾸지 않습니다). 앱이 켜질 때·앞으로 올 때 불러 배지를 그립니다.
    public static func unread(_ threads: [(reportId: String, threadKey: String)]) async throws -> Unread {
        var request = URLRequest(url: URL(string: "\(origin)/v1/ingest/threads/unread")!)
        request.httpMethod = "POST"
        let list = threads.map { ["reportId": $0.reportId, "threadKey": $0.threadKey] }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["installKey": installKey, "threads": list] as [String: Any])
        return try JSONDecoder().decode(Unread.self, from: try await call(request))
    }

    private static func call(_ request: URLRequest) async throws -> Data {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(userAgent, forHTTPHeaderField: "user-agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.status(status) }
        return data
    }
}

// MARK: 옛 코드 호환 — 앞 판(옛 이름 Munjaekok) 앱 코드와 섞여도 돌게 하는 이름을 여기 모읍니다.

/// 옛 이름(MunjaekokInbox) — 앞 판을 이 파일로 바꿔 넣어도 앱 코드가 그대로 돕니다
public typealias MunjaekokInbox = IssuecatInbox
