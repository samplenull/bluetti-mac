import Foundation
import XCTest
@testable import BluettiCore

final class TelegramSecretStoreTests: XCTestCase {
    private func withStore(_ test: (TelegramSecretStore) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(TelegramSecretStore(url: root.appendingPathComponent("app/secrets.json")))
    }

    func testMigrationIsOnlyCalledOnceAndPermissionsArePrivate() throws {
        try withStore { store in
            var calls = 0
            XCTAssertNil(try store.read())
            let original = try store.loadOrMigrate {
                calls += 1
                return "123:example"
            }
            XCTAssertEqual(original.telegramBotToken, "123:example")
            let next = try store.loadOrMigrate {
                calls += 1
                return "456:unexpected"
            }
            XCTAssertEqual(next, original)
            XCTAssertEqual(calls, 1)
            let attrs = try FileManager.default.attributesOfItem(atPath: store.url.path)
            XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
    }

    func testFreshConfigurationAndRemovalDoNotResurrectOldToken() throws {
        try withStore { store in
            XCTAssertNil(try store.loadOrMigrate { nil }.telegramBotToken)
            try store.write(.init(telegramBotToken: "123:example"))
            XCTAssertEqual(try store.read()?.telegramBotToken, "123:example")
            try store.write(.init(telegramBotToken: "456:replacement"))
            XCTAssertEqual(try store.read()?.telegramBotToken, "456:replacement")
            try store.write(.init(telegramBotToken: nil))
            let empty = try store.loadOrMigrate {
                XCTFail("Must not restore a removed token")
                return "123:example"
            }
            XCTAssertNil(empty.telegramBotToken)
        }
    }

    func testFailedMigrationDoesNotCreateConfiguration() throws {
        try withStore { store in
            XCTAssertThrowsError(try store.loadOrMigrate { throw CocoaError(.userCancelled) })
            XCTAssertNil(try store.read())
            XCTAssertEqual(try store.loadOrMigrate { "123:example" }.telegramBotToken, "123:example")
        }
    }

    func testUnsafePermissionsAndCorruptJSONDoNotTriggerMigration() throws {
        try withStore { store in
            try store.write(.init(telegramBotToken: "123:example"))
            let fm = FileManager.default
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.url.path)
            XCTAssertThrowsError(try store.loadOrMigrate {
                XCTFail("Must not fall back to Keychain")
                return nil
            })
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.url.path)
            try Data("invalid".utf8).write(to: store.url)
            XCTAssertThrowsError(try store.loadOrMigrate {
                XCTFail("Must not overwrite a corrupt file")
                return nil
            })
            XCTAssertEqual(try Data(contentsOf: store.url), Data("invalid".utf8))
        }
    }
}
