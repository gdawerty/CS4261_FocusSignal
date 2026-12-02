import XCTest
@testable import FocusSignalCore

final class ShortcutAutomationSetupTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FocusSignalAutomationSetup-\(UUID())")
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testEntityDiscoveryFiltersDisabledProfilesAndResolvesStableAliasAfterRename() throws {
        var catalog = ShortcutAppProfileCatalog.compatibilityDefaults
        try catalog.addPreset(.instagram)
        try catalog.addPreset(.tiktok)
        try catalog.update(alias: "tiktok", displayName: "Short videos", isEnabled: false, returnURL: nil)

        XCTAssertEqual(catalog.intentProfiles().map(\.alias), ["forum", "instagram", "feed", "video"])
        XCTAssertEqual(catalog.intentProfiles(matching: "insta").map(\.alias), ["instagram"])
        XCTAssertEqual(catalog.intentProfiles(forAliases: ["tiktok", "instagram", "missing"]).map(\.alias), ["instagram"])

        try catalog.update(alias: "instagram", displayName: "Study break", isEnabled: true, returnURL: nil)
        XCTAssertEqual(catalog.intentProfiles(forAliases: ["instagram"]).first?.displayName, "Study break")
        XCTAssertEqual(catalog.intentProfiles(forAliases: ["instagram"]).first?.alias, "instagram")
    }

    func testVerificationIsAliasSpecificAndPersistsLocally() throws {
        let firstStore = try ShortcutAutomationSetupStore(directory: directory)
        let started = Date(timeIntervalSince1970: 50_000)
        try firstStore.update {
            $0.beginVerification(for: "instagram", method: .activateIntent, at: started)
        }

        let secondStore = try ShortcutAutomationSetupStore(directory: directory)
        XCTAssertEqual(try secondStore.read().record(for: "instagram")?.preferredMethod, .activateIntent)
        XCTAssertEqual(try secondStore.read().status(for: "instagram", enabled: true, at: started), .waiting)
        let afterWrongAlias = try secondStore.update {
            XCTAssertFalse($0.consumeVerificationEvent(for: "feed", at: started.addingTimeInterval(1)))
        }
        XCTAssertNil(afterWrongAlias.record(for: "instagram")?.verifiedAt)

        let verifiedAt = started.addingTimeInterval(30)
        try secondStore.update { XCTAssertTrue($0.consumeVerificationEvent(for: "instagram", at: verifiedAt)) }
        let restored = try ShortcutAutomationSetupStore(directory: directory).read()
        XCTAssertEqual(restored.status(for: "instagram", enabled: true, at: verifiedAt), .verified(at: verifiedAt))
        XCTAssertEqual(restored.status(for: "instagram", enabled: false, at: verifiedAt), .disabled)
    }

    func testVerificationEventDoesNotEnterActiveStudySession() throws {
        let started = Date(timeIntervalSince1970: 60_000)
        var setup = ShortcutAutomationSetupCatalog()
        setup.beginVerification(for: "instagram", method: .conditionalURL, at: started)

        var database = SessionDatabase()
        _ = try database.start(title: "Study", mode: .shortcuts,
                               configuration: .init(attemptThreshold: 1),
                               experimentCondition: .everyOpen,
                               participantCode: "P-test",
                               apps: [SelectedApp(id: "instagram")], at: started)

        let isVerification = setup.consumeVerificationEvent(for: "instagram", at: started.addingTimeInterval(1))
        if !isVerification {
            _ = database.recordShortcutOpen(appID: "instagram", at: started.addingTimeInterval(1))
        }

        XCTAssertTrue(isVerification)
        XCTAssertTrue(database.activeSession?.triggers.isEmpty == true)
        XCTAssertNil(database.activeSession?.pendingTriggerID)
        XCTAssertTrue(database.activeSession?.attemptTimes.isEmpty == true)
        XCTAssertEqual(database.activeSession?.reportedAppOpenings, 0)
        XCTAssertEqual(database.activeSession?.interventionOpenings, 0)
    }

    func testExpiredOrCancelledVerificationDoesNotConfirm() {
        let started = Date(timeIntervalSince1970: 70_000)
        var setup = ShortcutAutomationSetupCatalog()
        setup.beginVerification(for: "reddit", method: .activateIntent, at: started)

        XCTAssertFalse(setup.consumeVerificationEvent(
            for: "reddit", at: started.addingTimeInterval(ShortcutAutomationSetupCatalog.verificationWindowSeconds + 1)
        ))
        XCTAssertEqual(setup.status(for: "reddit", enabled: true,
                                    at: started.addingTimeInterval(ShortcutAutomationSetupCatalog.verificationWindowSeconds + 1)), .unverified)

        setup.beginVerification(for: "reddit", method: .conditionalURL, at: started.addingTimeInterval(700))
        setup.cancelPendingVerifications()
        XCTAssertFalse(setup.consumeVerificationEvent(for: "reddit", at: started.addingTimeInterval(701)))
    }

    func testRecommendedAutomationMethodTracksDynamicForegroundSupport() {
        XCTAssertEqual(ShortcutAutomationMethod.recommended(dynamicForegroundAvailable: true), .activateIntent)
        XCTAssertEqual(ShortcutAutomationMethod.recommended(dynamicForegroundAvailable: false), .conditionalURL)
    }
}
