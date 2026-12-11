import Foundation
import Security

enum TelegramFailure: LocalizedError {
    case invalidToken, missingToken, invalidChat, keychain(OSStatus)
    case network, rejected(Int, retryAfter: Int?), malformed
    case deliveryInProgress

    var errorDescription: String? {
        switch self {
        case .invalidToken: return "Invalid bot token format."
        case .missingToken: return "Enter a bot token first."
        case .invalidChat: return "Enter a numeric Chat ID."
        case .keychain(let status): return "Keychain access failed (\(status))."
        case .network: return "Could not reach Telegram."
        case .rejected(let code, _):
            switch code {
            case 401: return "Telegram rejected the bot token (401)."
            case 403: return "Telegram denied access (403). Open the bot and press Start."
            case 409: return "Telegram updates are in use by another client or webhook (409)."
            case 429: return "Telegram rate limit reached (429)."
            default: return "Telegram request failed (\(code))."
            }
        case .malformed: return "Unexpected response from Telegram."
        case .deliveryInProgress: return "A notification is being delivered. Try again shortly."
        }
    }

    var retryDelay: TimeInterval? {
        switch self {
        case .network, .malformed: return 30
        case .rejected(let code, let delay) where code == 429:
            return max(30, TimeInterval(delay ?? 30))
        case .rejected(let code, _) where code >= 500: return 30
        default: return nil
        }
    }
}

enum TelegramKeychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.samplenull.bluetti-monitor.telegram",
         kSecAttrAccount as String: "bot-token"]
    }

    static func read() throws -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw TelegramFailure.keychain(status)
        }
        return token
    }

    static func write(_ token: String) throws {
        let data = Data(token.utf8)
        let update = SecItemUpdate(query as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if update == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            let status = SecItemAdd(q as CFDictionary, nil)
            guard status == errSecSuccess else { throw TelegramFailure.keychain(status) }
        } else if update != errSecSuccess {
            throw TelegramFailure.keychain(update)
        }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TelegramFailure.keychain(status)
        }
    }
}

/// Do not follow redirects containing a token-bearing request URL.
private final class TelegramSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct TelegramBot: Decodable {
    let username: String
}

struct TelegramPrivateChat: Decodable, Identifiable, Equatable {
    let id: Int64
    let type: String
    let first_name: String?
    let last_name: String?
    let username: String?

    var label: String {
        let name = [first_name, last_name].compactMap { $0 }.joined(separator: " ")
        let account = username.map { "@\($0)" } ?? ""
        return [name, account, String(id)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

enum TelegramAPI {
    private struct Envelope<T: Decodable>: Decodable {
        let ok: Bool
        let result: T?
        let error_code: Int?
        let parameters: Parameters?
    }
    private struct Parameters: Decodable { let retry_after: Int? }
    struct Message: Decodable {
        let chat: TelegramPrivateChat
        let text: String?
        let date: Int64?
    }
    struct Update: Decodable {
        let update_id: Int64
        let message: Message?
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config, delegate: TelegramSessionDelegate(), delegateQueue: nil)
    }()

    static func validate(token: String) throws {
        guard token.range(of: "^[0-9]+:[A-Za-z0-9_-]+$", options: .regularExpression) != nil else {
            throw TelegramFailure.invalidToken
        }
    }

    static func chatID(_ value: String) throws -> Int64 {
        guard let id = Int64(value.trimmingCharacters(in: .whitespacesAndNewlines)), id != 0 else {
            throw TelegramFailure.invalidChat
        }
        return id
    }

    private static func request<T: Decodable>(_ method: String, token: String,
                                              payload: [String: Any]) async throws -> T {
        try validate(token: token)
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)") else {
            throw TelegramFailure.invalidToken
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            // Never expose URLSession errors: they can contain the token URL.
            throw TelegramFailure.network
        }
        guard let http = response as? HTTPURLResponse else { throw TelegramFailure.malformed }
        let envelope = try? JSONDecoder().decode(Envelope<T>.self, from: data)
        guard (200..<300).contains(http.statusCode), envelope?.ok == true else {
            throw TelegramFailure.rejected(envelope?.error_code ?? http.statusCode,
                                            retryAfter: envelope?.parameters?.retry_after)
        }
        guard let result = envelope?.result else { throw TelegramFailure.malformed }
        return result
    }

    static func send(token: String, chat: Int64, text: String,
                     parseMode: String? = nil) async throws {
        var payload: [String: Any] = ["chat_id": chat, "text": text]
        if let parseMode { payload["parse_mode"] = parseMode }
        let _: Message = try await request("sendMessage", token: token, payload: payload)
    }

    static func bot(token: String) async throws -> TelegramBot {
        try await request("getMe", token: token, payload: [:])
    }

    static func updates(token: String, offset: Int64?) async throws -> [Update] {
        var payload: [String: Any] = ["timeout": 10, "limit": 100, "allowed_updates": ["message"]]
        if let offset { payload["offset"] = offset }
        return try await request("getUpdates", token: token, payload: payload)
    }

    static func registerStatusCommand(token: String, chat: Int64) async throws {
        let _: Bool = try await request("setMyCommands", token: token, payload: [
            "scope": ["type": "chat", "chat_id": chat],
            "commands": [["command": "status", "description": "Current station status"]]
        ])
    }

    /// Read pending updates without acknowledging them. Selection is explicit;
    /// do not automatically bind to whichever person messaged the bot last.
    static func privateChats(token: String) async throws -> [TelegramPrivateChat] {
        let updates: [Update] = try await request("getUpdates", token: token,
            payload: ["timeout": 0, "limit": 100, "allowed_updates": ["message"]])
        var chats: [Int64: TelegramPrivateChat] = [:]
        for update in updates {
            if let chat = update.message?.chat, chat.type == "private" {
                chats[chat.id] = chat
            }
        }
        return chats.values.sorted { $0.id < $1.id }
    }
}
