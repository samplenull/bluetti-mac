import Foundation
import XCTest
@testable import BluettiCore

final class TelegramStatusCommandTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)
    private func matches(_ text: String?, chat: Int64 = 42, type: String = "private",
                         authorized: Int64 = 42, age: TimeInterval = 0) -> Bool {
        TelegramStatusCommand.matches(text: text, chatID: chat, chatType: type,
            authorizedChatID: authorized, botUsername: "ExampleBot",
            messageDate: now.addingTimeInterval(-age), now: now)
    }

    func testCommand() {
        XCTAssertTrue(matches("/status"))
        XCTAssertTrue(matches("/status@ExampleBot"))
        XCTAssertFalse(matches("/status@OtherBot"))
        XCTAssertFalse(matches("/status extra"))
        XCTAssertFalse(matches("/start"))
        XCTAssertFalse(matches(nil))
    }

    func testAuthorization() {
        XCTAssertFalse(matches("/status", chat: 43))
        XCTAssertFalse(matches("/status", type: "group"))
        XCTAssertFalse(matches("/status", chat: -42, authorized: -42))
    }

    func testFreshness() {
        XCTAssertTrue(matches("/status", age: 120))
        XCTAssertFalse(matches("/status", age: 121))
        XCTAssertFalse(matches("/status", age: -6))
        XCTAssertFalse(TelegramStatusCommand.matches(text: "/status", chatID: 42,
            chatType: "private", authorizedChatID: 42, botUsername: nil,
            messageDate: nil, now: now))
    }
}
