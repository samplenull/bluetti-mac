import Foundation

/// Authorization and freshness checks for the read-only bot command.
public enum TelegramStatusCommand {
    public static func matches(text: String?, chatID: Int64, chatType: String,
                               authorizedChatID: Int64, botUsername: String?,
                               messageDate: Date?, now: Date) -> Bool {
        guard authorizedChatID > 0, chatID == authorizedChatID, chatType == "private",
              let messageDate, let text else { return false }
        let age = now.timeIntervalSince(messageDate)
        guard age >= -5, age <= 120 else { return false }
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if command == "/status" { return true }
        guard let botUsername, !botUsername.isEmpty else { return false }
        return command.lowercased() == "/status@" + botUsername.lowercased()
    }
}
